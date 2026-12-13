#include <stdint.h>

#include "diict_dma.h"
#include "diict_cycle_timer.h"
#include "diict_fir.h"
#include "diict_uart.h"

#define BOARD_MAILBOX_ADDR SOC_MAILBOX_ADDR
#define BOARD_PASS_MAGIC   UINT32_C(0x534d4f4b)
#define BOARD_FAIL_MAGIC   UINT32_C(0x534d4600)
#if BOARD_USE_BRAM
#include "BoardMemory.h"
#define MAX_SAMPLES BOARD_MAX_SAMPLES
#define BOARD_MEMORY_NAME "BRAM"
#define BOARD_STORAGE_NAME "BRAM"
#define BOARD_NAME "BOARD_BRAM"
#define BOARD_FIRMWARE_VERSION "3.5.0"
#else
#define BOARD_MEMORY_BASE UINT32_C(0x60000000)
#define BOARD_INPUT_ADDR (BOARD_MEMORY_BASE + UINT32_C(0x1000))
#define BOARD_OUTPUT_ADDR (BOARD_MEMORY_BASE + UINT32_C(0x40000))
#define MAX_SAMPLES 65536u
#define BOARD_MEMORY_NAME "DDR"
#define BOARD_STORAGE_NAME "DDR3"
#define BOARD_NAME "BOARD_DDR_SMOKE"
#define BOARD_FIRMWARE_VERSION "2.0.0"
#endif
#define SAMPLE_BYTES(n)  ((n) * 2u)
#define DMA_TIMEOUT      UINT32_C(10000000)
#define LINE_CAPACITY    64u
#define DEFAULT_AMPLITUDE 12000u
#define DEFAULT_HALF_PERIOD 8u
#define DEFAULT_COUNT    64u
#define FNV1A_OFFSET     UINT32_C(2166136261)
#define FNV1A_PRIME      UINT32_C(16777619)
#ifndef SOC_CLOCK_MHZ
#define SOC_CLOCK_MHZ 50u
#endif
#ifndef SOC_CLOCK_HZ
#define SOC_CLOCK_HZ (SOC_CLOCK_MHZ * UINT32_C(1000000))
#endif
#ifndef CPU_CLOCK_MHZ
#define CPU_CLOCK_MHZ SOC_CLOCK_MHZ
#endif

#ifndef BOARD_BAUD_DIV
#define BOARD_BAUD_DIV 26u
#endif
typedef struct {
    uint32_t amplitude;
    uint32_t half_period;
    uint32_t count;
} wave_config_t;

typedef struct {
    uint32_t accepted;
    uint32_t produced;
} fir_perf_t;

typedef struct {
    uint32_t bytes;
    uint32_t readbeats;
    uint32_t writebeats;
} dma_perf_t;

static int16_t coefficients[FIR_COEFF_COUNT];
static int16_t sample_history[82];
static uint32_t AverageTaps = 9u;

static fir_perf_t fir_perf_read(void)
{
    fir_perf_t snapshot;

    snapshot.accepted = *diict_fir_reg(FIR_ACCEPTED_COUNT);
    snapshot.produced = *diict_fir_reg(FIR_PRODUCED_COUNT);
    return snapshot;
}

static dma_perf_t dma_perf_read(void)
{
    dma_perf_t snapshot;

    snapshot.bytes = *diict_dma_reg(DMA_TOTAL_BYTES);
    snapshot.readbeats = *diict_dma_reg(DMA_TOTAL_RBEATS);
    snapshot.writebeats = *diict_dma_reg(DMA_TOTAL_WBEATS);
    return snapshot;
}

static void uart_text(const char *text)
{
    while (*text != '\0') {
        diict_uart_putc((uint8_t)*text);
        ++text;
    }
}

static void uart_u32(uint32_t value)
{
    static const uint32_t place_values[10] = {
        UINT32_C(1000000000), UINT32_C(100000000), UINT32_C(10000000),
        UINT32_C(1000000), UINT32_C(100000), UINT32_C(10000),
        UINT32_C(1000), UINT32_C(100), UINT32_C(10), UINT32_C(1)
    };
    uint32_t place;
    int started = 0;

    for (place = 0u; place < 10u; ++place) {
        uint8_t digit = 0u;
        while (value >= place_values[place]) {
            value -= place_values[place];
            ++digit;
        }
        if ((digit != 0u) || (started != 0) || (place == 9u)) {
            diict_uart_putc((uint8_t)('0' + digit));
            started = 1;
        }
    }
}

/* Cortex-M0 has no hardware divide.  Keep performance reporting freestanding
 * and deterministic instead of pulling a runtime division helper into ROM. */
static uint32_t u32_div(uint32_t numerator, uint32_t denominator)
{
    uint32_t quotient = 0u;
    uint32_t remainder = 0u;
    uint32_t bit;

    if (denominator == 0u) {
        return 0u;
    }
    for (bit = 32u; bit != 0u; --bit) {
        remainder = (remainder << 1) |
                    ((numerator >> (bit - 1u)) & UINT32_C(1));
        if (remainder >= denominator) {
            remainder -= denominator;
            quotient |= UINT32_C(1) << (bit - 1u);
        }
    }
    return quotient;
}

static void UartClockMHz(uint32_t Hertz)
{
    uint32_t Whole = u32_div(Hertz, 1000000u);
    uint32_t Remainder = Hertz - Whole * 1000000u;
    uart_u32(Whole);
    if (Remainder) {
        uart_text(".");
        uart_u32(u32_div(Remainder, 100000u));
    }
}

static uint32_t ratio_scaled(uint32_t numerator, uint32_t scale,
                             uint32_t denominator)
{
    if (denominator == 0u || numerator > UINT32_C(0xffffffff) / scale) {
        return 0u;
    }
    return u32_div(numerator * scale, denominator);
}

static void uart_i16(int16_t value)
{
    int32_t wide = value;

    if (wide < 0) {
        diict_uart_putc('-');
        wide = -wide;
    }
    uart_u32((uint32_t)wide);
}

static void uart_hex32(uint32_t value)
{
    static const char digits[] = "0123456789abcdef";
    uint32_t shift;

    for (shift = 28u;; shift -= 4u) {
        diict_uart_putc((uint8_t)digits[(value >> shift) & UINT32_C(0xf)]);
        if (shift == 0u) {
            break;
        }
    }
}

static void fail_stop(uint32_t stage)
{
    volatile uint32_t *const mailbox =
        (volatile uint32_t *)(uintptr_t)BOARD_MAILBOX_ADDR;

    uart_text(BOARD_MEMORY_NAME " FIR FAIL ");
    uart_u32(stage);
    uart_text("\r\n");
    diict_uart_flush();
    *mailbox = BOARD_FAIL_MAGIC | (stage & UINT32_C(0xff));
    for (;;) {
        __asm volatile ("wfi");
    }
}

static void dma_fail(uint32_t status, uint32_t error_code)
{
    uart_text(((status & (DMA_DONE | DMA_ERROR)) == 0u) ?
              "DDR FIR DMA TIMEOUT status=" : "DDR FIR DMA ERROR status=");
    uart_u32(status);
    uart_text(" code=");
    uart_u32(error_code);
    uart_text("\r\n");
    fail_stop(4u);
}

static int parse_u32(const char **cursor, uint32_t *value)
{
    const char *p = *cursor;
    uint32_t parsed = 0u;
    uint32_t digits = 0u;

    while (*p == ' ' || *p == '\t') {
        ++p;
    }
    while (*p >= '0' && *p <= '9') {
        uint32_t digit = (uint32_t)(*p - '0');
        if (parsed > UINT32_C(429496729) ||
            (parsed == UINT32_C(429496729) && digit > 5u)) {
            return 0;
        }
        parsed = parsed * 10u + digit;
        ++p;
        ++digits;
    }
    if (digits == 0u || (*p != '\0' && *p != ' ' && *p != '\t')) {
        return 0;
    }
    *cursor = p;
    *value = parsed;
    return 1;
}

static int at_end(const char *cursor)
{
    while (*cursor == ' ' || *cursor == '\t') {
        ++cursor;
    }
    return *cursor == '\0';
}

static int parse_square(const char *cursor, wave_config_t *config)
{
    uint32_t amplitude, half_period, count;

    if (!parse_u32(&cursor, &amplitude) ||
        !parse_u32(&cursor, &half_period) ||
        !parse_u32(&cursor, &count) || !at_end(cursor)) {
        return 0;
    }
    if (amplitude == 0u || amplitude > 32767u ||
        half_period == 0u || half_period > 128u ||
        count < 2u || count > MAX_SAMPLES || (count & 1u) != 0u) {
        return 0;
    }
    config->amplitude = amplitude;
    config->half_period = half_period;
    config->count = count;
    return 1;
}

static int16_t next_square_sample(wave_config_t config, uint32_t *phase,
                                  uint32_t *phase_count)
{
    int16_t sample = (int16_t)(*phase == 0u ?
                     (int32_t)config.amplitude : -(int32_t)config.amplitude);

    ++*phase_count;
    if (*phase_count == config.half_period) {
        *phase_count = 0u;
        *phase ^= 1u;
    }
    return sample;
}

static uint32_t hash_sample(uint32_t hash, int16_t sample)
{
    uint32_t bits = (uint16_t)sample;

    hash = (hash ^ (bits & UINT32_C(0xff))) * FNV1A_PRIME;
    hash = (hash ^ (bits >> 8)) * FNV1A_PRIME;
    return hash;
}

static void set_average9(void)
{
    uint32_t index;

    for (index = 0u; index < FIR_COEFF_COUNT; ++index) {
        coefficients[index] = 0;
    }
    uint32_t base = AverageTaps == 1u ? 32767u : u32_div(32768u,AverageTaps);
    uint32_t remainder = AverageTaps == 1u ? 0u : 32768u-base*AverageTaps;
    for (index = 0u; index < (AverageTaps+1u)/2u; ++index) coefficients[index] = (int16_t)base;
    coefficients[(AverageTaps-1u)/2u] += (int16_t)((AverageTaps & 1u) ? remainder : remainder/2u);
    if (AverageTaps == 9u) {
        for (index = 0u; index < 4u; ++index) coefficients[index] = 3641;
        coefficients[4] = 3640;
    }
}

static int16_t expected_sample(int16_t input, uint32_t *history_pos)
{
    int32_t accumulator = 0;
    int32_t magnitude;
    int32_t quantized;
    uint32_t tap;
    uint32_t history_index;

    sample_history[*history_pos] = input;
    history_index = *history_pos;
    for (tap = 0u; tap < AverageTaps; ++tap) {
        int16_t delayed = sample_history[history_index];

        uint32_t coefficient_index = tap < (AverageTaps+1u)/2u ? tap : AverageTaps-1u-tap;
        accumulator += (int32_t)delayed * coefficients[coefficient_index];
        ++history_index;
        if (history_index == AverageTaps)
            history_index = 0u;
    }
    *history_pos = (*history_pos == 0u) ? AverageTaps-1u : *history_pos - 1u;
    magnitude = (accumulator < 0) ? -accumulator : accumulator;
    quantized = (magnitude + INT32_C(16384)) >> 15;
    return (int16_t)(accumulator < 0 ? -quantized : quantized);
}

static void run_wave(wave_config_t config, int quiet)
{
    volatile uint32_t *const src =
        (volatile uint32_t *)(uintptr_t)BOARD_INPUT_ADDR;
    volatile uint32_t *const dst =
        (volatile uint32_t *)(uintptr_t)BOARD_OUTPUT_ADDR;
    diict_timer_t cpu_timer;
    uint32_t previous_epoch, dma_status;
    uint32_t index, word_index;
    uint32_t elapsed_cycles;
    int dma_complete;
    fir_perf_t fir_perf_before, fir_perf_after;
    dma_perf_t dma_perf_before, dma_perf_after;
    uint32_t fir_accepted, fir_produced;
    uint32_t dma_bytes, dma_readbeats, dma_writebeats;
    uint32_t pipe_perf[21];
    uint32_t pipe_read_bytes, pipe_write_bytes;
    uint32_t input_hash = FNV1A_OFFSET;
    uint32_t output_hash = FNV1A_OFFSET;
    uint32_t phase = 0u;
    uint32_t phase_count = 0u;
    uint32_t history_pos = 0u;

    set_average9();
    uart_text("FILTER_INFO taps="); uart_u32(AverageTaps);
    uart_text(" order="); uart_u32(AverageTaps-1u);
    uart_text(" group_delay_samples_x2="); uart_u32(AverageTaps-1u); uart_text("\r\n");
    if (!fir_taps_set((uint8_t)AverageTaps) || !fir_shift_set(15u) || !fir_coeff_load(coefficients, FIR_COEFF_COUNT)) {
        fail_stop(1u);
    }
    previous_epoch = *diict_fir_reg(FIR_COEFF_EPOCH);
    if (!diict_fir_commit(previous_epoch) || !fir_state_reset()) {
        fail_stop(1u);
    }

    for (word_index = 0u; word_index < (config.count + 1u) / 2u; ++word_index) {
        int16_t low_sample = next_square_sample(config, &phase, &phase_count);
        int16_t high_sample = next_square_sample(config, &phase, &phase_count);
        uint32_t low = (uint16_t)low_sample;
        uint32_t high = (uint16_t)high_sample;

        input_hash = hash_sample(input_hash, low_sample);
        input_hash = hash_sample(input_hash, high_sample);
        src[word_index] = low | (high << 16);
        dst[word_index] = 0u;
    }

    if (!diict_dma_enable() || !dma_status_clear(0u) ||
        !dma_direct_config(0u, BOARD_INPUT_ADDR, BOARD_OUTPUT_ADDR,
                           SAMPLE_BYTES(config.count), DMA_FIRPIPE_CFG)) {
        fail_stop(2u);
    }

    /* v4 detailed counters accumulate across jobs. Clear while idle so
     * every command prints one run, including repeated interactive starts. */
    *diict_dma_reg(DMA_GLOBAL_CONTROL) = DMA_GLOBAL_CLRCTRS;

    /* Keep hardware counter reads outside the CPU timing window.  The DMA
     * counters are cumulative, so subtract a per-run launch snapshot. */
    fir_perf_before = fir_perf_read();
    dma_perf_before = dma_perf_read();

    /* Measure CPU-visible launch-to-completion time. COUNTFLAG detects wrap. */
    diict_timer_start(&cpu_timer);
    if (!diict_dma_start(0u)) {
        (void)diict_timer_stop(&cpu_timer);
        fail_stop(2u);
    }
    dma_complete = diict_dma_wait(0u, DMA_TIMEOUT, &dma_status);
    elapsed_cycles = diict_timer_stop(&cpu_timer);
    if (!dma_complete) {
        dma_fail(dma_status, dma_error_code(0u));
    }
    fir_perf_after = fir_perf_read();
    dma_perf_after = dma_perf_read();
    fir_accepted = fir_perf_after.accepted - fir_perf_before.accepted;
    fir_produced = fir_perf_after.produced - fir_perf_before.produced;
    dma_bytes = dma_perf_after.bytes - dma_perf_before.bytes;
    dma_readbeats = dma_perf_after.readbeats - dma_perf_before.readbeats;
    dma_writebeats = dma_perf_after.writebeats - dma_perf_before.writebeats;
    for (index = 0u; index < 21u; ++index)
        pipe_perf[index] = *diict_dma_reg(DMAP_CYCLES + index * 4u);
    /* Completion confirms the full configured logical payload transferred.
     * Use exact bytes rather than assuming every accepted AXI beat is 4 B;
     * the final chunk can use a narrower SIZE. */
    pipe_read_bytes = SAMPLE_BYTES(config.count);
    pipe_write_bytes = SAMPLE_BYTES(config.count);
    if (diict_timer_wrapped(&cpu_timer)) {
        uart_text("PERF_BOARD_INVALID samples=");
        uart_u32(config.count);
        uart_text(" reason=systick_wrap\r\n");
        diict_uart_flush();
        fail_stop(6u);
    }
    for (index = 0u; index < 82u; ++index)
        sample_history[index] = 0;
    phase = 0u;
    phase_count = 0u;
    for (index = 0u; index < config.count; ++index) {
        uint32_t packed = dst[index >> 1];
        int16_t actual = (int16_t)(uint16_t)(index & 1u ? packed >> 16 : packed);
        int16_t input = next_square_sample(config, &phase, &phase_count);

        if (actual != expected_sample(input, &history_pos)) {
            fail_stop(5u);
        }
        output_hash = hash_sample(output_hash, actual);
    }

    uart_text("PERF_BOARD_CPU samples=");
    uart_u32(config.count);
    uart_text(" cycles=");
    uart_u32(elapsed_cycles);
    uart_text("\r\n");
    uart_text("PERF_FIR_HW accepted=");
    uart_u32(fir_accepted);
    uart_text(" produced=");
    uart_u32(fir_produced);
    uart_text("\r\n");
    uart_text("PERF_DMA_HW bytes=");
    uart_u32(dma_bytes);
    uart_text(" readbeats=");
    uart_u32(dma_readbeats);
    uart_text(" writebeats=");
    uart_u32(dma_writebeats);
    uart_text("\r\n");
    uart_text("PERF_DMA_PIPE cycles=");
    uart_u32(pipe_perf[0]);
    uart_text(" axi_r_first_wait=");
    uart_u32(pipe_perf[1]);
    uart_text(" axi_r_interbeat_bubble=");
    uart_u32(pipe_perf[2]);
    uart_text(" axi_r_valid_beats=");
    uart_u32(pipe_perf[3]);
    uart_text(" axi_ar_wait=");
    uart_u32(pipe_perf[4]);
    uart_text(" axi_aw_wait=");
    uart_u32(pipe_perf[5]);
    uart_text(" axi_w_valid_beats=");
    uart_u32(pipe_perf[6]);
    uart_text(" axi_w_backpressure=");
    uart_u32(pipe_perf[7]);
    uart_text(" axi_b_wait=");
    uart_u32(pipe_perf[8]);
    uart_text(" fir_in_handshakes=");
    uart_u32(pipe_perf[9]);
    uart_text(" fir_in_starve=");
    uart_u32(pipe_perf[10]);
    uart_text(" fir_out_handshakes=");
    uart_u32(pipe_perf[11]);
    uart_text(" fir_out_wait=");
    uart_u32(pipe_perf[12]);
    uart_text(" fir_out_backpressure=");
    uart_u32(pipe_perf[13]);
    uart_text(" axi_r_backpressure=");
    uart_u32(pipe_perf[14]);
    uart_text(" reserved_sched_gap=");
    uart_u32(pipe_perf[15]);
    uart_text(" axi_w_source_gap=");
    uart_u32(pipe_perf[16]);
    uart_text(" axi_r_data_active=");
    uart_u32(pipe_perf[17]);
    uart_text(" axi_w_data_active=");
    uart_u32(pipe_perf[18]);
    uart_text(" axi_rw_union_active=");
    uart_u32(pipe_perf[19]);
    uart_text(" axi_rw_overlap_active=");
    uart_u32(pipe_perf[20]);
    uart_text("\r\n");
    uart_text("PERF_DMA_E2E_RAW read_bytes=");
    uart_u32(pipe_read_bytes);
    uart_text(" write_bytes=");
    uart_u32(pipe_write_bytes);
    uart_text(" samples=");
    uart_u32(pipe_perf[9]);
    uart_text(" window_cycles=");
    uart_u32(pipe_perf[0]);
    uart_text(" clock_hz=");
    uart_u32(SOC_CLOCK_HZ);
    uart_text(" (bytes/s = bytes * clock_hz / window_cycles; raw numerator/denominator)\r\n");
    uart_text("PERF_DMA_E2E samples_per_cycle_milli=");
    uart_u32(ratio_scaled(pipe_perf[11], 1000u, pipe_perf[0]));
    uart_text(" read_MBps_x100=");
    uart_u32(ratio_scaled(pipe_read_bytes, (SOC_CLOCK_HZ / 10000u),
                          pipe_perf[0]));
    uart_text(" write_MBps_x100=");
    uart_u32(ratio_scaled(pipe_write_bytes, (SOC_CLOCK_HZ / 10000u),
                          pipe_perf[0]));
    uart_text(" aggregate_MBps_x100=");
    uart_u32(ratio_scaled(pipe_read_bytes + pipe_write_bytes,
                          (SOC_CLOCK_HZ / 10000u),
                          pipe_perf[0]));
    uart_text("\r\n");
    uart_text("PERF_DMA_ACTIVE read_MBps_x100=");
    uart_u32(ratio_scaled(pipe_read_bytes, (SOC_CLOCK_HZ / 10000u),
                          pipe_perf[17]));
    uart_text(" write_MBps_x100=");
    uart_u32(ratio_scaled(pipe_write_bytes, (SOC_CLOCK_HZ / 10000u),
                          pipe_perf[18]));
    uart_text(" aggregate_MBps_x100=");
    uart_u32(ratio_scaled(pipe_read_bytes + pipe_write_bytes,
                          (SOC_CLOCK_HZ / 10000u), pipe_perf[19]));
    uart_text("\r\n");
    uart_text("PERF_DMA_ENGINE read_accept_permille=");
    uart_u32(ratio_scaled(pipe_perf[3], 1000u,
                          pipe_perf[3] + pipe_perf[14]));
    uart_text(" write_offer_permille=");
    uart_u32(ratio_scaled(pipe_perf[6] + pipe_perf[7], 1000u,
                          pipe_perf[18]));
    uart_text("\r\n");
    uart_text("PERF_PIPE_UTIL r_payload_permille=");
    uart_u32(ratio_scaled(pipe_perf[3], 1000u, pipe_perf[17]));
    uart_text(" w_payload_permille=");
    uart_u32(ratio_scaled(pipe_perf[6], 1000u, pipe_perf[18]));
    uart_text(" fir_in_permille=");
    uart_u32(ratio_scaled(pipe_perf[9], 1000u,
                          pipe_perf[9] + pipe_perf[10]));
    uart_text(" fir_out_permille=");
    uart_u32(ratio_scaled(pipe_perf[11], 1000u,
                          pipe_perf[11] + pipe_perf[12]));
    uart_text("\r\n");
    if (quiet != 0) {
        uart_text("SUMMARY,");
        uart_u32(config.count);
        uart_text(",avg"); uart_u32(AverageTaps); uart_text(",");
        uart_hex32(input_hash);
        diict_uart_putc(',');
        uart_hex32(output_hash);
        uart_text("\r\n");
    } else {
        uart_text("BEGIN,");
        uart_u32(config.count);
        uart_text(",avg"); uart_u32(AverageTaps); uart_text("\r\n");
        phase = 0u;
        phase_count = 0u;
        for (index = 0u; index < config.count; ++index) {
            uint32_t packed = dst[index >> 1];
            int16_t input = next_square_sample(config, &phase, &phase_count);
            int16_t output = (int16_t)(uint16_t)(index & 1u ? packed >> 16 : packed);
            uart_u32(index);
            diict_uart_putc(',');
            uart_i16(input);
            diict_uart_putc(',');
            uart_i16(output);
            uart_text("\r\n");
        }
        uart_text("END\r\n");
    }
    uart_text(BOARD_MEMORY_NAME " FIR PASS\r\n");
    diict_uart_flush();
    *(volatile uint32_t *)(uintptr_t)BOARD_MAILBOX_ADDR = BOARD_PASS_MAGIC;
}

#if BOARD_USE_BRAM
/* Standalone memory copy exercises the wide DMA, without FIR or UART in its timed path. */
static void run_copy(uint32_t bytes)
{
    volatile uint32_t *const source=(volatile uint32_t *)(uintptr_t)BOARD_INPUT_ADDR;
    volatile uint32_t *const destination=(volatile uint32_t *)(uintptr_t)BOARD_OUTPUT_ADDR;
    uint32_t counters[21], status, elapsed;
    uint32_t bits=*diict_dma_reg(DMA_DATA_BITS);
    diict_timer_t timer;
    if ((bits!=64u && bits!=128u) || bytes==0u || bytes>BOARD_DATA_BYTES/2u ||
        (bytes & (u32_div(bits,8u)-1u))!=0u) {
        uart_text("ERR copy range/alignment\r\n");
        return;
    }
    for (uint32_t index=0u; index<bytes/4u; ++index) {
        source[index]=UINT32_C(0x7e31a500) ^ (index*UINT32_C(0x010307));
        destination[index]=0u;
    }
    if (!diict_dma_enable() || !dma_status_clear(0u) ||
        !dma_direct_config(0u,BOARD_INPUT_ADDR,BOARD_OUTPUT_ADDR,bytes,
                           DMA_CFG_SRCINC|DMA_CFG_DSTINC|DMA_CFG_IRQERR)) {
        fail_stop(2u);
    }
    *diict_dma_reg(DMA_GLOBAL_CONTROL)=DMA_GLOBAL_CLRCTRS;
    diict_timer_start(&timer);
    if (!diict_dma_start(0u) || !diict_dma_wait(0u,DMA_TIMEOUT,&status)) {
        dma_fail(diict_dma_status(0u),dma_error_code(0u));
    }
    elapsed=diict_timer_stop(&timer);
    for (uint32_t index=0u; index<bytes/4u; ++index)
        if (destination[index] != (UINT32_C(0x7e31a500) ^ (index*UINT32_C(0x010307)))) fail_stop(3u);
    for (uint32_t index=0u; index<21u; ++index)
        counters[index]=*diict_dma_reg(DMAP_CYCLES+index*4u);
    uart_text("PERF_COPY_HW bits="); uart_u32(bits);
    uart_text(" bytes="); uart_u32(bytes);
    uart_text(" cycles="); uart_u32(counters[0]);
    uart_text(" readbeats="); uart_u32(counters[3]);
    uart_text(" writebeats="); uart_u32(counters[6]);
    uart_text(" cpu_cycles="); uart_u32(elapsed);
    uart_text(" clock_hz="); uart_u32(SOC_CLOCK_HZ); uart_text("\r\n");
    uart_text("PERF_COPY_PIPE r_first="); uart_u32(counters[1]);
    uart_text(" r_bubble="); uart_u32(counters[2]);
    uart_text(" r_bp="); uart_u32(counters[14]);
    uart_text(" ar_wait="); uart_u32(counters[4]);
    uart_text(" aw_wait="); uart_u32(counters[5]);
    uart_text(" w_bp="); uart_u32(counters[7]);
    uart_text(" w_gap="); uart_u32(counters[16]);
    uart_text(" b_wait="); uart_u32(counters[8]);
    uart_text(" r_active="); uart_u32(counters[17]);
    uart_text(" w_active="); uart_u32(counters[18]);
    uart_text(" rw_union="); uart_u32(counters[19]);
    uart_text(" rw_overlap="); uart_u32(counters[20]); uart_text("\r\n");
    uart_text("PERF_COPY_RATE read_MBps_x100="); uart_u32(ratio_scaled(bytes,SOC_CLOCK_HZ/10000u,counters[0]));
    uart_text(" write_MBps_x100="); uart_u32(ratio_scaled(bytes,SOC_CLOCK_HZ/10000u,counters[0]));
    uart_text(" aggregate_MBps_x100="); uart_u32(ratio_scaled(bytes*2u,SOC_CLOCK_HZ/10000u,counters[0]));
    uart_text("\r\nBRAM COPY PASS\r\n");
    diict_uart_flush();
    *(volatile uint32_t *)(uintptr_t)BOARD_MAILBOX_ADDR=BOARD_PASS_MAGIC;
}
#endif

static void print_help(void)
{
    uart_text("Commands: help | square <amplitude> <half_period> <count> | ");
    uart_text("filter avg9 | start | start quiet");
#if BOARD_USE_BRAM
    uart_text(" | copy <bytes>");
#endif
    uart_text("\r\n");
    uart_text("Defaults: square 12000 8 64; filter avg9\r\n");
}

static void handle_line(char *line, wave_config_t *config)
{
    if (line[0] == '\0') {
        return;
    }
    if (line[0] == 'h' && line[1] == 'e' && line[2] == 'l' &&
        line[3] == 'p' && line[4] == '\0') {
        print_help();
    } else if (line[0] == 's' && line[1] == 'q' && line[2] == 'u' &&
               line[3] == 'a' && line[4] == 'r' && line[5] == 'e' &&
               line[6] == ' ') {
        if (parse_square(line + 7, config)) {
            uart_text("OK square\r\n");
        } else {
            uart_text("ERR square range/format\r\n");
        }
#if BOARD_USE_BRAM
    } else if (line[0]=='c' && line[1]=='o' && line[2]=='p' && line[3]=='y' && line[4]==' ') {
        const char *cursor=line+5;
        uint32_t bytes;
        if (parse_u32(&cursor,&bytes) && at_end(cursor)) run_copy(bytes);
        else uart_text("ERR copy range/format\r\n");
#endif
    } else if (line[0] == 'f' && line[1] == 'i' && line[2] == 'l' &&
               line[3] == 't' && line[4] == 'e' && line[5] == 'r' &&
               line[6] == ' ' && line[7] == 'a' && line[8] == 'v' &&
               line[9] == 'g' && line[10] == '9' && line[11] == '\0') {
        AverageTaps = 9u; uart_text("OK filter avg9\r\n");
    } else if (line[0] == 'f' && line[1] == 'i' && line[2] == 'l' && line[3] == 't' &&
               line[4] == 'e' && line[5] == 'r' && line[6] == ' ' && line[7] == 'a' &&
               line[8] == 'v' && line[9] == 'g' && line[10] == ' ') {
        const char *cursor = line+11;
        uint32_t taps;
        if (parse_u32(&cursor,&taps) && at_end(cursor) && taps >= 1u && taps <= 82u) {
            AverageTaps = taps; uart_text("OK filter avg "); uart_u32(taps); uart_text("\r\n");
        } else uart_text("ERR filter taps 1..82\r\n");
    } else if (line[0] == 's' && line[1] == 't' && line[2] == 'a' &&
               line[3] == 'r' && line[4] == 't' && line[5] == '\0') {
        run_wave(*config, 0);
    } else if (line[0] == 's' && line[1] == 't' && line[2] == 'a' &&
               line[3] == 'r' && line[4] == 't' && line[5] == ' ' &&
               line[6] == 'q' && line[7] == 'u' && line[8] == 'i' &&
               line[9] == 'e' && line[10] == 't' && line[11] == '\0') {
        run_wave(*config, 1);
    } else {
        uart_text("ERR command; send help\r\n");
    }
}

int main(void)
{
    wave_config_t config = {
        DEFAULT_AMPLITUDE, DEFAULT_HALF_PERIOD, DEFAULT_COUNT
    };
    char line[LINE_CAPACITY];
    uint32_t used = 0u;
    int previous_cr = 0;
    uint8_t byte;
    uint32_t clear_index;

    /* UART 分频由所选数据域固件决定，CPU SysTick 使用 CPU 自己的时钟。 */
    diict_uart_init(BOARD_BAUD_DIV);
    for (clear_index = 0u; clear_index < LINE_CAPACITY; ++clear_index) {
        line[clear_index] = '\0';
    }
    uart_text(BOARD_NAME " firmware=" BOARD_FIRMWARE_VERSION " soc_mhz=");
    UartClockMHz(SOC_CLOCK_HZ);
    uart_text(" cpu_mhz=");
    uart_u32(CPU_CLOCK_MHZ);
    uart_text(" fir_mhz=");
    UartClockMHz(SOC_CLOCK_HZ);
    uart_text(" memory=" BOARD_STORAGE_NAME " cpu_axi_bits=32 dma_axi_bits=");
    uart_u32(*diict_dma_reg(DMA_DATA_BITS));
    uart_text(" fir_core_lanes=");
    uart_u32(*diict_fir_reg(FIR_CORE_LANES));
    uart_text(" fir_core_latency=");
    uart_u32(*diict_fir_reg(FIR_CORE_LATENCY));
    uart_text(" fir_stream_lanes=1 fir_max_taps=82 fir_max_order=81 fir_coeff_count=41 dma_pipe_perf=v");
    uart_u32(DMAP_VERSION);
#if BOARD_USE_BRAM
    uart_text(" data_hz=");
    uart_u32(SOC_CLOCK_HZ);
    uart_text(" data_bytes=");
    uart_u32(BOARD_DATA_BYTES);
    uart_text(" max_samples=");
    uart_u32(MAX_SAMPLES);
#endif
    uart_text("\r\n");
    uart_text(BOARD_MEMORY_NAME " FIR READY\r\n");
    print_help();
    for (;;) {
        if (!diict_uart_getc(&byte)) {
            continue;
        }
        if (byte == '\r' || byte == '\n') {
            if (byte == '\n' && previous_cr) {
                previous_cr = 0;
                continue;
            }
            previous_cr = (byte == '\r');
            line[used] = '\0';
            handle_line(line, &config);
            used = 0u;
            for (clear_index = 0u; clear_index < LINE_CAPACITY; ++clear_index) {
                line[clear_index] = '\0';
            }
        } else {
            previous_cr = 0;
            if (used + 1u < LINE_CAPACITY) {
                line[used++] = (char)byte;
            } else {
                used = 0u;
                uart_text("ERR line too long\r\n");
            }
        }
    }
}
