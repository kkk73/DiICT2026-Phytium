#include "NetConsole.h"
static volatile uint32_t *NetRegister(uint32_t Offset)
{
    return (volatile uint32_t *)(uintptr_t)(NetConsoleBase + Offset);
}

int NetConsoleTryWrite(const char *Text, uint32_t Limit)
{
    while (*Text != '\0') {
        while ((*NetRegister(NetConsoleStatus) & 1u) == 0u) {
            if (Limit == 0) return 0;
            Limit--;
        }
        *NetRegister(NetConsoleData) = (uint8_t)*Text++;
    }
    while ((*NetRegister(NetConsoleStatus) & 1u) == 0u) {
        if (Limit == 0) return 0;
        Limit--;
    }
    *NetRegister(NetConsoleFlush) = 1u;
    return 1;
}
void NetConsoleWrite(const char *Text)
{
    while (*Text != '\0') {
        while ((*NetRegister(NetConsoleStatus) & 1u) == 0u) { }
        *NetRegister(NetConsoleData) = (uint8_t)*Text++;
    }
    while ((*NetRegister(NetConsoleStatus) & 1u) == 0u) { }
    *NetRegister(NetConsoleFlush) = 1u;
}
void NetConsoleAnnounce(void)
{
#ifdef APPLICATION_SD_BOOT
    NetConsoleWrite("SD1 APP OK; APP1 CPU=72000000 ADC=8x200000 FIR=82/40 UDP=8080 PERF=off\r\n");
#else
    NetConsoleWrite("BOOT1 APP OK; APP1 CPU=72000000 ADC=8x200000 FIR=82/40 UDP=8080 PERF=off\r\n");
#endif
}
