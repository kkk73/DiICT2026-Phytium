#ifndef DIICT_FIR_H
#define DIICT_FIR_H

#include <stdbool.h>
#include <stdint.h>

#include "diict_mmio.h"

bool fir_state_reset(void);
bool fir_taps_set(uint8_t taps);
bool fir_shift_set(uint8_t shift);
bool fir_coeff_load(const int16_t *coefficients, uint32_t count);
bool diict_fir_commit(uint32_t previous_epoch);
bool diict_fir_push(int16_t sample);
bool diict_fir_pop(int16_t *sample);

#endif
