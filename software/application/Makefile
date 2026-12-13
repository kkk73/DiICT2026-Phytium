# Bare-metal application foundation. All outputs stay in workspace/application.
SOFTWARE_DIR := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
PROJECT_ROOT := $(abspath $(SOFTWARE_DIR)/../..)
OUT_DIR := $(PROJECT_ROOT)/workspace/application/firmware
CROSS_COMPILE ?= arm-none-eabi-
CC := $(CROSS_COMPILE)gcc
OBJCOPY := $(CROSS_COMPILE)objcopy
SIZE := $(CROSS_COMPILE)size
PYTHON ?= python3
CFLAGS := -mcpu=cortex-m0 -mthumb -mfloat-abi=soft -std=c11 -Os -g3 \
	-ffreestanding -fno-builtin -ffunction-sections -fdata-sections \
	-Wa,--noexecstack -Wall -Wextra -Werror \
	-I$(SOFTWARE_DIR)/include -I$(SOFTWARE_DIR)/drivers
LDFLAGS := -nostdlib -nostartfiles -T$(SOFTWARE_DIR)/linker/Memory.ld \
	-Wl,--gc-sections,--build-id=none
DRIVERS := $(SOFTWARE_DIR)/drivers/diict_uart.c $(SOFTWARE_DIR)/drivers/diict_dma.c $(SOFTWARE_DIR)/drivers/AppDriver.c
HEADERS := $(wildcard $(SOFTWARE_DIR)/include/*.h $(SOFTWARE_DIR)/drivers/*.h)
PROGRAMS := Base Uart Dma Irq Base72 Acquisition ApplicationTest
CHECK_IMAGES := $(PROGRAMS) Boot AcquisitionApp BootTestApp SdBoot SdAcquisitionApp ConsoleApp

.PHONY: all check clean
all: $(foreach Name,$(PROGRAMS),$(OUT_DIR)/$(Name).hex $(OUT_DIR)/$(Name)-word.mem) check

$(OUT_DIR):
	@mkdir -p "$@"

$(OUT_DIR)/Startup.o: $(SOFTWARE_DIR)/startup/Startup.S | $(OUT_DIR)
	$(CC) -mcpu=cortex-m0 -mthumb -g3 -Wa,--noexecstack -c "$<" -o "$@"

define ProgramRules
$(OUT_DIR)/$(1).elf: $(SOFTWARE_DIR)/$(2)/Main.c $(DRIVERS) $(HEADERS) \
		$(SOFTWARE_DIR)/linker/Memory.ld $(OUT_DIR)/Startup.o
	$(CC) $(CFLAGS) $(3) $(LDFLAGS) -Wl,-Map=$(OUT_DIR)/$(1).map \
		$(OUT_DIR)/Startup.o $(SOFTWARE_DIR)/$(2)/Main.c $(DRIVERS) -lgcc -o "$$@"
	$(SIZE) "$$@" > $(OUT_DIR)/$(1).size
endef
$(eval $(call ProgramRules,Base,base,))
$(eval $(call ProgramRules,Uart,uart,))
$(eval $(call ProgramRules,Dma,dma,))
$(eval $(call ProgramRules,Irq,irq,))
$(eval $(call ProgramRules,Base72,base,-DBOARD_BAUD_DIV=38u))
$(eval $(call ProgramRules,Acquisition,acquisition,))
$(eval $(call ProgramRules,ApplicationTest,acquisition,-DAPPLICATION_SELF_TEST))

$(OUT_DIR)/%.bin: $(OUT_DIR)/%.elf
	$(OBJCOPY) -S -O binary "$<" "$@"

$(OUT_DIR)/%.hex: $(OUT_DIR)/%.elf
	$(OBJCOPY) -S -O verilog "$<" "$@"

$(OUT_DIR)/%-word.mem: $(OUT_DIR)/%.bin
	$(OBJCOPY) -I binary -O verilog --verilog-data-width=4 --reverse-bytes=4 "$<" "$@"

check: $(foreach Name,$(CHECK_IMAGES),$(OUT_DIR)/$(Name).bin)
	@set -e; for Name in $(CHECK_IMAGES); do \
		CROSS_COMPILE="$(CROSS_COMPILE)" $(PROJECT_ROOT)/tools/performance/check_cm0_image.sh \
		"$(OUT_DIR)/$$Name.elf" "$(OUT_DIR)/$$Name.bin"; done
	@PYTHONDONTWRITEBYTECODE=1 $(PYTHON) "$(PROJECT_ROOT)/tools/application/CheckFirmware.py" \
		--cross-compile "$(CROSS_COMPILE)" $(foreach Name,$(CHECK_IMAGES),"$(OUT_DIR)/$(Name).elf")

clean:
	$(RM) -r "$(OUT_DIR)"

# 4 KiB boot/vector/manifest region + 12 KiB application, one 16 KiB ROM.
BOOT_DRIVERS := $(SOFTWARE_DIR)/drivers/NetConsole.c $(SOFTWARE_DIR)/drivers/diict_uart.c
$(OUT_DIR)/BootVectors.o: $(SOFTWARE_DIR)/boot/BootVectors.S | $(OUT_DIR)
	$(CC) -mcpu=cortex-m0 -mthumb -Wa,--noexecstack -c "$<" -o "$@"
$(OUT_DIR)/Boot.elf: $(OUT_DIR)/BootVectors.o $(SOFTWARE_DIR)/boot/BootMain.c $(BOOT_DRIVERS) $(HEADERS) $(SOFTWARE_DIR)/linker/Boot.ld
	$(CC) $(CFLAGS) -nostdlib -nostartfiles -T$(SOFTWARE_DIR)/linker/Boot.ld -Wl,--gc-sections,--build-id=none $(OUT_DIR)/BootVectors.o $(SOFTWARE_DIR)/boot/BootMain.c $(BOOT_DRIVERS) -lgcc -o "$@"
$(OUT_DIR)/AcquisitionApp.elf: $(OUT_DIR)/Startup.o $(SOFTWARE_DIR)/acquisition/Main.c $(DRIVERS) $(BOOT_DRIVERS) $(SOFTWARE_DIR)/linker/Application.ld
	$(CC) $(CFLAGS) -DAPPLICATION_NET_CONSOLE -nostdlib -nostartfiles -T$(SOFTWARE_DIR)/linker/Application.ld -Wl,--gc-sections,--build-id=none $(OUT_DIR)/Startup.o $(SOFTWARE_DIR)/acquisition/Main.c $(DRIVERS) $(SOFTWARE_DIR)/drivers/NetConsole.c -lgcc -o "$@"
$(OUT_DIR)/BootTestApp.elf: $(OUT_DIR)/Startup.o $(SOFTWARE_DIR)/acquisition/Main.c $(DRIVERS) $(SOFTWARE_DIR)/linker/Application.ld
	$(CC) $(CFLAGS) -DAPPLICATION_SELF_TEST -nostdlib -nostartfiles -T$(SOFTWARE_DIR)/linker/Application.ld -Wl,--gc-sections,--build-id=none $(OUT_DIR)/Startup.o $(SOFTWARE_DIR)/acquisition/Main.c $(DRIVERS) -lgcc -o "$@"
$(OUT_DIR)/BootAcquisition.bin: $(OUT_DIR)/Boot.bin $(OUT_DIR)/AcquisitionApp.bin $(PROJECT_ROOT)/tools/application/CombineBoot.py
	$(PYTHON) $(PROJECT_ROOT)/tools/application/CombineBoot.py --boot $(OUT_DIR)/Boot.bin --app $(OUT_DIR)/AcquisitionApp.bin --output "$@"
$(OUT_DIR)/BootTest.bin: $(OUT_DIR)/Boot.bin $(OUT_DIR)/BootTestApp.bin $(PROJECT_ROOT)/tools/application/CombineBoot.py
	$(PYTHON) $(PROJECT_ROOT)/tools/application/CombineBoot.py --boot $(OUT_DIR)/Boot.bin --app $(OUT_DIR)/BootTestApp.bin --output "$@"
$(OUT_DIR)/Boot%.hex: $(OUT_DIR)/Boot%.bin
	$(OBJCOPY) -I binary -O verilog "$<" "$@"
all: $(OUT_DIR)/BootAcquisition.hex $(OUT_DIR)/BootAcquisition-word.mem $(OUT_DIR)/BootTest.hex $(OUT_DIR)/BootInvalid.hex

# 仅供拒绝损坏镜像的系统测试使用，修改清单CRC，不修改正式应用。
$(OUT_DIR)/BootInvalid.bin: $(OUT_DIR)/BootAcquisition.bin $(PROJECT_ROOT)/tools/verify/host/application/CorruptBoot.py
	$(PYTHON) $(PROJECT_ROOT)/tools/verify/host/application/CorruptBoot.py "$<" "$@"

# SD版仅把启动程序放进FPGA；应用来自卡，不预装到应用BRAM。
$(OUT_DIR)/SdBoot.elf: $(OUT_DIR)/BootVectors.o $(SOFTWARE_DIR)/boot/SdBootMain.c $(BOOT_DRIVERS) $(SOFTWARE_DIR)/drivers/SdCard.c $(SOFTWARE_DIR)/drivers/AppDriver.c $(HEADERS) $(SOFTWARE_DIR)/linker/Boot.ld
	$(CC) $(CFLAGS) -nostdlib -nostartfiles -T$(SOFTWARE_DIR)/linker/Boot.ld -Wl,--gc-sections,--build-id=none $(OUT_DIR)/BootVectors.o $(SOFTWARE_DIR)/boot/SdBootMain.c $(BOOT_DRIVERS) $(SOFTWARE_DIR)/drivers/SdCard.c $(SOFTWARE_DIR)/drivers/AppDriver.c -lgcc -o "$@"
$(OUT_DIR)/SdAcquisitionApp.elf: $(OUT_DIR)/Startup.o $(SOFTWARE_DIR)/acquisition/Main.c $(DRIVERS) $(BOOT_DRIVERS) $(HEADERS) $(SOFTWARE_DIR)/linker/Application.ld
	$(CC) $(CFLAGS) -DAPPLICATION_NET_CONSOLE -DAPPLICATION_SD_BOOT -nostdlib -nostartfiles -T$(SOFTWARE_DIR)/linker/Application.ld -Wl,--gc-sections,--build-id=none $(OUT_DIR)/Startup.o $(SOFTWARE_DIR)/acquisition/Main.c $(DRIVERS) $(SOFTWARE_DIR)/drivers/NetConsole.c -lgcc -o "$@"
all: $(OUT_DIR)/SdBoot.hex $(OUT_DIR)/SdBoot-word.mem $(OUT_DIR)/BootSd.img
$(OUT_DIR)/BootSd.img: $(OUT_DIR)/SdAcquisitionApp.bin $(OUT_DIR)/BootTestApp.bin $(PROJECT_ROOT)/tools/application/PackSd.py
	$(PYTHON) $(PROJECT_ROOT)/tools/application/PackSd.py create --app Capture=$(OUT_DIR)/SdAcquisitionApp.bin --app Test=$(OUT_DIR)/BootTestApp.bin --default 0 --output "$@"
all: $(OUT_DIR)/SdCases.stamp
$(OUT_DIR)/SdCases.stamp: $(OUT_DIR)/BootSd.img $(PROJECT_ROOT)/tools/verify/host/application/MakeSdCases.py
	$(PYTHON) $(PROJECT_ROOT)/tools/verify/host/application/MakeSdCases.py "$<"
	@touch "$@"

# 网口命令测试应用；原采集镜像保留作为对照，默认卡先运行命令应用。
CONSOLE_SOURCES := $(wildcard $(SOFTWARE_DIR)/console/*.c)
$(OUT_DIR)/ConsoleApp.elf: $(OUT_DIR)/Startup.o $(CONSOLE_SOURCES) $(wildcard $(SOFTWARE_DIR)/console/*.h) $(DRIVERS) $(BOOT_DRIVERS) $(HEADERS) $(SOFTWARE_DIR)/linker/Application.ld
	$(CC) $(CFLAGS) -nostdlib -nostartfiles -T$(SOFTWARE_DIR)/linker/Application.ld -Wl,--gc-sections,--build-id=none,-Map=$(OUT_DIR)/ConsoleApp.map $(OUT_DIR)/Startup.o $(CONSOLE_SOURCES) $(DRIVERS) $(SOFTWARE_DIR)/drivers/NetConsole.c -lgcc -o "$@"
	$(SIZE) "$@" > $(OUT_DIR)/ConsoleApp.size
all: $(OUT_DIR)/ConsoleApp.hex $(OUT_DIR)/ConsoleApp-word.mem

all: $(OUT_DIR)/ControlSd.img
$(OUT_DIR)/ControlSd.img: $(OUT_DIR)/ConsoleApp.bin $(OUT_DIR)/SdAcquisitionApp.bin $(OUT_DIR)/BootTestApp.bin $(PROJECT_ROOT)/tools/application/PackSd.py
	$(PYTHON) $(PROJECT_ROOT)/tools/application/PackSd.py create --app Control=$(OUT_DIR)/ConsoleApp.bin --app Capture=$(OUT_DIR)/SdAcquisitionApp.bin --app Test=$(OUT_DIR)/BootTestApp.bin --default 0 --output "$@"
$(OUT_DIR)/BootControl.bin: $(OUT_DIR)/Boot.bin $(OUT_DIR)/ConsoleApp.bin $(PROJECT_ROOT)/tools/application/CombineBoot.py
	$(PYTHON) $(PROJECT_ROOT)/tools/application/CombineBoot.py --boot $(OUT_DIR)/Boot.bin --app $(OUT_DIR)/ConsoleApp.bin --output "$@"
all: $(OUT_DIR)/BootControl.hex $(OUT_DIR)/CardControl.hex
$(OUT_DIR)/CardControl.hex: $(OUT_DIR)/ControlSd.img
	$(OBJCOPY) -I binary -O verilog "$<" "$@"
