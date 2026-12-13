#include "diict_fir.h"

#define DIICT_FIR_TIMEOUT UINT32_C(1000000)

static bool fir_status_wait(uint32_t mask, uint32_t value)
{
    volatile uint32_t *const status = diict_fir_reg(DIICT_FIR_STATUS);
    uint32_t timeout = DIICT_FIR_TIMEOUT;

    while (((*status & mask) != value) && (timeout != 0u)) {
        --timeout;
    }
    return timeout != 0u;
}

bool fir_state_reset(void)
{
    *diict_fir_reg(DIICT_FIR_CONTROL) = FIR_CTRL_RSTSTATE;
    return fir_status_wait(FIR_BUSY, 0u);
}

bool fir_taps_set(uint8_t taps)
{
    if (taps == 0u || taps > 82u || !fir_status_wait(FIR_BUSY, 0u)) return false;
    *diict_fir_reg(FIR_TAP_COUNT) = taps;
    return *diict_fir_reg(FIR_TAP_COUNT) == taps;
}

bool fir_shift_set(uint8_t shift)
{
    uint32_t readback;

    if (shift > 31u) {
        return false;
    }
    *diict_fir_reg(FIR_OUTPUT_SHIFT) = (uint32_t)shift;
    readback = *diict_fir_reg(FIR_OUTPUT_SHIFT);
    return (readback & UINT32_C(0x1f)) == (uint32_t)shift;
}

bool fir_coeff_load(const int16_t *coefficients, uint32_t count)
{
    uint32_t index;

    if ((coefficients == (const int16_t *)0) || (count == 0u || count > FIR_COEFF_COUNT)) {
        return false;
    }
    for (index = 0u; index < FIR_COEFF_COUNT; ++index) {
        *diict_fir_reg(FIR_COEFF_BASE + index * FIR_COEFF_STRIDE) =
            (index < count) ? (uint32_t)(uint16_t)coefficients[index] : 0u;
    }
    return true;
}

bool diict_fir_commit(uint32_t previous_epoch)
{
    volatile uint32_t *const epoch = diict_fir_reg(FIR_COEFF_EPOCH);
    uint32_t timeout = DIICT_FIR_TIMEOUT;

    *diict_fir_reg(DIICT_FIR_CONTROL) = FIR_CTRL_COMMIT;
    while ((*epoch == previous_epoch) && (timeout != 0u)) {
        --timeout;
    }
    return timeout != 0u;
}

bool diict_fir_push(int16_t sample)
{
    volatile uint32_t *const input = diict_fir_reg(FIR_INPUT_DATA);

    // The endpoint's AXI write response naturally waits for FIR ready.  The
    // status poll documents the software contract and avoids issuing a new
    // sample while a previous transaction is still visible to software.
    if (!fir_status_wait(FIR_INPUT_READY,
                               FIR_INPUT_READY)) {
        return false;
    }
    *input = (uint32_t)(uint16_t)sample;
    return true;
}

bool diict_fir_pop(int16_t *sample)
{
    volatile uint32_t *const output = diict_fir_reg(FIR_OUTPUT_DATA);
    uint32_t timeout = DIICT_FIR_TIMEOUT;
    uint32_t status;

    if (sample == (int16_t *)0) {
        return false;
    }
    do {
        status = *diict_fir_reg(DIICT_FIR_STATUS);
        if ((status & FIR_STATUS_OUTVALID) != 0u) {
            *sample = (int16_t)(uint16_t)(*output & UINT32_C(0xffff));
            return true;
        }
        --timeout;
    } while (timeout != 0u);
    return false;
}
