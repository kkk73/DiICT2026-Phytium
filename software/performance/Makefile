# Project-owned Cortex-M0 firmware build.  All generated files are placed in
# OUT_DIR so the ARM DesignStart reference work tree remains untouched.

SOFTWARE_DIR := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
PROJECT_ROOT := $(abspath $(SOFTWARE_DIR)/../..)
OUT_DIR ?= $(PROJECT_ROOT)/workspace/performance/firmware
CROSS_COMPILE ?= arm-none-eabi-

CC      := $(CROSS_COMPILE)gcc
OBJCOPY := $(CROSS_COMPILE)objcopy
OBJDUMP := $(CROSS_COMPILE)objdump
SIZE    := $(CROSS_COMPILE)size

TARGET := firmware-smoke
ELF    := $(OUT_DIR)/$(TARGET).elf
BIN    := $(OUT_DIR)/$(TARGET).bin
HEX    := $(OUT_DIR)/$(TARGET).hex
WORD_MEM := $(OUT_DIR)/$(TARGET)-word.mem
MAP    := $(OUT_DIR)/$(TARGET).map
LST    := $(OUT_DIR)/$(TARGET).lst
SIZ    := $(OUT_DIR)/$(TARGET).size

UART_TARGET := firmware-uart
UART_ELF    := $(OUT_DIR)/$(UART_TARGET).elf
UART_BIN    := $(OUT_DIR)/$(UART_TARGET).bin
UART_HEX    := $(OUT_DIR)/$(UART_TARGET).hex
UART_MAP    := $(OUT_DIR)/$(UART_TARGET).map
UART_LST    := $(OUT_DIR)/$(UART_TARGET).lst
UART_SIZ    := $(OUT_DIR)/$(UART_TARGET).size

FIR_TARGET := firmware-fir
FIR_ELF    := $(OUT_DIR)/$(FIR_TARGET).elf
FIR_BIN    := $(OUT_DIR)/$(FIR_TARGET).bin
FIR_HEX    := $(OUT_DIR)/$(FIR_TARGET).hex
FIR_MAP    := $(OUT_DIR)/$(FIR_TARGET).map
FIR_LST    := $(OUT_DIR)/$(FIR_TARGET).lst
FIR_SIZ    := $(OUT_DIR)/$(FIR_TARGET).size

DMA_TARGET := firmware-dma
DMA_ELF    := $(OUT_DIR)/$(DMA_TARGET).elf
DMA_BIN    := $(OUT_DIR)/$(DMA_TARGET).bin
DMA_HEX    := $(OUT_DIR)/$(DMA_TARGET).hex
DMA_MAP    := $(OUT_DIR)/$(DMA_TARGET).map
DMA_LST    := $(OUT_DIR)/$(DMA_TARGET).lst
DMA_SIZ    := $(OUT_DIR)/$(DMA_TARGET).size

IRQ_TARGET := firmware-irq
IRQ_ELF    := $(OUT_DIR)/$(IRQ_TARGET).elf
IRQ_BIN    := $(OUT_DIR)/$(IRQ_TARGET).bin
IRQ_HEX    := $(OUT_DIR)/$(IRQ_TARGET).hex
IRQ_MAP    := $(OUT_DIR)/$(IRQ_TARGET).map
IRQ_LST    := $(OUT_DIR)/$(IRQ_TARGET).lst
IRQ_SIZ    := $(OUT_DIR)/$(IRQ_TARGET).size

BOARD_DDR_TARGET := firmware-board-ddr
BOARD_DDR_ELF    := $(OUT_DIR)/$(BOARD_DDR_TARGET).elf
BOARD_DDR_BIN    := $(OUT_DIR)/$(BOARD_DDR_TARGET).bin
BOARD_DDR_HEX    := $(OUT_DIR)/$(BOARD_DDR_TARGET).hex
BOARD_DDR_WORD_MEM := $(OUT_DIR)/$(BOARD_DDR_TARGET)-word.mem
BOARD_DDR_MAP    := $(OUT_DIR)/$(BOARD_DDR_TARGET).map
BOARD_DDR_LST    := $(OUT_DIR)/$(BOARD_DDR_TARGET).lst
BOARD_DDR_SIZ    := $(OUT_DIR)/$(BOARD_DDR_TARGET).size

# FPGA-only variants keep 115200 baud when the SoC runs at about 72 MHz.  The
# original 50 MHz images remain unchanged for cycle-based front simulation.
SMOKE_72_TARGET := firmware-smoke-72
SMOKE_72_ELF := $(OUT_DIR)/$(SMOKE_72_TARGET).elf
SMOKE_72_BIN := $(OUT_DIR)/$(SMOKE_72_TARGET).bin
SMOKE_72_WORD_MEM := $(OUT_DIR)/$(SMOKE_72_TARGET)-word.mem
BOARD_DDR_72_TARGET := firmware-board-ddr-72
BOARD_DDR_72_ELF := $(OUT_DIR)/$(BOARD_DDR_72_TARGET).elf
BOARD_DDR_72_BIN := $(OUT_DIR)/$(BOARD_DDR_72_TARGET).bin
BOARD_DDR_72_WORD_MEM := $(OUT_DIR)/$(BOARD_DDR_72_TARGET)-word.mem

STARTUP_OBJ := $(OUT_DIR)/startup_cm0.o
MAIN_OBJ    := $(OUT_DIR)/main.o
UART_MAIN_OBJ := $(OUT_DIR)/uart_smoke_main.o
UART_DRIVER_OBJ := $(OUT_DIR)/diict_uart.o
FIR_MAIN_OBJ := $(OUT_DIR)/fir_smoke_main.o
FIR_DRIVER_OBJ := $(OUT_DIR)/diict_fir.o
DMA_MAIN_OBJ := $(OUT_DIR)/dma_smoke_main.o
DMA_DRIVER_OBJ := $(OUT_DIR)/diict_dma.o
IRQ_MAIN_OBJ := $(OUT_DIR)/irq_smoke_main.o
BOARD_DDR_MAIN_OBJ := $(OUT_DIR)/board_ddr_smoke_main.o
SMOKE_72_MAIN_OBJ := $(OUT_DIR)/smoke_72_main.o
BOARD_DDR_72_MAIN_OBJ := $(OUT_DIR)/board_ddr_72_main.o
OBJECTS := $(STARTUP_OBJ) $(MAIN_OBJ) $(UART_DRIVER_OBJ)

ARCH_FLAGS := -mcpu=cortex-m0 -mthumb -mfloat-abi=soft
CFLAGS := $(ARCH_FLAGS) -std=c11 -Os -g3 -ffreestanding -fno-builtin \
	-ffunction-sections -fdata-sections -Wa,--noexecstack \
	-Wall -Wextra -Werror -I$(SOFTWARE_DIR)/include -I$(SOFTWARE_DIR)/drivers
ASFLAGS := $(ARCH_FLAGS) -g3 -ffunction-sections -fdata-sections \
	-Wa,--noexecstack
LDFLAGS := $(ARCH_FLAGS) -nostdlib -nostartfiles \
	-T$(SOFTWARE_DIR)/linker/soc_memory.ld \
	-Wl,--gc-sections,--build-id=none

.PHONY: all firmware-smoke firmware-uart firmware-fir firmware-dma firmware-irq \
	firmware-board-ddr firmware-smoke-72 firmware-board-ddr-72 clean

all: firmware-smoke firmware-uart firmware-fir firmware-dma firmware-irq firmware-smoke-72

firmware-smoke: $(ELF) $(BIN) $(HEX) $(WORD_MEM) $(LST) $(SIZ)
	@CROSS_COMPILE="$(CROSS_COMPILE)" \
		$(PROJECT_ROOT)/tools/performance/check_cm0_image.sh "$(ELF)" "$(BIN)"

firmware-uart: $(UART_ELF) $(UART_BIN) $(UART_HEX) $(UART_LST) $(UART_SIZ)
	@CROSS_COMPILE="$(CROSS_COMPILE)" \
		$(PROJECT_ROOT)/tools/performance/check_cm0_image.sh "$(UART_ELF)" "$(UART_BIN)"

firmware-fir: $(FIR_ELF) $(FIR_BIN) $(FIR_HEX) $(FIR_LST) $(FIR_SIZ)
	@CROSS_COMPILE="$(CROSS_COMPILE)" \
		$(PROJECT_ROOT)/tools/performance/check_cm0_image.sh "$(FIR_ELF)" "$(FIR_BIN)"

firmware-dma: $(DMA_ELF) $(DMA_BIN) $(DMA_HEX) $(DMA_LST) $(DMA_SIZ)
	@CROSS_COMPILE="$(CROSS_COMPILE)" \
		$(PROJECT_ROOT)/tools/performance/check_cm0_image.sh "$(DMA_ELF)" "$(DMA_BIN)"

firmware-irq: $(IRQ_ELF) $(IRQ_BIN) $(IRQ_HEX) $(IRQ_LST) $(IRQ_SIZ)
	@CROSS_COMPILE="$(CROSS_COMPILE)" \
		$(PROJECT_ROOT)/tools/performance/check_cm0_image.sh "$(IRQ_ELF)" "$(IRQ_BIN)"

firmware-board-ddr: $(BOARD_DDR_ELF) $(BOARD_DDR_BIN) $(BOARD_DDR_HEX) \
		$(BOARD_DDR_WORD_MEM) $(BOARD_DDR_LST) $(BOARD_DDR_SIZ)
	@CROSS_COMPILE="$(CROSS_COMPILE)" \
		$(PROJECT_ROOT)/tools/performance/check_cm0_image.sh "$(BOARD_DDR_ELF)" "$(BOARD_DDR_BIN)"

firmware-smoke-72: $(SMOKE_72_ELF) $(SMOKE_72_BIN) $(SMOKE_72_WORD_MEM)
	@CROSS_COMPILE="$(CROSS_COMPILE)" \
		$(PROJECT_ROOT)/tools/performance/check_cm0_image.sh "$(SMOKE_72_ELF)" "$(SMOKE_72_BIN)"

firmware-board-ddr-72: $(BOARD_DDR_72_ELF) $(BOARD_DDR_72_BIN) $(BOARD_DDR_72_WORD_MEM)
	@CROSS_COMPILE="$(CROSS_COMPILE)" \
		$(PROJECT_ROOT)/tools/performance/check_cm0_image.sh "$(BOARD_DDR_72_ELF)" "$(BOARD_DDR_72_BIN)"

$(OUT_DIR):
	@mkdir -p "$@"

$(STARTUP_OBJ): $(SOFTWARE_DIR)/startup/startup_cm0.S | $(OUT_DIR)
	$(CC) $(ASFLAGS) -c "$<" -o "$@"

$(MAIN_OBJ): $(SOFTWARE_DIR)/smoke/main.c \
		$(SOFTWARE_DIR)/drivers/diict_uart.h \
		$(SOFTWARE_DIR)/include/diict_mmio.h | $(OUT_DIR)
	$(CC) $(CFLAGS) -MMD -MP -c "$<" -o "$@"

$(SMOKE_72_MAIN_OBJ): $(SOFTWARE_DIR)/smoke/main.c \
		$(SOFTWARE_DIR)/drivers/diict_uart.h \
		$(SOFTWARE_DIR)/include/diict_mmio.h | $(OUT_DIR)
	$(CC) $(CFLAGS) -DBOARD_BAUD_DIV=38u -MMD -MP -c "$<" -o "$@"

$(UART_MAIN_OBJ): $(SOFTWARE_DIR)/uart-smoke/main.c \
		$(SOFTWARE_DIR)/drivers/diict_uart.c \
		$(SOFTWARE_DIR)/drivers/diict_uart.h \
		$(SOFTWARE_DIR)/include/diict_mmio.h | $(OUT_DIR)
	$(CC) $(CFLAGS) -MMD -MP -c "$<" -o "$@"

$(UART_DRIVER_OBJ): $(SOFTWARE_DIR)/drivers/diict_uart.c \
		$(SOFTWARE_DIR)/drivers/diict_uart.h \
		$(SOFTWARE_DIR)/include/diict_mmio.h | $(OUT_DIR)
	$(CC) $(CFLAGS) -MMD -MP -c "$<" -o "$@"

$(FIR_MAIN_OBJ): $(SOFTWARE_DIR)/fir-smoke/main.c \
		$(SOFTWARE_DIR)/drivers/diict_fir.h \
		$(SOFTWARE_DIR)/include/diict_mmio.h | $(OUT_DIR)
	$(CC) $(CFLAGS) -MMD -MP -c "$<" -o "$@"

$(FIR_DRIVER_OBJ): $(SOFTWARE_DIR)/drivers/diict_fir.c \
		$(SOFTWARE_DIR)/drivers/diict_fir.h \
		$(SOFTWARE_DIR)/include/diict_mmio.h | $(OUT_DIR)
	$(CC) $(CFLAGS) -MMD -MP -c "$<" -o "$@"

$(DMA_MAIN_OBJ): $(SOFTWARE_DIR)/dma-smoke/main.c \
		$(SOFTWARE_DIR)/drivers/diict_dma.h \
		$(SOFTWARE_DIR)/include/diict_mmio.h | $(OUT_DIR)
	$(CC) $(CFLAGS) -MMD -MP -c "$<" -o "$@"

$(DMA_DRIVER_OBJ): $(SOFTWARE_DIR)/drivers/diict_dma.c \
		$(SOFTWARE_DIR)/drivers/diict_dma.h \
		$(SOFTWARE_DIR)/include/diict_mmio.h | $(OUT_DIR)
	$(CC) $(CFLAGS) -MMD -MP -c "$<" -o "$@"

$(IRQ_MAIN_OBJ): $(SOFTWARE_DIR)/irq-smoke/main.c \
		$(SOFTWARE_DIR)/drivers/diict_dma.h \
		$(SOFTWARE_DIR)/include/diict_cm0.h \
		$(SOFTWARE_DIR)/include/diict_mmio.h | $(OUT_DIR)
	$(CC) $(CFLAGS) -MMD -MP -c "$<" -o "$@"

$(BOARD_DDR_MAIN_OBJ): $(SOFTWARE_DIR)/board/BoardDemo.c \
		$(SOFTWARE_DIR)/drivers/diict_dma.h \
		$(SOFTWARE_DIR)/drivers/diict_fir.h \
		$(SOFTWARE_DIR)/drivers/diict_uart.h \
		$(SOFTWARE_DIR)/include/diict_mmio.h | $(OUT_DIR)
	$(CC) $(CFLAGS) -DSOC_CLOCK_MHZ=50u \
		-MMD -MP -c "$<" -o "$@"

$(BOARD_DDR_72_MAIN_OBJ): $(SOFTWARE_DIR)/board/BoardDemo.c \
		$(SOFTWARE_DIR)/drivers/diict_dma.h \
		$(SOFTWARE_DIR)/drivers/diict_fir.h \
		$(SOFTWARE_DIR)/drivers/diict_uart.h \
		$(SOFTWARE_DIR)/include/diict_mmio.h | $(OUT_DIR)
	$(CC) $(CFLAGS) -DSOC_CLOCK_MHZ=72u \
		-DBOARD_BAUD_DIV=38u -MMD -MP -c "$<" -o "$@"

$(FIR_ELF): $(STARTUP_OBJ) $(FIR_MAIN_OBJ) $(FIR_DRIVER_OBJ) \
		$(SOFTWARE_DIR)/linker/soc_memory.ld
	$(CC) $(LDFLAGS) -Wl,-Map=$(FIR_MAP) $(STARTUP_OBJ) \
		$(FIR_MAIN_OBJ) $(FIR_DRIVER_OBJ) -lgcc -o "$@"

$(FIR_BIN): $(FIR_ELF)
	$(OBJCOPY) -S -O binary "$<" "$@"

$(FIR_HEX): $(FIR_ELF)
	$(OBJCOPY) -S -O verilog "$<" "$@"

$(FIR_LST): $(FIR_ELF)
	$(OBJDUMP) -d -S "$<" > "$@"

$(FIR_SIZ): $(FIR_ELF)
	$(SIZE) "$<" > "$@"

$(DMA_ELF): $(STARTUP_OBJ) $(DMA_MAIN_OBJ) $(DMA_DRIVER_OBJ) \
		$(SOFTWARE_DIR)/linker/soc_memory.ld
	$(CC) $(LDFLAGS) -Wl,-Map=$(DMA_MAP) $(STARTUP_OBJ) \
		$(DMA_MAIN_OBJ) $(DMA_DRIVER_OBJ) -lgcc -o "$@"

$(DMA_BIN): $(DMA_ELF)
	$(OBJCOPY) -S -O binary "$<" "$@"

$(DMA_HEX): $(DMA_ELF)
	$(OBJCOPY) -S -O verilog "$<" "$@"

$(DMA_LST): $(DMA_ELF)
	$(OBJDUMP) -d -S "$<" > "$@"

$(DMA_SIZ): $(DMA_ELF)
	$(SIZE) "$<" > "$@"

$(IRQ_ELF): $(STARTUP_OBJ) $(IRQ_MAIN_OBJ) $(DMA_DRIVER_OBJ) \
		$(SOFTWARE_DIR)/linker/soc_memory.ld
	$(CC) $(LDFLAGS) -Wl,-Map=$(IRQ_MAP) $(STARTUP_OBJ) \
		$(IRQ_MAIN_OBJ) $(DMA_DRIVER_OBJ) -lgcc -o "$@"

$(IRQ_BIN): $(IRQ_ELF)
	$(OBJCOPY) -S -O binary "$<" "$@"

$(IRQ_HEX): $(IRQ_ELF)
	$(OBJCOPY) -S -O verilog "$<" "$@"

$(IRQ_LST): $(IRQ_ELF)
	$(OBJDUMP) -d -S "$<" > "$@"

$(IRQ_SIZ): $(IRQ_ELF)
	$(SIZE) "$<" > "$@"


$(BOARD_DDR_ELF): $(STARTUP_OBJ) $(BOARD_DDR_MAIN_OBJ) $(UART_DRIVER_OBJ) \
		$(DMA_DRIVER_OBJ) $(FIR_DRIVER_OBJ) \
		$(SOFTWARE_DIR)/linker/soc_memory.ld
	$(CC) $(LDFLAGS) -Wl,-Map=$(BOARD_DDR_MAP) $(STARTUP_OBJ) \
		$(BOARD_DDR_MAIN_OBJ) $(UART_DRIVER_OBJ) $(DMA_DRIVER_OBJ) \
		$(FIR_DRIVER_OBJ) -lgcc -o "$@"

$(BOARD_DDR_BIN): $(BOARD_DDR_ELF)
	$(OBJCOPY) -S -O binary "$<" "$@"

$(BOARD_DDR_HEX): $(BOARD_DDR_ELF)
	$(OBJCOPY) -S -O verilog "$<" "$@"

$(BOARD_DDR_WORD_MEM): $(BOARD_DDR_BIN)
	$(OBJCOPY) -I binary -O verilog --verilog-data-width=4 --reverse-bytes=4 "$<" "$@"

$(BOARD_DDR_LST): $(BOARD_DDR_ELF)
	$(OBJDUMP) -d -S "$<" > "$@"

$(BOARD_DDR_SIZ): $(BOARD_DDR_ELF)
	$(SIZE) "$<" > "$@"

$(BOARD_DDR_72_ELF): $(STARTUP_OBJ) $(BOARD_DDR_72_MAIN_OBJ) \
		$(UART_DRIVER_OBJ) $(DMA_DRIVER_OBJ) $(FIR_DRIVER_OBJ) \
		$(SOFTWARE_DIR)/linker/soc_memory.ld
	$(CC) $(LDFLAGS) -Wl,-Map=$(OUT_DIR)/$(BOARD_DDR_72_TARGET).map \
		$(STARTUP_OBJ) $(BOARD_DDR_72_MAIN_OBJ) $(UART_DRIVER_OBJ) \
		$(DMA_DRIVER_OBJ) $(FIR_DRIVER_OBJ) -lgcc -o "$@"

$(BOARD_DDR_72_BIN): $(BOARD_DDR_72_ELF)
	$(OBJCOPY) -S -O binary "$<" "$@"

$(BOARD_DDR_72_WORD_MEM): $(BOARD_DDR_72_BIN)
	$(OBJCOPY) -I binary -O verilog --verilog-data-width=4 --reverse-bytes=4 "$<" "$@"

$(UART_ELF): $(STARTUP_OBJ) $(UART_MAIN_OBJ) $(UART_DRIVER_OBJ) \
		$(SOFTWARE_DIR)/linker/soc_memory.ld
	$(CC) $(LDFLAGS) -Wl,-Map=$(UART_MAP) $(STARTUP_OBJ) \
		$(UART_MAIN_OBJ) $(UART_DRIVER_OBJ) -lgcc -o "$@"

$(UART_BIN): $(UART_ELF)
	$(OBJCOPY) -S -O binary "$<" "$@"

$(UART_HEX): $(UART_ELF)
	$(OBJCOPY) -S -O verilog "$<" "$@"

$(UART_LST): $(UART_ELF)
	$(OBJDUMP) -d -S "$<" > "$@"

$(UART_SIZ): $(UART_ELF)
	$(SIZE) "$<" > "$@"

$(ELF): $(OBJECTS) $(SOFTWARE_DIR)/linker/soc_memory.ld
	$(CC) $(LDFLAGS) -Wl,-Map=$(MAP) $(OBJECTS) -lgcc -o "$@"

$(BIN): $(ELF)
	$(OBJCOPY) -S -O binary "$<" "$@"

$(HEX): $(ELF)
	$(OBJCOPY) -S -O verilog "$<" "$@"


$(WORD_MEM): $(BIN)
	$(OBJCOPY) -I binary -O verilog --verilog-data-width=4 --reverse-bytes=4 "$<" "$@"

$(LST): $(ELF)
	$(OBJDUMP) -d -S "$<" > "$@"

$(SIZ): $(ELF)
	$(SIZE) "$<" > "$@"

$(SMOKE_72_ELF): $(STARTUP_OBJ) $(SMOKE_72_MAIN_OBJ) $(UART_DRIVER_OBJ) \
		$(SOFTWARE_DIR)/linker/soc_memory.ld
	$(CC) $(LDFLAGS) -Wl,-Map=$(OUT_DIR)/$(SMOKE_72_TARGET).map \
		$(STARTUP_OBJ) $(SMOKE_72_MAIN_OBJ) $(UART_DRIVER_OBJ) -lgcc -o "$@"

$(SMOKE_72_BIN): $(SMOKE_72_ELF)
	$(OBJCOPY) -S -O binary "$<" "$@"

$(SMOKE_72_WORD_MEM): $(SMOKE_72_BIN)
	$(OBJCOPY) -I binary -O verilog --verilog-data-width=4 --reverse-bytes=4 "$<" "$@"

clean:
	@$(RM) -r "$(OUT_DIR)"

-include $(MAIN_OBJ:.o=.d)
-include $(SMOKE_72_MAIN_OBJ:.o=.d)
-include $(UART_MAIN_OBJ:.o=.d)
-include $(UART_DRIVER_OBJ:.o=.d)
-include $(FIR_MAIN_OBJ:.o=.d)
-include $(FIR_DRIVER_OBJ:.o=.d)
-include $(DMA_MAIN_OBJ:.o=.d)
-include $(DMA_DRIVER_OBJ:.o=.d)
-include $(IRQ_MAIN_OBJ:.o=.d)
-include $(BOARD_DDR_MAIN_OBJ:.o=.d)
-include $(BOARD_DDR_72_MAIN_OBJ:.o=.d)

# CPU 72 MHz、数据域/UART 100 MHz 的独立固件，避免复用旧分频和带宽换算。
SMOKE_100_TARGET := firmware-smoke-100
SMOKE_100_ELF := $(OUT_DIR)/$(SMOKE_100_TARGET).elf
SMOKE_100_BIN := $(OUT_DIR)/$(SMOKE_100_TARGET).bin
SMOKE_100_WORD_MEM := $(OUT_DIR)/$(SMOKE_100_TARGET)-word.mem
BOARD_DDR_100_TARGET := firmware-board-ddr-100
BOARD_DDR_100_ELF := $(OUT_DIR)/$(BOARD_DDR_100_TARGET).elf
BOARD_DDR_100_BIN := $(OUT_DIR)/$(BOARD_DDR_100_TARGET).bin
BOARD_DDR_100_WORD_MEM := $(OUT_DIR)/$(BOARD_DDR_100_TARGET)-word.mem

SMOKE_100_MAIN_OBJ := $(OUT_DIR)/smoke_100_main.o
BOARD_DDR_100_MAIN_OBJ := $(OUT_DIR)/board_ddr_100_main.o

firmware-smoke-100: $(SMOKE_100_ELF) $(SMOKE_100_BIN) $(SMOKE_100_WORD_MEM)
	@CROSS_COMPILE="$(CROSS_COMPILE)" \
		$(PROJECT_ROOT)/tools/performance/check_cm0_image.sh "$(SMOKE_100_ELF)" "$(SMOKE_100_BIN)"

firmware-board-ddr-100: $(BOARD_DDR_100_ELF) $(BOARD_DDR_100_BIN) $(BOARD_DDR_100_WORD_MEM)
	@CROSS_COMPILE="$(CROSS_COMPILE)" \
		$(PROJECT_ROOT)/tools/performance/check_cm0_image.sh "$(BOARD_DDR_100_ELF)" "$(BOARD_DDR_100_BIN)"

$(SMOKE_100_MAIN_OBJ): $(SOFTWARE_DIR)/smoke/main.c \
		$(SOFTWARE_DIR)/drivers/diict_uart.h \
		$(SOFTWARE_DIR)/include/diict_mmio.h | $(OUT_DIR)
	$(CC) $(CFLAGS) -DBOARD_BAUD_DIV=53u -MMD -MP -c "$<" -o "$@"

$(BOARD_DDR_100_MAIN_OBJ): $(SOFTWARE_DIR)/board/BoardDemo.c \
		$(SOFTWARE_DIR)/drivers/diict_dma.h \
		$(SOFTWARE_DIR)/drivers/diict_fir.h \
		$(SOFTWARE_DIR)/drivers/diict_uart.h \
		$(SOFTWARE_DIR)/include/diict_mmio.h | $(OUT_DIR)
	$(CC) $(CFLAGS) -DSOC_CLOCK_MHZ=100u -DCPU_CLOCK_MHZ=72u \
		-DBOARD_BAUD_DIV=53u -MMD -MP -c "$<" -o "$@"

$(BOARD_DDR_100_ELF): $(STARTUP_OBJ) $(BOARD_DDR_100_MAIN_OBJ) \
		$(UART_DRIVER_OBJ) $(DMA_DRIVER_OBJ) $(FIR_DRIVER_OBJ) \
		$(SOFTWARE_DIR)/linker/soc_memory.ld
	$(CC) $(LDFLAGS) -Wl,-Map=$(OUT_DIR)/$(BOARD_DDR_100_TARGET).map \
		$(STARTUP_OBJ) $(BOARD_DDR_100_MAIN_OBJ) $(UART_DRIVER_OBJ) \
		$(DMA_DRIVER_OBJ) $(FIR_DRIVER_OBJ) -lgcc -o "$@"

$(BOARD_DDR_100_BIN): $(BOARD_DDR_100_ELF)
	$(OBJCOPY) -S -O binary "$<" "$@"

$(BOARD_DDR_100_WORD_MEM): $(BOARD_DDR_100_BIN)
	$(OBJCOPY) -I binary -O verilog --verilog-data-width=4 --reverse-bytes=4 "$<" "$@"

$(SMOKE_100_ELF): $(STARTUP_OBJ) $(SMOKE_100_MAIN_OBJ) $(UART_DRIVER_OBJ) \
		$(SOFTWARE_DIR)/linker/soc_memory.ld
	$(CC) $(LDFLAGS) -Wl,-Map=$(OUT_DIR)/$(SMOKE_100_TARGET).map \
		$(STARTUP_OBJ) $(SMOKE_100_MAIN_OBJ) $(UART_DRIVER_OBJ) -lgcc -o "$@"

$(SMOKE_100_BIN): $(SMOKE_100_ELF)
	$(OBJCOPY) -S -O binary "$<" "$@"

$(SMOKE_100_WORD_MEM): $(SMOKE_100_BIN)
	$(OBJCOPY) -I binary -O verilog --verilog-data-width=4 --reverse-bytes=4 "$<" "$@"

all: firmware-smoke-100
.PHONY: firmware-smoke-100 firmware-board-ddr-100
-include $(SMOKE_100_MAIN_OBJ:.o=.d) $(BOARD_DDR_100_MAIN_OBJ:.o=.d)

BOARD_DDR_100_HEX := $(OUT_DIR)/$(BOARD_DDR_100_TARGET).hex
firmware-board-ddr-100: $(BOARD_DDR_100_HEX)
$(BOARD_DDR_100_HEX): $(BOARD_DDR_100_BIN)
	$(OBJCOPY) -I binary -O verilog "$<" "$@"

# 数据容量由一份配置生成 C 头文件，与 FPGA 顶层保持一致。
BOARD_BRAM_TARGET := firmware-board-bram
BOARD_BRAM_MAIN := $(OUT_DIR)/BoardBram.o
BOARD_BRAM_ELF := $(OUT_DIR)/$(BOARD_BRAM_TARGET).elf
BOARD_BRAM_BIN := $(OUT_DIR)/$(BOARD_BRAM_TARGET).bin
BOARD_BRAM_HEX := $(OUT_DIR)/$(BOARD_BRAM_TARGET).hex
BOARD_BRAM_MEM := $(OUT_DIR)/$(BOARD_BRAM_TARGET)-word.mem
BOARD_MEMORY_HEADER := $(OUT_DIR)/BoardMemory.h

all: firmware-board-bram
.PHONY: firmware-board-bram
firmware-board-bram: $(BOARD_BRAM_ELF) $(BOARD_BRAM_BIN) $(BOARD_BRAM_HEX) $(BOARD_BRAM_MEM)
	@CROSS_COMPILE="$(CROSS_COMPILE)" \
		$(PROJECT_ROOT)/tools/performance/check_cm0_image.sh "$(BOARD_BRAM_ELF)" "$(BOARD_BRAM_BIN)"

$(BOARD_MEMORY_HEADER): $(PROJECT_ROOT)/tools/performance/MemoryConfig.json \
		$(PROJECT_ROOT)/tools/performance/GenerateMemoryHeader.py | $(OUT_DIR)
	python3 "$(PROJECT_ROOT)/tools/performance/GenerateMemoryHeader.py" --output "$@"

$(BOARD_BRAM_MAIN): $(SOFTWARE_DIR)/board/BoardDemo.c $(BOARD_MEMORY_HEADER) \
		$(SOFTWARE_DIR)/include/diict_mmio.h | $(OUT_DIR)
	$(CC) $(CFLAGS) -I$(OUT_DIR) -DBOARD_USE_BRAM=1 -MMD -MP -c "$<" -o "$@"

$(BOARD_BRAM_ELF): $(STARTUP_OBJ) $(BOARD_BRAM_MAIN) $(UART_DRIVER_OBJ) $(DMA_DRIVER_OBJ) $(FIR_DRIVER_OBJ) \
		$(SOFTWARE_DIR)/linker/soc_memory.ld
	$(CC) $(LDFLAGS) -Wl,-Map=$(OUT_DIR)/$(BOARD_BRAM_TARGET).map \
		$(STARTUP_OBJ) $(BOARD_BRAM_MAIN) $(UART_DRIVER_OBJ) $(DMA_DRIVER_OBJ) $(FIR_DRIVER_OBJ) -lgcc -o "$@"

$(BOARD_BRAM_BIN): $(BOARD_BRAM_ELF)
	$(OBJCOPY) -S -O binary "$<" "$@"
$(BOARD_BRAM_HEX): $(BOARD_BRAM_BIN)
	$(OBJCOPY) -I binary -O verilog "$<" "$@"
$(BOARD_BRAM_MEM): $(BOARD_BRAM_BIN)
	$(OBJCOPY) -I binary -O verilog --verilog-data-width=4 --reverse-bytes=4 "$<" "$@"
-include $(BOARD_BRAM_MAIN:.o=.d)

# Same M0 test firmware for 64/128-bit profiles; bus width is read from hardware.
all: firmware-bandwidth
.PHONY: firmware-bandwidth
firmware-bandwidth: $(OUT_DIR)/firmware-bandwidth.elf $(OUT_DIR)/firmware-bandwidth.bin $(OUT_DIR)/firmware-bandwidth.hex
	@CROSS_COMPILE="$(CROSS_COMPILE)" $(PROJECT_ROOT)/tools/performance/check_cm0_image.sh "$(OUT_DIR)/firmware-bandwidth.elf" "$(OUT_DIR)/firmware-bandwidth.bin"
$(OUT_DIR)/Bandwidth.o: $(SOFTWARE_DIR)/dma-smoke/main.c $(SOFTWARE_DIR)/include/diict_mmio.h $(SOFTWARE_DIR)/drivers/diict_cycle_timer.h | $(OUT_DIR)
	$(CC) $(CFLAGS) -DDMA_USE_BRAM=1 -MMD -MP -c "$<" -o "$@"
$(OUT_DIR)/firmware-bandwidth.elf: $(STARTUP_OBJ) $(OUT_DIR)/Bandwidth.o $(DMA_DRIVER_OBJ) $(SOFTWARE_DIR)/linker/soc_memory.ld
	$(CC) $(LDFLAGS) -Wl,-Map=$(OUT_DIR)/firmware-bandwidth.map $(STARTUP_OBJ) $(OUT_DIR)/Bandwidth.o $(DMA_DRIVER_OBJ) -lgcc -o "$@"
$(OUT_DIR)/firmware-bandwidth.bin: $(OUT_DIR)/firmware-bandwidth.elf
	$(OBJCOPY) -S -O binary "$<" "$@"
$(OUT_DIR)/firmware-bandwidth.hex: $(OUT_DIR)/firmware-bandwidth.bin
	$(OBJCOPY) -I binary -O verilog "$<" "$@"
-include $(OUT_DIR)/Bandwidth.d
