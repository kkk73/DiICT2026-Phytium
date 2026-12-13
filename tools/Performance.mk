# All live performance targets compile the migrated src/ and software/ trees.
PERFORMANCE_TOOL := $(ROOT_DIR)/tools/Performance.py
PERFORMANCE_DIR := $(ROOT_DIR)/workspace/performance
FPGA_SCRIPT_DIR := $(ROOT_DIR)/tools/fpga/performance
PERF_COUNTERS ?= 1
CSV_COMMANDS ?= $(if $(COMMANDS),$(COMMANDS),$(ROOT_DIR)/tools/verify/csv/commands.txt)
CSV_DUT ?= $(if $(DUT),$(DUT),$(ROOT_DIR)/tools/verify/csv/dut.csv)
CSV_MAX_ABS ?= 0
CSV_MAX_MAE ?= 0
CSV_MAX_RMSE ?= 0
CSV_MIN_SNR_DB ?=
CSV_REF_COLUMN ?=
CSV_DUT_COLUMN ?=
TXN_FILE ?= $(ROOT_DIR)/tools/verify/transactions/square_avg9_smoke.txn

.PHONY: performance-check performance-lint performance-firmware performance-modules \
	performance-integration performance-system performance-host performance-ci \
	performance-fpga-check performance-clock-ip performance-ddr-ip \
	performance-bram performance-ddr performance-dma-area

performance-check:
	@$(PYTHON) "$(PERFORMANCE_TOOL)" check

performance-lint: performance-check
	@$(PYTHON) "$(PERFORMANCE_TOOL)" lint
	@$(PYTHON) "$(PERFORMANCE_TOOL)" counters-off

performance-firmware:
	@$(PYTHON) "$(PERFORMANCE_TOOL)" firmware --cross-compile "$(CROSS_COMPILE)"

performance-modules:
	@$(PYTHON) "$(PERFORMANCE_TOOL)" test --level unit

performance-integration:
	@$(PYTHON) "$(PERFORMANCE_TOOL)" test --level integration

performance-system: performance-firmware
	@$(PYTHON) "$(PERFORMANCE_TOOL)" test --level system --txn-file "$(TXN_FILE)"

performance-host:
	@$(PYTHON) "$(PERFORMANCE_TOOL)" host

performance-fpga-check:
	@$(PYTHON) "$(PERFORMANCE_TOOL)" fpga-check --vivado "$(VIVADO)"

performance-ci: performance-lint performance-firmware performance-modules \
	performance-host performance-integration performance-system performance-fpga-check
	@$(PYTHON) "$(ROOT_DIR)/tools/performance/ReportPerformance.py"

.PHONY: perf-report
perf-report: performance-ci

# Vivado always starts under a disposable output directory, so startup logs
# and .Xil never appear beside repository sources.
performance-clock-ip:
	@mkdir -p "$(PERFORMANCE_DIR)/launch/clock"
	cd "$(PERFORMANCE_DIR)/launch/clock" && "$(VIVADO)" -mode batch -nojournal \
		-source "$(FPGA_SCRIPT_DIR)/GenerateClock.tcl"

performance-ddr-ip:
	@mkdir -p "$(PERFORMANCE_DIR)/launch/ddr-ip"
	cd "$(PERFORMANCE_DIR)/launch/ddr-ip" && "$(VIVADO)" -mode batch -nojournal \
		-source "$(FPGA_SCRIPT_DIR)/GenerateDdr.tcl"

performance-bram: performance-firmware performance-clock-ip
	@mkdir -p "$(PERFORMANCE_DIR)/launch/bram"
	cd "$(PERFORMANCE_DIR)/launch/bram" && "$(VIVADO)" -mode batch -nojournal \
		-source "$(FPGA_SCRIPT_DIR)/BuildBram.tcl" -tclargs "$(PERF_COUNTERS)"

.PHONY: performance-ddr-firmware
performance-ddr-firmware:
	+$(MAKE) --no-print-directory -C "$(ROOT_DIR)/software/performance" \
		CROSS_COMPILE="$(CROSS_COMPILE)" firmware-board-ddr firmware-board-ddr-100

performance-ddr: performance-ddr-firmware performance-clock-ip performance-ddr-ip
	@mkdir -p "$(PERFORMANCE_DIR)/launch/ddr"
	cd "$(PERFORMANCE_DIR)/launch/ddr" && "$(VIVADO)" -mode batch -nojournal \
		-source "$(FPGA_SCRIPT_DIR)/BuildDdr.tcl" -tclargs "$(PERF_COUNTERS)"

.PHONY: performance-block-area performance-system-area
BLOCK ?= Dma
BLOCK_SOURCE ?= $(ROOT_DIR)
BLOCK_RUN ?= current
performance-block-area:
	@mkdir -p "$(PERFORMANCE_DIR)/launch/block-area"
	cd "$(PERFORMANCE_DIR)/launch/block-area" && "$(VIVADO)" -mode batch -nojournal \
		-source "$(FPGA_SCRIPT_DIR)/SynthBlock.tcl" \
		-tclargs "$(BLOCK)" "$(BLOCK_SOURCE)" "$(BLOCK_RUN)"

performance-system-area: performance-firmware performance-clock-ip
	@mkdir -p "$(PERFORMANCE_DIR)/launch/system-area"
	cd "$(PERFORMANCE_DIR)/launch/system-area" && "$(VIVADO)" -mode batch -nojournal \
		-source "$(FPGA_SCRIPT_DIR)/BuildBram.tcl" \
		-tclargs 1 "$(PERFORMANCE_DIR)/fpga/bram_synth_perf" synth
	cd "$(PERFORMANCE_DIR)/launch/system-area" && "$(VIVADO)" -mode batch -nojournal \
		-source "$(FPGA_SCRIPT_DIR)/BuildBram.tcl" \
		-tclargs 0 "$(PERFORMANCE_DIR)/fpga/bram_synth_min" synth
	@$(PYTHON) "$(ROOT_DIR)/tools/performance/ReportSystemResources.py"

performance-dma-area:
	@mkdir -p "$(PERFORMANCE_DIR)/launch/dma-area"
	cd "$(PERFORMANCE_DIR)/launch/dma-area" && "$(VIVADO)" -mode batch -nojournal \
		-source "$(FPGA_SCRIPT_DIR)/SynthDma.tcl" -tclargs current

.PHONY: compare-csv compare-csv-generic txn-emit txn-check txn-board
compare-csv:
	@mkdir -p "$(PERFORMANCE_DIR)/verification"
	@PYTHONDONTWRITEBYTECODE=1 $(PYTHON) "$(ROOT_DIR)/tools/performance/compare_csv.py" \
		--commands "$(CSV_COMMANDS)" --dut "$(CSV_DUT)" \
		--max-abs "$(CSV_MAX_ABS)" --mae "$(CSV_MAX_MAE)" --rmse "$(CSV_MAX_RMSE)" \
		$(if $(strip $(CSV_MIN_SNR_DB)),--min-snr-db "$(CSV_MIN_SNR_DB)",) \
		$(if $(strip $(CSV_DUT_COLUMN)),--dut-column "$(CSV_DUT_COLUMN)",) \
		--golden-input "$(PERFORMANCE_DIR)/verification/csv_golden_input.csv" \
		--golden-output "$(PERFORMANCE_DIR)/verification/csv_golden_output.csv" \
		--report "$(PERFORMANCE_DIR)/verification/csv_compare.json"

compare-csv-generic:
	@test -n "$(REF)" || { echo 'Set REF=/path/to/reference.csv' >&2; exit 2; }
	@test -n "$(DUT)" || { echo 'Set DUT=/path/to/dut.csv' >&2; exit 2; }
	@mkdir -p "$(PERFORMANCE_DIR)/verification"
	@PYTHONDONTWRITEBYTECODE=1 $(PYTHON) "$(ROOT_DIR)/tools/performance/compare_csv.py" \
		--ref "$(REF)" --dut "$(DUT)" \
		--max-abs "$(CSV_MAX_ABS)" --mae "$(CSV_MAX_MAE)" --rmse "$(CSV_MAX_RMSE)" \
		$(if $(strip $(CSV_MIN_SNR_DB)),--min-snr-db "$(CSV_MIN_SNR_DB)",) \
		$(if $(strip $(CSV_REF_COLUMN)),--ref-column "$(CSV_REF_COLUMN)",) \
		$(if $(strip $(CSV_DUT_COLUMN)),--dut-column "$(CSV_DUT_COLUMN)",) \
		--report "$(PERFORMANCE_DIR)/verification/csv_compare_generic.json"

txn-emit:
	@PYTHONDONTWRITEBYTECODE=1 $(PYTHON) "$(ROOT_DIR)/tools/performance/txn_runner.py" --case "$(TXN_FILE)" --emit

txn-check:
	@test -n "$(CAPTURE)" || { echo 'Set CAPTURE=/path/to/board_uart.log' >&2; exit 2; }
	@PYTHONDONTWRITEBYTECODE=1 $(PYTHON) "$(ROOT_DIR)/tools/performance/txn_runner.py" --case "$(TXN_FILE)" --capture "$(CAPTURE)"

txn-board:
	@test -n "$(PORT)" || { echo 'Set PORT=/dev/ttyUSB0 after connecting the board' >&2; exit 2; }
	@PYTHONDONTWRITEBYTECODE=1 $(PYTHON) "$(ROOT_DIR)/tools/performance/txn_runner.py" --case "$(TXN_FILE)" --port "$(PORT)"

.PHONY: performance-timing
performance-timing: performance-firmware performance-clock-ip
	@mkdir -p "$(PERFORMANCE_DIR)/launch/timing"
	cd "$(PERFORMANCE_DIR)/launch/timing" && "$(VIVADO)" -mode batch -nojournal \
		-source "$(FPGA_SCRIPT_DIR)/BuildBram.tcl" \
		-tclargs "$(PERF_COUNTERS)" "$(PERFORMANCE_DIR)/fpga/clock_bram" route
	@$(PYTHON) "$(ROOT_DIR)/tools/performance/ReportClocks.py" --run clock_bram

.PHONY: performance-clock-report
CLOCK_RUN ?= clock_bram
performance-clock-report:
	@$(PYTHON) "$(ROOT_DIR)/tools/performance/ReportClocks.py" --run "$(CLOCK_RUN)"

.PHONY: performance-wide-area
performance-wide-area: performance-firmware performance-clock-ip
	@mkdir -p "$(PERFORMANCE_DIR)/launch/wide-area"
	cd "$(PERFORMANCE_DIR)/launch/wide-area" && DIICT_DMA_BITS=64 "$(VIVADO)" -mode batch -nojournal \
		-source "$(FPGA_SCRIPT_DIR)/BuildBram.tcl" -tclargs 1 "$(PERFORMANCE_DIR)/fpga/wide64_synth" synth
	cd "$(PERFORMANCE_DIR)/launch/wide-area" && DIICT_DMA_BITS=128 "$(VIVADO)" -mode batch -nojournal \
		-source "$(FPGA_SCRIPT_DIR)/BuildBram.tcl" -tclargs 1 "$(PERFORMANCE_DIR)/fpga/wide128_synth" synth
	@$(PYTHON) "$(ROOT_DIR)/tools/performance/ReportWideArea.py"

.PHONY: performance-parallel-test performance-parallel-timing performance-parallel-report
PARALLEL_LANES ?= 3
PARALLEL_DSP_FIRST ?= 1
performance-parallel-test:
	@$(PYTHON) "$(PERFORMANCE_TOOL)" test --case Ffa
	@$(PYTHON) "$(PERFORMANCE_TOOL)" test --case Ffa3
	@$(PYTHON) "$(PERFORMANCE_TOOL)" test --case Ffa4
	@$(PYTHON) "$(PERFORMANCE_TOOL)" test --case Ffa3Balanced
	@$(PYTHON) "$(PERFORMANCE_TOOL)" test --case Ffa4Balanced

performance-parallel-timing:
	@mkdir -p "$(PERFORMANCE_DIR)/launch/parallel-$(PARALLEL_LANES)-$(PARALLEL_DSP_FIRST)"
	cd "$(PERFORMANCE_DIR)/launch/parallel-$(PARALLEL_LANES)-$(PARALLEL_DSP_FIRST)" && "$(VIVADO)" -mode batch -nojournal \
		-source "$(FPGA_SCRIPT_DIR)/BuildParallel.tcl" -tclargs "$(PARALLEL_LANES)" route "$(PARALLEL_DSP_FIRST)"

performance-parallel-report:
	@$(PYTHON) "$(ROOT_DIR)/tools/performance/ReportParallel.py"
