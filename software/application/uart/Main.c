#include <stdint.h>

#include "diict_uart.h"

int main(void)
{
    static const uint8_t message[] = "M0 UART\n";

    diict_uart_init(0u);
    diict_uart_write(message, sizeof(message) - 1u);
    diict_uart_flush();

    for (;;) {
        __asm volatile ("wfi");
    }
}
