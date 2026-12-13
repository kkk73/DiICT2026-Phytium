APPLICATION_TOOL := $(ROOT_DIR)/tools/Application.py
.PHONY: application-check application-lint application-firmware application-test \
	application-integration application-system application-ci application-report
application-check:
	@PYTHONDONTWRITEBYTECODE=1 $(PYTHON) "$(APPLICATION_TOOL)" check
application-lint: application-check
	@PYTHONDONTWRITEBYTECODE=1 $(PYTHON) "$(APPLICATION_TOOL)" lint
application-firmware:
	@PYTHONDONTWRITEBYTECODE=1 $(PYTHON) "$(APPLICATION_TOOL)" firmware --cross-compile "$(CROSS_COMPILE)"
application-test:
	@PYTHONDONTWRITEBYTECODE=1 $(PYTHON) "$(APPLICATION_TOOL)" test --level unit
application-integration:
	@PYTHONDONTWRITEBYTECODE=1 $(PYTHON) "$(APPLICATION_TOOL)" test --level integration
application-system: application-firmware
	@PYTHONDONTWRITEBYTECODE=1 $(PYTHON) "$(APPLICATION_TOOL)" test --level system
application-ci: application-lint application-test application-integration application-system application-host
	@PYTHONDONTWRITEBYTECODE=1 $(PYTHON) "$(APPLICATION_TOOL)" report
application-report:
	@PYTHONDONTWRITEBYTECODE=1 $(PYTHON) "$(APPLICATION_TOOL)" report

.PHONY: application-host
application-host:
	@PYTHONDONTWRITEBYTECODE=1 $(PYTHON) "$(APPLICATION_TOOL)" host

.PHONY: application-fir application-fir-area application-scheduler-area application-math-area application-hierarchy-area
application-fir: application-check
	@PYTHONDONTWRITEBYTECODE=1 $(PYTHON) "$(APPLICATION_TOOL)" fir
application-fir-area:
	@mkdir -p "$(ROOT_DIR)/workspace/application/launch/fir-synth"
	cd "$(ROOT_DIR)/workspace/application/launch/fir-synth" && "$(VIVADO)" -mode batch -nojournal \
		-source "$(ROOT_DIR)/tools/fpga/application/SynthFir.tcl"
application-scheduler-area:
	@mkdir -p "$(ROOT_DIR)/workspace/application/launch/scheduler-synth"
	cd "$(ROOT_DIR)/workspace/application/launch/scheduler-synth" && DIICT_FIR_TOP=FirScheduler "$(VIVADO)" -mode batch -nojournal \
		-source "$(ROOT_DIR)/tools/fpga/application/SynthFir.tcl"
application-math-area:
	@mkdir -p "$(ROOT_DIR)/workspace/application/launch/math-synth"
	cd "$(ROOT_DIR)/workspace/application/launch/math-synth" && DIICT_FIR_TOP=FirMath "$(VIVADO)" -mode batch -nojournal \
		-source "$(ROOT_DIR)/tools/fpga/application/SynthFir.tcl"
application-hierarchy-area:
	@mkdir -p "$(ROOT_DIR)/workspace/application/launch/hierarchy-synth"
	cd "$(ROOT_DIR)/workspace/application/launch/hierarchy-synth" && DIICT_FIR_TOP=FirScheduler DIICT_FIR_KEEP_HIERARCHY=1 "$(VIVADO)" -mode batch -nojournal \
		-source "$(ROOT_DIR)/tools/fpga/application/SynthFir.tcl"

.PHONY: application-dma-area
application-dma-area:
	@mkdir -p "$(ROOT_DIR)/workspace/application/launch/dma-synth"
	cd "$(ROOT_DIR)/workspace/application/launch/dma-synth" && "$(VIVADO)" -mode batch -nojournal \
		-source "$(ROOT_DIR)/tools/fpga/application/SynthDma.tcl"

.PHONY: application-history-probe
application-history-probe:
	@mkdir -p "$(ROOT_DIR)/workspace/application/history_probe" "$(ROOT_DIR)/workspace/application/launch/history-synth"
	cd "$(ROOT_DIR)" && CCACHE_DISABLE=1 verilator --binary --timing --language 1800-2012 -Wall -Wno-TIMESCALEMOD \
		--top-module TbFirHistoryProbe --Mdir "$(ROOT_DIR)/workspace/application/history_probe" \
		"$(ROOT_DIR)/tools/verify/probes/application/FirHistoryProbe.sv" \
		"$(ROOT_DIR)/tools/verify/probes/application/TbFirHistoryProbe.sv" \
		> "$(ROOT_DIR)/workspace/application/history_probe/Compile.log" 2>&1
	"$(ROOT_DIR)/workspace/application/history_probe/VTbFirHistoryProbe" \
		> "$(ROOT_DIR)/workspace/application/history_probe/Test.log" 2>&1
	@cat "$(ROOT_DIR)/workspace/application/history_probe/Test.log"
	cd "$(ROOT_DIR)/workspace/application/launch/history-synth" && "$(VIVADO)" -mode batch -nojournal \
		-source "$(ROOT_DIR)/tools/fpga/application/SynthHistory.tcl"

.PHONY: application-stream application-clocks application-fpga
application-stream: application-check application-firmware
	@PYTHONDONTWRITEBYTECODE=1 $(PYTHON) "$(APPLICATION_TOOL)" test --case AdcReader
	@PYTHONDONTWRITEBYTECODE=1 $(PYTHON) "$(APPLICATION_TOOL)" test --case FrameFifo
	@PYTHONDONTWRITEBYTECODE=1 $(PYTHON) "$(APPLICATION_TOOL)" test --case AxiRegisterBus
	@PYTHONDONTWRITEBYTECODE=1 $(PYTHON) "$(APPLICATION_TOOL)" test --case UdpTransmitter
	@PYTHONDONTWRITEBYTECODE=1 $(PYTHON) "$(APPLICATION_TOOL)" test --case RgmiiTransmitter
	@PYTHONDONTWRITEBYTECODE=1 $(PYTHON) "$(APPLICATION_TOOL)" test --case ApplicationStream
	@PYTHONDONTWRITEBYTECODE=1 $(PYTHON) "$(APPLICATION_TOOL)" test --case CpuApplication
	@PYTHONDONTWRITEBYTECODE=1 $(PYTHON) "$(APPLICATION_TOOL)" test --case CpuAcquisition

application-clocks:
	@mkdir -p "$(ROOT_DIR)/workspace/application/launch/clocks"
	cd "$(ROOT_DIR)/workspace/application/launch/clocks" && "$(VIVADO)" -mode batch -nojournal \
		-source "$(ROOT_DIR)/tools/fpga/application/GenerateClocks.tcl"

application-fpga: application-firmware application-clocks
	@mkdir -p "$(ROOT_DIR)/workspace/application/launch/acquisition"
	cd "$(ROOT_DIR)/workspace/application/launch/acquisition" && "$(VIVADO)" -mode batch -nojournal \
		-source "$(ROOT_DIR)/tools/fpga/application/BuildApplication.tcl"

.PHONY: application-timing
application-timing: application-fpga
	@mkdir -p "$(ROOT_DIR)/workspace/application/launch/timing"
	cd "$(ROOT_DIR)/workspace/application/launch/timing" && "$(VIVADO)" -mode batch -nojournal \
		-source "$(ROOT_DIR)/tools/fpga/application/RouteInternal.tcl"

.PHONY: application-bit
application-bit: application-fpga
	@mkdir -p "$(ROOT_DIR)/workspace/application/launch/timing"
	cd "$(ROOT_DIR)/workspace/application/launch/timing" && "$(VIVADO)" -mode batch -nojournal \
		-source "$(ROOT_DIR)/tools/fpga/application/RouteInternal.tcl" -tclargs bit
