#include <stdint.h>

#include "diict_cm0.h"
#include "diict_dma.h"

#define IRQ_MAILBOX_ADDR SOC_MAILBOX_ADDR
#define IRQ_PASS         UINT32_C(0x49525150)
#define IRQ_FAIL         UINT32_C(0x49525146)

#define IRQ_SRC_BASE     UINT32_C(0x20001000)
#define IRQ_DST_BASE     UINT32_C(0x20001100)

static volatile uint32_t *const irq_mailbox =
    (volatile uint32_t *)(uintptr_t)IRQ_MAILBOX_ADDR;
static volatile uint32_t dma_done_seen;
static volatile uint32_t dma_error_seen;
static volatile uint32_t dma_irq_count;

void DMA_IRQHandler(void)
{
    const uint32_t done = dma_done_pending();
    const uint32_t error = dma_error_pending();

    dma_done_seen |= done;
    dma_error_seen |= error;
    ++dma_irq_count;
    // Pending registers are W1C.  Read both first so a simultaneous DONE and
    // ERROR bitmap is acknowledged without dropping either event.
    dma_done_clear(done);
    dma_error_clear(error);
}

static uint32_t irq_word(uint32_t channel, uint32_t index)
{
    return UINT32_C(0xc3000000) | (channel << 16) |
           (index * UINT32_C(0x01010101));
}

static void irq_fill(uint32_t address, uint32_t channel)
{
    volatile uint32_t *const words = (volatile uint32_t *)(uintptr_t)address;
    uint32_t index;

    for (index = 0u; index < 4u; ++index) {
        words[index] = irq_word(channel, index);
    }
}

static int irq_check(uint32_t address, uint32_t channel)
{
    volatile const uint32_t *const words =
        (volatile const uint32_t *)(uintptr_t)address;
    uint32_t index;

    for (index = 0u; index < 4u; ++index) {
        if (words[index] != irq_word(channel, index)) {
            return 0;
        }
    }
    return 1;
}

static int irq_wait_mask(volatile uint32_t *value, uint32_t mask)
{
    uint32_t timeout = UINT32_C(1000000);

    while ((*value & mask) != mask && timeout != 0u) {
        --timeout;
    }
    return timeout != 0u;
}

int main(void)
{
    const uint32_t good_config = DMA_CFG_SRCINC |
                                 DMA_CFG_DSTINC |
                                 DMA_CFG_IRQDONE;
    const uint32_t error_config = DMA_CFG_SRCINC |
                                  DMA_CFG_DSTINC |
                                  DMA_CFG_IRQERR;
    uint32_t status;
    int ok = 1;

    irq_fill(IRQ_SRC_BASE, 0u);
    irq_fill(IRQ_SRC_BASE + 0x40u, 1u);
    irq_fill(IRQ_SRC_BASE + 0x80u, 2u);
    if (!diict_dma_enable() || !dma_irq_enable(UINT32_C(0x07),
                                                       UINT32_C(0x04))) {
        ok = 0;
    }
    cm0_irq_enable(CM0_DMA_IRQ);

    // Two simultaneous direct jobs must be reported in one or more ISR
    // invocations as a DONE bitmap containing both channels.
    if (!dma_status_clear(0u) || !dma_status_clear(1u) ||
        !dma_direct_config(0u, IRQ_SRC_BASE, IRQ_DST_BASE, 16u,
                                 good_config) ||
        !dma_direct_config(1u, IRQ_SRC_BASE + 0x40u,
                                 IRQ_DST_BASE + 0x40u, 16u, good_config) ||
        !diict_dma_start(0u) || !diict_dma_start(1u) ||
        !irq_wait_mask(&dma_done_seen, UINT32_C(0x03)) ||
        !irq_check(IRQ_DST_BASE, 0u) ||
        !irq_check(IRQ_DST_BASE + 0x40u, 1u) || dma_irq_count == 0u) {
        ok = 0;
    }

    // A zero-length direct transfer is rejected at START by the RTL's
    // valid_payload_cfg() check (CONFIG error code 1).  Program it through
    // the public CSR to exercise the actual error/IRQ path.
    if (!dma_status_clear(2u)) {
        ok = 0;
    }
    *dma_ch_reg(2u, DMA_SRC_ADDR) = IRQ_SRC_BASE + 0x80u;
    *dma_ch_reg(2u, DMA_DST_ADDR) = IRQ_DST_BASE + 0x80u;
    *dma_ch_reg(2u, DIICT_DMA_LENGTH) = 0u;
    *dma_ch_reg(2u, DIICT_DMA_CONFIG) = error_config;
    if (!diict_dma_start(2u) ||
        !irq_wait_mask(&dma_error_seen, UINT32_C(0x04)) ||
        dma_error_code(2u) != 1u) {
        ok = 0;
    }

    // ISR has already W1C-cleared the pending bit.  Clear the channel's
    // sticky ERROR status, repair LENGTH, and prove the same channel runs.
    if (dma_error_pending() != 0u ||
        !dma_status_clear(2u) ||
        !dma_direct_config(2u, IRQ_SRC_BASE + 0x80u,
                                 IRQ_DST_BASE + 0x80u, 16u, good_config) ||
        !diict_dma_start(2u) ||
        !irq_wait_mask(&dma_done_seen, UINT32_C(0x07)) ||
        !irq_check(IRQ_DST_BASE + 0x80u, 2u)) {
        ok = 0;
    }

    status = diict_dma_status(2u);
    if ((status & DMA_ERROR) != 0u) {
        ok = 0;
    }
    *irq_mailbox = ok ? IRQ_PASS : IRQ_FAIL;
    for (;;) {
        __asm volatile ("wfi");
    }
}
