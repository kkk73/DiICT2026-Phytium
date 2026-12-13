#ifndef DIICT_UART_H
#define DIICT_UART_H

#include <stddef.h>
#include <stdint.h>

void diict_uart_init(uint16_t baud_div);
/* Returns one when a byte was available; this call never waits. */
int diict_uart_getc(uint8_t *value);
void diict_uart_putc(uint8_t value);
void diict_uart_write(const uint8_t *data, size_t length);
void diict_uart_flush(void);

#endif
