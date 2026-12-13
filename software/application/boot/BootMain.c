#include <stdint.h>
#include "diict_uart.h"
#include "NetConsole.h"

extern const uint32_t BootManifest[];
extern const uint32_t BootApplicationVectors[];
extern void BootJump(uint32_t Stack, uint32_t Entry) __attribute__((noreturn));
void BootMain(void)
{
    const volatile uint32_t *Header = BootManifest;
    const volatile uint32_t *Vectors = BootApplicationVectors;
    uint32_t Length = Header[1], Crc = UINT32_MAX;
    diict_uart_init(38u);
    static const uint8_t Banner[] = "BOOT1 ROM CRC32\r\n";
    diict_uart_write(Banner, sizeof(Banner)-1u);
    NetConsoleWrite((const char *)Banner);
    if (Header[0] != 0x41505032u || Length < 192u || Length > 0x3000u || Header[3] != 1u) goto Invalid;
    for (uint32_t Index = 0; Index < Length; Index++) {
        Crc ^= ((const volatile uint8_t *)0x1000u)[Index];
        for (uint32_t Bit = 0; Bit < 8u; Bit++)
            Crc = (Crc >> 1) ^ ((Crc & 1u) != 0u ? 0xedb88320u : 0u);
    }
    if (~Crc != Header[2] || Vectors[0] < 0x20000008u || Vectors[0] > 0x20003ff0u ||
        (Vectors[0] & 7u) != 0u || (Vectors[1] & 1u) == 0u ||
        (Vectors[1] & ~1u) < 0x10c0u || (Vectors[1] & ~1u) >= 0x1000u + Length) goto Invalid;
    *(volatile uint32_t *)0x20003ff4u = 0x1000u;
    NetConsoleWrite("BOOT1 APP OK\r\n");
    diict_uart_flush();
    BootJump(Vectors[0], Vectors[1]);
Invalid:
    NetConsoleWrite("BOOT1 APP INVALID\r\n");
    *(volatile uint32_t *)0x20003ff0u = 0x424f4f45u;
    for (;;) { __asm volatile ("wfi"); }
}
