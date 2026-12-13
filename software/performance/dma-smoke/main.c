#include <stdint.h>

#include "diict_dma.h"
#ifdef DMA_USE_BRAM
#include "diict_cycle_timer.h"
#endif

#define DMA_MAILBOX_ADDR SOC_MAILBOX_ADDR
#define DMA_PASS         UINT32_C(0x444d4150)
#define DMA_FAIL         UINT32_C(0x444d4146)

#define DIRECT_SRC_BASE  UINT32_C(0x20001000)
#define DIRECT_DST_BASE  UINT32_C(0x20001800)
#define CHAIN_SRC_BASE   UINT32_C(0x20001200)
#define CHAIN_DST_BASE   UINT32_C(0x20001300)
#define LOOP_SRC_BASE    UINT32_C(0x20001400)
#define LOOP_DST_BASE    UINT32_C(0x20001500)
#define DESC_BASE        UINT32_C(0x20002000)

static volatile uint32_t *const dma_mailbox =
    (volatile uint32_t *)(uintptr_t)DMA_MAILBOX_ADDR;

static uint32_t dma_word(uint32_t channel, uint32_t index)
{
    return UINT32_C(0xa5000000) | (channel << 16) |
           (index * UINT32_C(0x01020304));
}

static void dma_fill_words(uint32_t address, uint32_t channel)
{
    volatile uint32_t *const words = (volatile uint32_t *)(uintptr_t)address;
    uint32_t index;

    for (index = 0u; index < 4u; ++index) {
        words[index] = dma_word(channel, index);
    }
}

static int dma_check_words(uint32_t address, uint32_t channel)
{
    volatile const uint32_t *const words =
        (volatile const uint32_t *)(uintptr_t)address;
    uint32_t index;

    for (index = 0u; index < 4u; ++index) {
        if (words[index] != dma_word(channel, index)) {
            return 0;
        }
    }
    return 1;
}

static void dma_write_descriptor(uint32_t address, uint32_t src, uint32_t dst,
                                 uint32_t config, uint32_t next, uint32_t tag)
{
    volatile dma_desc_t *const descriptor =
        (volatile dma_desc_t *)(uintptr_t)address;

    descriptor->src_addr = src;
    descriptor->dst_addr = dst;
    descriptor->length = 16u;
    descriptor->next_desc = next;
    descriptor->magic = DMA_DESC_MAGIC;
    descriptor->reserved[0] = tag;
    descriptor->reserved[1] = ~tag;
    // DESC_VALID is published last so a concurrently scheduled DMA fetch
    // cannot observe a partially initialized descriptor.
    descriptor->config = config;
}

static int dma_wait_ok(uint32_t channel)
{
    uint32_t status;

    if (!diict_dma_wait(channel, UINT32_C(1000000), &status)) {
        return 0;
    }
    return (status & DMA_DONE) != 0u;
}

int main(void)
{
    const uint32_t direct_config = DMA_CFG_SRCINC |
                                   DMA_CFG_DSTINC |
                                   DMA_CFG_IRQDONE;
    const uint32_t descriptor_launch = DMA_CFG_DESCMODE |
                                       DMA_CFG_IRQDONE;
    const uint32_t chain_config = DMA_CFG_SRCINC |
                                   DMA_CFG_DSTINC |
                                   DMA_CFG_IRQDONE |
                                   DMA_CFG_CHAIN |
                                   DMA_CFG_DESCVALID;
    const uint32_t terminal_config = DMA_CFG_SRCINC |
                                      DMA_CFG_DSTINC |
                                      DMA_CFG_IRQDONE |
                                      DMA_CFG_DESCVALID;
    const uint32_t loop_config = chain_config | UINT32_C(1u << 15);
    uint32_t channel;
    int ok = 1;

    if (!diict_dma_enable()) {
        ok = 0;
    }

    // Scenario 1: one ordinary channel, one 16-byte memory-to-memory block.
    dma_fill_words(DIRECT_SRC_BASE, 0u);
    if (!dma_status_clear(0u) ||
        !dma_direct_config(0u, DIRECT_SRC_BASE, DIRECT_DST_BASE, 16u,
                                  direct_config) ||
        !diict_dma_start(0u) || !dma_wait_ok(0u) ||
        !dma_check_words(DIRECT_DST_BASE, 0u)) {
        ok = 0;
    }

    // Scenario 2: six independent direct transfers.  The common DMA engine
    // is started only after all six configurations are visible to it.
    for (channel = 0u; channel < DMA_CHAN_COUNT; ++channel) {
        dma_fill_words(DIRECT_SRC_BASE + channel * 0x40u, channel + 1u);
        if (!dma_status_clear(channel) ||
            !dma_direct_config(channel,
                                     DIRECT_SRC_BASE + channel * 0x40u,
                                     DIRECT_DST_BASE + channel * 0x40u,
                                     16u, direct_config)) {
            ok = 0;
        }
    }
    for (channel = 0u; channel < DMA_CHAN_COUNT; ++channel) {
        if (!diict_dma_start(channel)) {
            ok = 0;
        }
    }
    for (channel = 0u; channel < DMA_CHAN_COUNT; ++channel) {
        if (!dma_wait_ok(channel) ||
            !dma_check_words(DIRECT_DST_BASE + channel * 0x40u, channel + 1u)) {
            ok = 0;
        }
    }

    // Scenario 3: two descriptors, with an explicit chain terminator.
    dma_fill_words(CHAIN_SRC_BASE, 7u);
    dma_fill_words(CHAIN_SRC_BASE + 0x40u, 8u);
    dma_write_descriptor(DESC_BASE, CHAIN_SRC_BASE, CHAIN_DST_BASE,
                         chain_config, DESC_BASE + DMA_DESC_BYTES,
                         0x1001u);
    dma_write_descriptor(DESC_BASE + DMA_DESC_BYTES,
                         CHAIN_SRC_BASE + 0x40u, CHAIN_DST_BASE + 0x40u,
                         terminal_config, 0u, 0x1002u);
    if (!dma_status_clear(0u) ||
        !dma_desc_config(0u, DESC_BASE,
                                     descriptor_launch) ||
        !diict_dma_start(0u) || !dma_wait_ok(0u) ||
        !dma_check_words(CHAIN_DST_BASE, 7u) ||
        !dma_check_words(CHAIN_DST_BASE + 0x40u, 8u)) {
        ok = 0;
    }

    // Scenario 4: the removed circular flag must fail before payload.
    dma_fill_words(LOOP_SRC_BASE, 9u);
    dma_write_descriptor(DESC_BASE + 2u * DMA_DESC_BYTES,
                         LOOP_SRC_BASE, LOOP_DST_BASE, loop_config,
                         DESC_BASE + 2u * DMA_DESC_BYTES,
                         0x2001u);
    if (!dma_status_clear(1u) ||
        !dma_desc_config(1u,
                                     DESC_BASE + 2u * DMA_DESC_BYTES,
                                     descriptor_launch | DMA_CFG_IRQERR) ||
        !diict_dma_start(1u)) {
        ok = 0;
    }

    {
        uint32_t status;
        if (diict_dma_wait(1u, UINT32_C(1000000), &status) ||
            (status & DMA_ERROR) == 0u || dma_error_code(1u) != 1u) {
            ok = 0;
        }
    }

#ifdef DMA_USE_BRAM
    {
        volatile uint32_t *const source = (volatile uint32_t *)(uintptr_t)UINT32_C(0x60000000);
        volatile uint32_t *const destination = (volatile uint32_t *)(uintptr_t)UINT32_C(0x60002000);
        volatile uint32_t *const info = (volatile uint32_t *)(uintptr_t)UINT32_C(0x20003000);
        diict_timer_t timer;
        uint32_t elapsed, status;
        for (uint32_t index=0u; index<1024u; ++index) {
            source[index]=UINT32_C(0x7e31a500) ^ (index*UINT32_C(0x010307));
            destination[index]=0u;
        }
        if (!dma_status_clear(0u) ||
            !dma_direct_config(0u,UINT32_C(0x60000000),UINT32_C(0x60002000),4096u,direct_config)) ok=0;
        *diict_dma_reg(DMA_GLOBAL_CONTROL)=DMA_GLOBAL_CLRCTRS;
        diict_timer_start(&timer);
        if (!diict_dma_start(0u) || !diict_dma_wait(0u,UINT32_C(1000000),&status)) ok=0;
        elapsed=diict_timer_stop(&timer);
        for (uint32_t index=0u; index<1024u; ++index)
            if (destination[index] != (UINT32_C(0x7e31a500) ^ (index*UINT32_C(0x010307)))) ok=0;
        info[0]=*diict_dma_reg(DMA_DATA_BITS); info[1]=4096u;
        for (uint32_t index=0u; index<21u; ++index) info[2u+index]=*diict_dma_reg(DMAP_CYCLES+index*4u);
        info[23]=*diict_dma_reg(DMA_TOTAL_BYTES);
        info[24]=*diict_dma_reg(DMA_TOTAL_RBEATS); info[25]=*diict_dma_reg(DMA_TOTAL_WBEATS);
        info[26]=elapsed; info[27]=72000000u;
    }
    *dma_mailbox = ok ? UINT32_C(0x42414e50) : UINT32_C(0x42414e46);
#else
    *dma_mailbox = ok ? DMA_PASS : DMA_FAIL;
    #endif
    for (;;) {
        __asm volatile ("wfi");
    }
}
