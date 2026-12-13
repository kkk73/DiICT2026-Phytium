#include "diict_mmio.h"
#include "diict_uart.h"

void diict_uart_init(uint16_t baud_div)
{
    *diict_uart_reg(UART_BAUD_DIV) = baud_div;
    *diict_uart_reg(DIICT_UART_CONTROL) = UART_CTRL_TXEN | UART_CTRL_RXEN;
}

int diict_uart_getc(uint8_t *value)
{
    volatile uint32_t *const status = diict_uart_reg(DIICT_UART_STATUS);

    if ((value == (uint8_t *)0) || ((*status & UART_RX_EMPTY) != 0u)) {
        return 0;
    }
    *value = (uint8_t)(*diict_uart_reg(DIICT_UART_DATA) & UINT32_C(0xff));
    return 1;
}

void diict_uart_putc(uint8_t value)
{
    volatile uint32_t *const status = diict_uart_reg(DIICT_UART_STATUS);
    volatile uint32_t *const data = diict_uart_reg(DIICT_UART_DATA);

    while ((*status & UART_TX_FULL) != 0u) {
    }
    *data = value;
}

void diict_uart_write(const uint8_t *data, size_t length)
{
    size_t index;

    for (index = 0u; index < length; ++index) {
        diict_uart_putc(data[index]);
    }
}

void diict_uart_flush(void)
{
    volatile uint32_t *const status = diict_uart_reg(DIICT_UART_STATUS);

    while ((*status & (UART_TX_EMPTY |
                       UART_TX_BUSY)) !=
           UART_TX_EMPTY) {
    }
}
