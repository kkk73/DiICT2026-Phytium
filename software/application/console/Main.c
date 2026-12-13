#include "Instrument.h"
#include "FirConfig.h"
#include "NetConsole.h"
#include "diict_mmio.h"
#include "diict_uart.h"

static volatile uint32_t Milliseconds;
void SysTick_Handler(void) { Milliseconds++; }
static volatile uint32_t *CommandRegister(uint32_t Offset)
{
    return (volatile uint32_t *)(uintptr_t)(0x40020140u + Offset);
}
int main(void)
{
    char Command[CommandCapacity + 1];
    diict_uart_init(38);
    if (*CommandRegister(0) & 1u) *CommandRegister(12) = 1;
    if (!InstrumentInit()) {
        (void)NetConsoleTryWrite("APP2 INIT ERROR\n", 200000u);
        *(volatile uint32_t *)(uintptr_t)SOC_MAILBOX_ADDR = 0x41505045u;
        for (;;) { __asm volatile ("wfi"); }
    }
    *(volatile uint32_t *)(uintptr_t)SOC_MAILBOX_ADDR = 0x41505052u;
    *(volatile uint32_t *)0xe000e014u = 72000u - 1u;
    *(volatile uint32_t *)0xe000e018u = 0;
    *(volatile uint32_t *)0xe000e010u = 7;
    __asm volatile ("cpsie i");
    uint32_t Announced = Milliseconds;
    (void)NetConsoleTryWrite("APP2 READY CPU=72000000 ADC=8x200000 CTRL=UDP8081 DATA=UDP8080 SD PERF=off\n", 200000u);
    for (;;) {
        int Sampling = FirService();
        uint32_t Status = *CommandRegister(0);
        if (Status & 1u) {
            uint32_t Length = (Status >> 8) & 255u;
            int Valid = Length > 0 && Length <= CommandCapacity;
            for (uint32_t Index = 0; Index < Length && Index < CommandCapacity; Index++) {
                *CommandRegister(4) = Index;
                uint32_t Byte = *CommandRegister(8);
                Command[Index] = (char)Byte;
            }
            if (Length <= CommandCapacity) {
                if (Length && Command[Length - 1] == '\n') Length--;
                if (Length && Command[Length - 1] == '\r') Length--;
                for (uint32_t Index = 0; Index < Length; Index++)
                    if ((uint8_t)Command[Index] < 32 || (uint8_t)Command[Index] > 126) Valid = 0;
                Command[Length] = 0;
            } else Command[0] = 0;
            const char *Response = Valid ? InstrumentExecute(Command) : "@0 ERR -109,\"Invalid command text\"\n";
            /* 命令已经处理且应答已缓存，再释放邮箱；下一请求可在回包期间进入。 */
            *CommandRegister(12) = 1;
            (void)NetConsoleTryWrite(Response, 200000u);
        } else {
            if ((uint32_t)(Milliseconds - Announced) >= 1000u) {
                Announced = Milliseconds;
                (void)NetConsoleTryWrite(Sampling ? "APP2 RUN; ADC:STAT? for recovery count\n" :
                    "APP2 READY CTRL=UDP8081; *IDN? / SYST:STAT?\n", 200000u);
            }
            /* 采样时轮询故障，避免等1 ms的SysTick才恢复；停止时继续休眠。 */
            if (!Sampling) __asm volatile ("wfi");
        }
    }
}
