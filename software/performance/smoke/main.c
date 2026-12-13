#include <stdint.h>

#include "diict_mmio.h"
#include "diict_uart.h"

#define SMOKE_MAILBOX_ADDR SOC_MAILBOX_ADDR
#define SMOKE_MAGIC        UINT32_C(0x534d4f4b)
#define SMOKE_SRAM_WORDS   4u
#define SMOKE_HEARTBEAT_DELAY UINT32_C(25000000)

#ifndef BOARD_BAUD_DIV
#define BOARD_BAUD_DIV 26u
#endif

volatile uint32_t g_smoke_data = UINT32_C(0x13579bdf);
volatile uint32_t g_smoke_bss;

static int smoke_sram(void)
{
    static const uint32_t patterns[SMOKE_SRAM_WORDS] = {
        UINT32_C(0x11223344), UINT32_C(0xA5B6C7D8),
        UINT32_C(0x5AA59669), UINT32_C(0xC33C9669)
    };
    volatile uint32_t *const test_words =
        (volatile uint32_t *)(uintptr_t)UINT32_C(0x20001000);
    uint32_t index;

    for (index = 0u; index < SMOKE_SRAM_WORDS; ++index) {
        test_words[index] = patterns[index];
    }
    for (index = 0u; index < SMOKE_SRAM_WORDS; ++index) {
        if (test_words[index] != patterns[index]) {
            return 0;
        }
    }
    return 1;
}

int main(void)
{
    volatile uint32_t *const mailbox =
        (volatile uint32_t *)(uintptr_t)SMOKE_MAILBOX_ADDR;
    static const uint8_t boot_message[] = "BOOT\r\n";
    static const uint8_t sram_ok_message[] = "SRAM OK\r\n";
    static const uint8_t sram_fail_message[] = "SRAM FAIL\r\n";
    static const uint8_t pass_message[] = "PASS\r\n";
    uint32_t delay;

    /* The data/BSS and MMIO checks use the same local SRAM as the mailbox. */
    g_smoke_bss = g_smoke_data;

    /* The 72 MHz FPGA image sets DIV=38 (about 115385 baud). */
    diict_uart_init(BOARD_BAUD_DIV);
    diict_uart_write(boot_message, sizeof(boot_message) - 1u);

    if ((g_smoke_bss != UINT32_C(0x13579bdf)) || !smoke_sram()) {
        diict_uart_write(sram_fail_message, sizeof(sram_fail_message) - 1u);
        for (;;) {
            __asm volatile ("wfi");
        }
    }

    diict_uart_write(sram_ok_message, sizeof(sram_ok_message) - 1u);
    *mailbox = SMOKE_MAGIC;
    for (;;) {
        diict_uart_write(pass_message, sizeof(pass_message) - 1u);
        diict_uart_flush();
        /* No timer is present in this smoke image; this is a visible delay. */
        for (delay = 0u; delay < SMOKE_HEARTBEAT_DELAY; ++delay) {
            __asm volatile ("" ::: "memory");
        }
    }
}
