#ifndef DIICT_DMA_H
#define DIICT_DMA_H

#include <stdbool.h>
#include <stdint.h>

#include "diict_mmio.h"

typedef struct {
    uint32_t src_addr;
    uint32_t dst_addr;
    uint32_t length;
    uint32_t config;
    uint32_t next_desc;
    uint32_t magic;
    /* Retained padding keeps each descriptor slot 32-byte aligned/strided.
       Hardware fetches only the six words above. */
    uint32_t reserved[2];
} dma_desc_t;

_Static_assert(sizeof(dma_desc_t) == DMA_DESC_BYTES,
               "DMA descriptor slot must remain 32 bytes");

bool diict_dma_enable(void);
bool dma_irq_enable(uint32_t done_mask, uint32_t error_mask);
uint32_t dma_irq_status(void);
uint32_t dma_done_pending(void);
uint32_t dma_error_pending(void);
void dma_done_clear(uint32_t mask);
void dma_error_clear(uint32_t mask);
bool dma_status_clear(uint32_t channel);
bool dma_direct_config(uint32_t channel, uint32_t src_addr,
                             uint32_t dst_addr, uint32_t length,
                             uint32_t config);
bool dma_desc_config(uint32_t channel, uint32_t head,
                                 uint32_t budget, uint32_t loop_count,
                                 uint32_t config);
bool diict_dma_start(uint32_t channel);
bool diict_dma_stop(uint32_t channel);
bool diict_dma_wait(uint32_t channel, uint32_t timeout,
                    uint32_t *status_out);
uint32_t diict_dma_status(uint32_t channel);
uint32_t dma_error_code(uint32_t channel);
uint32_t dma_desc_count(uint32_t channel);

#endif
