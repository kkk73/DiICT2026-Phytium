#include <stdint.h>

#include "diict_fir.h"

#define FIR_MAILBOX_ADDR SOC_MAILBOX_ADDR
#define FIR_PASS         UINT32_C(0x46495250)
#define FIR_FAIL         UINT32_C(0x46495246)

static volatile uint32_t *const fir_mailbox =
    (volatile uint32_t *)(uintptr_t)FIR_MAILBOX_ADDR;

static int fir_mismatch(int16_t actual, int16_t expected)
{
    return actual != expected;
}

int main(void)
{
    static int16_t coefficients[41];
    const int16_t test_samples[4] = {10000, -10000, 32767, -32768};
    const int16_t expected[4] = {5000, -5000, 16384, -16384};
    int16_t output0;
    int16_t output1;
    int16_t sample0;
    int16_t sample1;
    uint32_t epoch;
    uint32_t index;
    uint32_t errors = 0u;

    coefficients[40] = (int16_t)0x4000;
    epoch = *diict_fir_reg(FIR_COEFF_EPOCH);
    if (!fir_state_reset() ||
        !fir_shift_set(15u) ||
        !fir_coeff_load(coefficients, FIR_COEFF_COUNT) ||
        !diict_fir_commit(epoch)) {
        *fir_mailbox = FIR_FAIL;
        goto done;
    }

    // The center tap is delayed by 40 samples.  The scalar FFA wrapper only
    // emits a pair after two consecutive inputs, so push and pop in pairs.
    // The four vectors are followed by 40 zeros to flush all four results.
    for (index = 0u; index < 44u && errors == 0u; index += 2u) {
        sample0 = (index < 4u) ? test_samples[index] : 0;
        sample1 = (index + 1u < 4u) ? test_samples[index + 1u] : 0;
        if (!diict_fir_push(sample0) ||
            !diict_fir_push(sample1) ||
            !diict_fir_pop(&output0) ||
            fir_mismatch(output0, (index >= 40u) ? expected[index - 40u] : 0) ||
            !diict_fir_pop(&output1) ||
            fir_mismatch(output1, (index + 1u >= 40u) ? expected[index - 39u] : 0)) {
            ++errors;
        }
    }

    *fir_mailbox = (errors == 0u) ? FIR_PASS : FIR_FAIL;
done:
    for (;;) {
        __asm volatile ("wfi");
    }
}
