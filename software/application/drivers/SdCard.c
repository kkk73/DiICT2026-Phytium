#include "SdCard.h"

#define SdControl (*(volatile uint32_t *)0x40020120u)
#define SdData    (*(volatile uint32_t *)0x40020124u)
#define SdStatus  (*(volatile uint32_t *)0x40020128u)
static uint32_t Divider;
static int TransferFailed;

static uint8_t Transfer(uint8_t Byte)
{
    if (TransferFailed) return 255u;
    SdData = Byte;
    uint32_t Limit = 4096u;
    while ((SdStatus & 1u) != 0u && --Limit != 0u) { }
    if (Limit == 0u) { TransferFailed = 1; return 255u; }
    return (uint8_t)SdData;
}

static void Release(void)
{
    SdControl = Divider | 1u;
    (void)Transfer(255u);
}

static uint8_t Command(uint8_t Number, uint32_t Argument, uint8_t Crc)
{
    Release();
    SdControl = Divider;
    (void)Transfer((uint8_t)(64u | Number));
    for (uint32_t Index = 0; Index < 4u; Index++)
        (void)Transfer((uint8_t)(Argument >> (24u-Index*8u)));
    (void)Transfer(Crc);
    for (uint32_t Index = 0; Index < 16u; Index++) {
        uint8_t Reply = Transfer(255u);
        if ((Reply & 128u) == 0u) return Reply;
    }
    return 255u;
}

int SdInitialise(void)
{
    Divider = 179u << 8; /* 72 MHz下200 kHz，数据阶段提高到4 MHz。 */
    TransferFailed = 0;
    /* KEY1只复位CPU，上次发起的SPI字节仍可能正在完成。 */
    uint32_t Limit = 4096u;
    while ((SdStatus & 1u) != 0u && --Limit != 0u) { }
    if (Limit == 0u) return 1;
    SdControl = Divider | 1u;
    for (uint32_t Index = 0; Index < 100u; Index++) (void)Transfer(255u);
    uint32_t Attempt;
    for (Attempt = 0; Attempt < 16u; Attempt++)
        if (Command(0u, 0u, 0x95u) == 1u) break;
    if (Attempt == 16u || Command(8u, 0x1aau, 0x87u) != 1u) goto Failed;
    uint32_t Reply = 0;
    for (uint32_t Index = 0; Index < 4u; Index++) Reply = (Reply << 8) | Transfer(255u);
    if (Reply != 0x1aau) goto Failed;
    for (Attempt = 0; Attempt < 2048u; Attempt++) {
        uint8_t Prefix = Command(55u, 0u, 255u);
        if (Prefix > 1u) goto Failed;
        uint8_t Ready = Command(41u, 0x40000000u, 255u);
        if (Ready == 0u) break;
        if (Ready != 1u) goto Failed;
    }
    if (Attempt == 2048u || Command(58u, 0u, 255u) != 0u) goto Failed;
    Reply = 0;
    for (uint32_t Index = 0; Index < 4u; Index++) Reply = (Reply << 8) | Transfer(255u);
    if ((Reply & 0xc0000000u) != 0xc0000000u || (Reply & 0x00ff8000u) == 0u) goto Failed;
    Release();
    Divider = 8u << 8;
    SdControl = Divider | 1u;
    return TransferFailed ? 1 : 0;
Failed:
    Release();
    return TransferFailed ? 1 : 2;
}

static uint16_t CrcNext(uint16_t Crc, uint8_t Byte)
{
    Crc ^= (uint16_t)((uint16_t)Byte << 8);
    for (uint32_t Bit = 0; Bit < 8u; Bit++)
        Crc = (uint16_t)((Crc << 1) ^ ((Crc & 0x8000u) != 0u ? 0x1021u : 0u));
    return Crc;
}

int SdReadBlock(uint32_t Block, uint8_t *Data)
{
    int Result = 3;
    if (Command(17u, Block, 255u) != 0u) goto Done;
    uint8_t Token = 255u;
    for (uint32_t Index = 0; Index < 65536u && Token == 255u; Index++) Token = Transfer(255u);
    if (Token != 0xfeu) goto Done;
    uint16_t Crc = 0;
    for (uint32_t Index = 0; Index < 512u; Index++) {
        Data[Index] = Transfer(255u);
        Crc = CrcNext(Crc, Data[Index]);
    }
    uint16_t Expected = (uint16_t)((uint16_t)Transfer(255u) << 8);
    Expected |= Transfer(255u);
    Result = Crc == Expected ? 0 : 4;
Done:
    Release();
    return TransferFailed ? 1 : Result;
}
