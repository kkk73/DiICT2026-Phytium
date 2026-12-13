#include "diict_dma.h"

static bool dma_ch_valid(uint32_t channel)
{
    return channel < DMA_CHAN_COUNT;
}

bool diict_dma_enable(void)
{
    if (*diict_dma_reg(DIICT_DMA_VERSION) != DMA_APP_VERSION) {
        return false;
    }
    *diict_dma_reg(DMA_GLOBAL_CONTROL) = DMA_GLOBAL_ENABLE;
    return true;
}

bool dma_irq_enable(uint32_t done_mask, uint32_t error_mask)
{
    if (((done_mask | error_mask) & ~UINT32_C(0x3f)) != 0u) {
        return false;
    }
    *diict_dma_reg(DMA_DONE_PENDING) = done_mask;
    *diict_dma_reg(DMA_ERROR_PENDING) = error_mask;
    *diict_dma_reg(DMA_DONE_IRQEN) = done_mask;
    *diict_dma_reg(DMA_ERROR_IRQEN) = error_mask;
    return true;
}

uint32_t dma_irq_status(void)
{
    return *diict_dma_reg(DMA_IRQ_STATUS);
}

uint32_t dma_done_pending(void)
{
    return *diict_dma_reg(DMA_DONE_PENDING) & UINT32_C(0x3f);
}

uint32_t dma_error_pending(void)
{
    return *diict_dma_reg(DMA_ERROR_PENDING) & UINT32_C(0x3f);
}

void dma_done_clear(uint32_t mask)
{
    *diict_dma_reg(DMA_DONE_PENDING) = mask & UINT32_C(0x3f);
}

void dma_error_clear(uint32_t mask)
{
    *diict_dma_reg(DMA_ERROR_PENDING) = mask & UINT32_C(0x3f);
}

bool dma_status_clear(uint32_t channel)
{
    if (!dma_ch_valid(channel)) {
        return false;
    }
    *dma_ch_reg(channel, DIICT_DMA_CONTROL) =
        DMA_CTRL_CLRSTATUS;
    return true;
}

bool dma_direct_config(uint32_t channel, uint32_t src_addr,
                             uint32_t dst_addr, uint32_t length,
                             uint32_t config)
{
    uint32_t SrcEndpoint = config & 3u;
    uint32_t DstEndpoint = (config >> 2) & 3u;
    if (!dma_ch_valid(channel) || length == 0u ||
        (SrcEndpoint != 0u && SrcEndpoint != 2u) || (DstEndpoint != 0u && DstEndpoint != 2u) ||
        (SrcEndpoint != 0u && DstEndpoint != 0u) ||
        (config & (DMA_CFG_DESCMODE | DMA_CFG_DESCVALID | DMA_CFG_REMOVED_MASK)) != 0u) {
        return false;
    }
    *dma_ch_reg(channel, DMA_SRC_ADDR) = src_addr;
    *dma_ch_reg(channel, DMA_DST_ADDR) = dst_addr;
    *dma_ch_reg(channel, DIICT_DMA_LENGTH) = length;
    *dma_ch_reg(channel, DIICT_DMA_CONFIG) = config;
    return true;
}

bool dma_desc_config(uint32_t channel, uint32_t head,
                                 uint32_t budget, uint32_t loop_count,
                                 uint32_t config)
{
    if (!dma_ch_valid(channel) || head < UINT32_C(0x20000000) ||
        head > UINT32_C(0x2000ffe0) || (config & DMA_CFG_REMOVED_MASK) != 0u ||
        (head & (DMA_DESC_BYTES - 1u)) != 0u || budget == 0u ||
        (config & DMA_CFG_DESCMODE) == 0u ||
        (config & DMA_CFG_DESCVALID) != 0u) {
        return false;
    }
    /* budget remains in the API for source compatibility.  RTL applies one
       fixed 1024-descriptor safety ceiling and exposes it at the old CSR. */
    (void)budget;
    *dma_ch_reg(channel, DMA_DESC_HEAD) = head;
    *dma_ch_reg(channel, DMA_LOOP_COUNT) = loop_count;
    *dma_ch_reg(channel, DIICT_DMA_CONFIG) = config;
    return true;
}

bool diict_dma_start(uint32_t channel)
{
    if (!dma_ch_valid(channel)) {
        return false;
    }
    *dma_ch_reg(channel, DIICT_DMA_CONTROL) = DMA_CONTROL_START;
    return true;
}

bool diict_dma_stop(uint32_t channel)
{
    if (!dma_ch_valid(channel)) {
        return false;
    }
    *dma_ch_reg(channel, DIICT_DMA_CONTROL) = DMA_CONTROL_STOP;
    return true;
}

uint32_t diict_dma_status(uint32_t channel)
{
    if (!dma_ch_valid(channel)) {
        return DMA_ERROR;
    }
    return *dma_ch_reg(channel, DIICT_DMA_STATUS);
}

uint32_t dma_error_code(uint32_t channel)
{
    if (!dma_ch_valid(channel)) {
        return 1u;
    }
    return *dma_ch_reg(channel, DMA_ERROR_CODE);
}

uint32_t dma_desc_count(uint32_t channel)
{
    if (!dma_ch_valid(channel)) {
        return 0u;
    }
    return *dma_ch_reg(channel, DMA_COMPLETED_DESC);
}

bool diict_dma_wait(uint32_t channel, uint32_t timeout, uint32_t *status_out)
{
    uint32_t status = diict_dma_status(channel);

    if (!dma_ch_valid(channel) || status_out == (uint32_t *)0) {
        return false;
    }
    while ((status & (DMA_DONE | DMA_ERROR)) == 0u &&
           timeout != 0u) {
        status = diict_dma_status(channel);
        --timeout;
    }
    *status_out = status;
    return (status & DMA_DONE) != 0u &&
           (status & DMA_ERROR) == 0u;
}
