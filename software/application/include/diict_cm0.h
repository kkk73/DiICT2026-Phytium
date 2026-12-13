#ifndef DIICT_CM0_H
#define DIICT_CM0_H

#include <stdint.h>

#include "diict_mmio.h"

#define CM0_DMA_IRQ UINT32_C(15)

static inline void cm0_irq_enable(uint32_t irq_number)
{
    if (irq_number < 32u) {
        *cm0_nvic_reg(CM0_NVIC_ISER) = UINT32_C(1) << irq_number;
    }
}

static inline void cm0_irq_clear(uint32_t irq_number)
{
    if (irq_number < 32u) {
        *cm0_nvic_reg(CM0_NVIC_ICPR) = UINT32_C(1) << irq_number;
    }
}

#endif
