#ifndef DIICT_TIMER_H
#define DIICT_TIMER_H

#include <stdint.h>

/* Removable Cortex-M0 SysTick-based cycle timer for short measurements. */
#define DIICT_TIMER_BASE UINT32_C(0xe000e010)
#define DIICT_TIMER_ENABLE UINT32_C(1u << 0)
#define DIICT_TIMER_CLKSOURCE UINT32_C(1u << 2)
#define DIICT_TIMER_COUNTFLAG UINT32_C(1u << 16)
#define DIICT_TIMER_RELOAD UINT32_C(0x00ffffff)

typedef struct {
    uint32_t start_value;
    uint32_t wrapped;
} diict_timer_t;

static inline void diict_timer_start(diict_timer_t *timer)
{
    volatile uint32_t *const ctrl =
        (volatile uint32_t *)(uintptr_t)(DIICT_TIMER_BASE +
                                         UINT32_C(0x00));
    volatile uint32_t *const load =
        (volatile uint32_t *)(uintptr_t)(DIICT_TIMER_BASE +
                                         UINT32_C(0x04));
    volatile uint32_t *const value =
        (volatile uint32_t *)(uintptr_t)(DIICT_TIMER_BASE +
                                         UINT32_C(0x08));

    *ctrl = 0u;
    *load = DIICT_TIMER_RELOAD;
    *value = 0u;
    *ctrl = DIICT_TIMER_ENABLE |
            DIICT_TIMER_CLKSOURCE;
    timer->start_value = *value;
    timer->wrapped = 0u;
}

static inline uint32_t diict_timer_stop(diict_timer_t *timer)
{
    volatile uint32_t *const ctrl =
        (volatile uint32_t *)(uintptr_t)(DIICT_TIMER_BASE +
                                         UINT32_C(0x00));
    volatile uint32_t *const value =
        (volatile uint32_t *)(uintptr_t)(DIICT_TIMER_BASE +
                                         UINT32_C(0x08));
    uint32_t end_value = *value;
    uint32_t status = *ctrl; /* Reading CTRL observes and clears COUNTFLAG. */

    *ctrl = 0u;
    timer->wrapped = (status & DIICT_TIMER_COUNTFLAG) != 0u;
    return (timer->start_value - end_value) &
           DIICT_TIMER_RELOAD;
}

static inline int diict_timer_wrapped(const diict_timer_t *timer)
{
    return timer->wrapped != 0u;
}

#endif
