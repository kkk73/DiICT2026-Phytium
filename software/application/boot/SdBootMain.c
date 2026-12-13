#include <stdint.h>
#include "diict_uart.h"
#include "NetConsole.h"
#include "SdCard.h"
#include "AppDriver.h"
extern void BootJump(uint32_t Stack, uint32_t Entry) __attribute__((noreturn));

static uint32_t Crc32(const volatile uint8_t *Data, uint32_t Length)
{
    uint32_t Crc = UINT32_MAX;
    for (uint32_t Index = 0; Index < Length; Index++) {
        Crc ^= Data[Index];
        for (uint32_t Bit = 0; Bit < 8u; Bit++)
            Crc = (Crc >> 1) ^ ((Crc & 1u) != 0u ? 0xedb88320u : 0u);
    }
    return ~Crc;
}

static void Log(const char *Text)
{
    const char *Cursor = Text;
    while (*Cursor) diict_uart_putc((uint8_t)*Cursor++);
    NetConsoleWrite(Text);
}

void BootMain(void)
{
    uint32_t Sector[128];
    uint32_t Failure = 1u;
    *(volatile uint32_t *)0x20003ff0u = 0x53444200u;
    *(volatile uint32_t *)0x20003ff8u = UINT32_MAX;
    *(volatile uint32_t *)0x20003ffcu = 0;
    diict_uart_init(38u);
    Log("SD1 BOOT\r\n");
    AppWrite(AppControl, AppRead(AppControl) & 2u);
    if (!AppWaitIdle(100000u)) goto Failed;
    Failure = 2u;
    if (SdInitialise() != 0) goto Failed;
    Failure = 3u;
    if (SdReadBlock(0u, (uint8_t *)Sector) != 0) goto Failed;
    uint32_t Expected = Sector[4];
    Sector[4] = 0;
    if (Sector[0] != 0x314d4453u || Sector[1] != 1u || Sector[2] == 0u ||
        Sector[2] > 4u || Sector[3] >= Sector[2] || Crc32((uint8_t *)Sector,512u) != Expected) goto Failed;
    const uint32_t *Entry = Sector + 8u + Sector[3]*8u;
    uint32_t Block = Entry[4], Length = Entry[5], ImageCrc = Entry[7];
    Failure = 4u;
    if (Block != 1u + Sector[3]*256u || Length < 192u || Length > 0x3000u || Entry[6] != 0x1000u) goto Failed;
    *(volatile uint32_t *)0x20003ff8u = Sector[3];
    for (uint32_t Offset = 0; Offset < Length; Offset += 512u) {
        Failure = 5u;
        if (SdReadBlock(Block++, (uint8_t *)Sector) != 0) goto Failed;
        volatile uint32_t *Destination = (volatile uint32_t *)(0x1000u + Offset);
        for (uint32_t Index = 0; Index < 128u; Index++) Destination[Index] = Sector[Index];
    }
    Failure = 6u;
    volatile uint32_t *Vectors = (volatile uint32_t *)0x1000u;
    if (Crc32((volatile uint8_t *)Vectors, Length) != ImageCrc) goto Failed;
    Failure = 7u;
    if (Vectors[0] < 0x20000008u || Vectors[0] > 0x20003ff0u || (Vectors[0] & 7u) != 0u ||
        (Vectors[1] & 1u) == 0u || (Vectors[1] & ~1u) < 0x10c0u || (Vectors[1] & ~1u) >= 0x1000u+Length) goto Failed;
    *(volatile uint32_t *)0x20003ff4u = 0x1000u;
    *(volatile uint32_t *)0x20003ffcu = 0x53444231u;
    Log("SD1 APP OK\r\n");
    diict_uart_flush();
    __asm volatile("dsb\n\tisb" ::: "memory");
    BootJump(Vectors[0], Vectors[1]);
Failed: {
    char Code[2];
    Code[0] = (char)('0' + Failure);
    Code[1] = 0;
    Log("SD1 ERROR ");
    Log(Code);
    Log("\r\n");
    *(volatile uint32_t *)0x20003ff0u = 0x53444500u | Failure;
    for (;;) { __asm volatile("wfi"); }
}}
