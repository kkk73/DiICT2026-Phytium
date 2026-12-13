#ifndef DIICT_MMIO_H
#define DIICT_MMIO_H

#include <stdint.h>

/* Physical 16 KiB SRAM top 16 bytes are reserved for the CPU monitor. */
#define SOC_MAILBOX_ADDR UINT32_C(0x20003ff0)

#define DIICT_UART0_BASE UINT32_C(0x40004000)

#define DIICT_UART_DATA       UINT32_C(0x00)
#define DIICT_UART_STATUS     UINT32_C(0x04)
#define DIICT_UART_CONTROL    UINT32_C(0x08)
#define UART_BAUD_DIV   UINT32_C(0x0c)
#define UART_FIFO_LEVEL UINT32_C(0x10)
#define DIICT_UART_WATERMARK  UINT32_C(0x14)
#define UART_IRQ_STATUS UINT32_C(0x18)
#define UART_IRQ_ENABLE UINT32_C(0x1c)
#define DIICT_UART_VERSION     UINT32_C(0x20)

#define UART_TX_EMPTY UINT32_C(1u << 0)
#define UART_TX_FULL  UINT32_C(1u << 1)
#define UART_RX_EMPTY UINT32_C(1u << 2)
#define UART_TX_BUSY  UINT32_C(1u << 4)

#define UART_CTRL_TXEN UINT32_C(1u << 0)
#define UART_CTRL_RXEN UINT32_C(1u << 1)

/* ADC/FIR/UDP registers: 0x40020000, definitions in AppDriver.h, IRQ11. */

#define DIICT_DMA_BASE UINT32_C(0x40030000)

#define DIICT_DMA_ID              UINT32_C(0x000)
#define DIICT_DMA_VERSION         UINT32_C(0x004)
#define DMA_GLOBAL_CONTROL  UINT32_C(0x008)
#define DMA_GLOBAL_STATUS   UINT32_C(0x00c)
#define DMA_DONE_PENDING    UINT32_C(0x010)
#define DMA_ERROR_PENDING   UINT32_C(0x014)
#define DMA_DONE_IRQEN UINT32_C(0x018)
#define DMA_ERROR_IRQEN UINT32_C(0x01c)
#define DMA_IRQ_STATUS      UINT32_C(0x020)
#define DMA_SCHED_STATUS    UINT32_C(0x024)
/* 应用版0x028..0x088为保留统计地址，固定读零。 */
#define DMA_APP_VERSION UINT32_C(0x00030000)

#define DMA_GLOBAL_ENABLE UINT32_C(1u << 0)
#define DMA_CHAN_COUNT UINT32_C(6)
#define DMA_CHAN_BASE UINT32_C(0x100)
#define DMA_CHAN_STRIDE UINT32_C(0x80)

#define DMA_SRC_ADDR       UINT32_C(0x00)
#define DMA_DST_ADDR       UINT32_C(0x04)
#define DIICT_DMA_LENGTH         UINT32_C(0x08)
#define DIICT_DMA_CONFIG         UINT32_C(0x0c)
/* DESC_HEAD and LOOP_COUNT become live descriptor/loop cursors after START. */
#define DMA_DESC_HEAD      UINT32_C(0x10)
#define DMA_LOOP_COUNT     UINT32_C(0x14)
/* Compatibility CSR: fixed read-only value 1024; writes are ignored. */
#define DMA_DESC_BUDGET    UINT32_C(0x18)
/* Channel offset 0x1c is reserved in DMA interface v2 (reads zero). */
#define DIICT_DMA_CONTROL        UINT32_C(0x20)
#define DIICT_DMA_STATUS         UINT32_C(0x24)
/* Live aliases of SRC_ADDR, DST_ADDR and LENGTH after START. */
#define DMA_CUR_SRC        UINT32_C(0x28)
#define DMA_CUR_DST        UINT32_C(0x2c)
#define DIICT_DMA_REMAIN         UINT32_C(0x30)
/* Live alias of DESC_HEAD after START. */
#define DMA_CUR_DESC       UINT32_C(0x34)
#define DMA_COMPLETED_DESC UINT32_C(0x38)
#define DMA_ERROR_CODE     UINT32_C(0x50)
/* Compatibility CSRs: descriptor tag/epoch state was removed; read as zero. */
#define DMA_LAST_TAG       UINT32_C(0x54)
#define DMA_LAST_EPOCH     UINT32_C(0x58)

#define DMA_CFG_SRCMEM UINT32_C(0u << 0)
#define DMA_CFG_DSTMEM UINT32_C(0u << 2)
#define DMA_CFG_SRCINC    UINT32_C(1u << 4)
#define DMA_CFG_DSTINC    UINT32_C(1u << 5)
#define DMA_CFG_DESCMODE  UINT32_C(1u << 6)
#define DMA_CFG_IRQDONE   UINT32_C(1u << 7)
#define DMA_CFG_IRQERR  UINT32_C(1u << 8)
#define DMA_CFG_CIRCULAR   UINT32_C(1u << 15)
#define DMA_CFG_CHAIN      UINT32_C(1u << 16)
#define DMA_CFG_DESCVALID UINT32_C(1u << 17)
#define DMA_CFG_SRCUART UINT32_C(2u << 0)
#define DMA_CFG_DSTUART UINT32_C(2u << 2)
/* Endpoint value 1 and CONFIG bits 9, 10, 18 are unsupported in App DMA. */
#define DMA_CFG_REMOVED_MASK ((UINT32_C(1) << 9) | (UINT32_C(1) << 10) | (UINT32_C(1) << 18))

#define DMA_CONTROL_START  UINT32_C(1u << 0)
#define DMA_CONTROL_STOP   UINT32_C(1u << 2)
#define DMA_CTRL_CLRSTATUS UINT32_C(1u << 3)

#define DMA_RUNNING UINT32_C(1u << 1)
#define DMA_STOPPING UINT32_C(1u << 2)
#define DMA_STOPPED UINT32_C(1u << 3)
#define DMA_DONE    UINT32_C(1u << 4)
#define DMA_ERROR   UINT32_C(1u << 5)
#define DMA_DESC_BYTES UINT32_C(32)
#define DMA_DESC_WORDS UINT32_C(6)
#define DMA_DESC_MAGIC UINT32_C(0x444D4131)

#define CM0_NVIC_ISER UINT32_C(0xe000e100)
#define CM0_NVIC_ICPR UINT32_C(0xe000e280)

static inline volatile uint32_t *diict_uart_reg(uint32_t offset)
{
    return (volatile uint32_t *)(uintptr_t)(DIICT_UART0_BASE + offset);
}

static inline volatile uint32_t *diict_dma_reg(uint32_t offset)
{
    return (volatile uint32_t *)(uintptr_t)(DIICT_DMA_BASE + offset);
}

static inline volatile uint32_t *dma_ch_reg(uint32_t channel,
                                                        uint32_t offset)
{
    return diict_dma_reg(DMA_CHAN_BASE +
                         channel * DMA_CHAN_STRIDE + offset);
}

static inline volatile uint32_t *cm0_nvic_reg(uint32_t address)
{
    return (volatile uint32_t *)(uintptr_t)address;
}

#endif
