#include <stdint.h>
#include "AppDriver.h"
#include "diict_mmio.h"
#include "diict_uart.h"
#ifdef APPLICATION_NET_CONSOLE
#include "NetConsole.h"
#endif

#ifdef APPLICATION_NET_CONSOLE
static volatile uint32_t ConsoleMilliseconds;
void SysTick_Handler(void)
{
    ConsoleMilliseconds++;
}
#endif

/* APP1 / AXI 0x40020000 / IRQ11 / CPU 72 MHz / eight independent channels.
 * Channels 0..3: 82 taps; 4..7: 40 taps. Network: 192.168.0.4, UDP 8080.
 * Default target is 192.168.0.255 and broadcast MAC; no DDR or SPI. */
static void Fail(void)
{
#ifdef APPLICATION_NET_CONSOLE
    NetConsoleWrite("APP1 ERROR\r\n");
#endif
    *(volatile uint32_t *)(uintptr_t)SOC_MAILBOX_ADDR = UINT32_C(0x41505045);
    for (;;) { __asm volatile ("wfi"); }
}

#ifdef APPLICATION_SELF_TEST
volatile uint32_t IrqCount;
void FIR_IRQHandler(void)
{
    uint32_t Pending = AppRead(AppIrqStatus);
    AppWrite(AppIrqStatus, Pending);
    if ((Pending & 2u) != 0u) { Fail(); }
    if ((Pending & 1u) != 0u) { IrqCount++; }
}
#endif

int main(void)
{
    int16_t Coefficients[82];
    diict_uart_init(38u);
    static const uint8_t Banner[] = "APP1 CPU=72000000 ADC=8x200000 FIR=82/40 UDP=8080 PERF=off\r\n";
    diict_uart_write(Banner, sizeof(Banner) - 1u);
#ifdef APPLICATION_NET_CONSOLE
    NetConsoleWrite((const char *)Banner);
#endif
    if (AppRead(AppId) != UINT32_C(0x41505031)) {
        Fail();
    }
    // KEY1 只复位 CPU：先停下仍在运行的外设，排空后重新配置。
    AppWrite(AppControl, AppRead(AppControl) & 2u);
    if (!AppWaitIdle(100000u)) { Fail(); }
    AppWrite(AppCommand, 2u);
    if (!AppWaitIdle(100000u)) { Fail(); }
    for (uint32_t Channel = 0; Channel < 8u; Channel++) {
        uint32_t Length = Channel < 4u ? 82u : 40u;
        for (uint32_t Tap = 0; Tap < Length; Tap++) {
#ifdef APPLICATION_SELF_TEST
            Coefficients[Tap] = Tap == 0u ? 16384 : 0;
#else
            // 固定长度在编译期计算，避免依赖工具链中的除法运行库。
            Coefficients[Tap] = Channel < 4u ? (int16_t)(32768u / 82u) : (int16_t)(32768u / 40u);
#endif
        }
        if (!AppLoadChannel(Channel, Channel < 4u ? 31u : 7u, Coefficients)) {
            Fail();
        }
        AppWrite(AppCommand, 1u);
    }
    if (!AppSetNetwork(UINT32_C(0xc0a800ff), 65535u, UINT32_MAX, 8080u)) {
        Fail();
    }
#ifdef APPLICATION_SELF_TEST
    uint32_t InitialSent = AppRead(AppSent);
    AppWrite(AppIrqStatus, 3u);
    AppWrite(AppIrqEnable, 3u);
    *cm0_nvic_reg(CM0_NVIC_ISER) = 1u << 11;
    __asm volatile ("cpsie i");
    AppWrite(AppControl, 3u);
    for (uint32_t Frame = 0; Frame < 16u; Frame++) {
        int16_t Samples[8];
        for (uint32_t Channel = 0; Channel < 8u; Channel++) {
            Samples[Channel] = (int16_t)(200 + 20 * (int32_t)Frame - 40 * (int32_t)Channel);
        }
        if (!AppInject(Frame, Samples)) { Fail(); }
        uint32_t Limit = 100000u;
        while (IrqCount <= Frame && Limit-- != 0u) { }
        if (Limit == 0u || AppRead(AppLastFrame) != Frame ||
            AppRead(AppLastFlags) != 255u) { Fail(); }
        for (uint32_t Channel = 0; Channel < 8u; Channel++) {
            if ((int32_t)AppRead(AppResultData + 4u * Channel) != Samples[Channel] / 2) { Fail(); }
        }
    }
    AppWrite(AppControl, 2u);
    if (!AppWaitIdle(100000u) ||
        AppRead(AppSent) - InitialSent != 16u || IrqCount == 0u || AppRead(AppAdcError) != 0u) { Fail(); }
    *(volatile uint32_t *)(uintptr_t)SOC_MAILBOX_ADDR = UINT32_C(0x4150504b);
#else
    AppWrite(AppControl, 1u);
    *(volatile uint32_t *)(uintptr_t)SOC_MAILBOX_ADDR = UINT32_C(0x41505052);
#endif
#ifdef APPLICATION_NET_CONSOLE
    NetConsoleAnnounce();
    /* 1 ms SysTick唤醒CPU，每约1秒重发公告；其余时间WFI等待。 */
    *(volatile uint32_t *)0xe000e014u = 72000u - 1u;
    *(volatile uint32_t *)0xe000e018u = 0u;
    *(volatile uint32_t *)0xe000e010u = 7u;
    __asm volatile ("cpsie i");
    for (;;) {
        __asm volatile ("wfi");
        if (ConsoleMilliseconds >= 1000u) {
            ConsoleMilliseconds = 0;
            NetConsoleAnnounce();
        }
    }
#else
    for (;;) { __asm volatile ("wfi"); }
#endif

}
