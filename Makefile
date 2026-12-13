ROOT_DIR := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
PYTHON ?= python3
VIVADO ?= vivado
CROSS_COMPILE ?= arm-none-eabi-
.DEFAULT_GOAL := help
.PHONY: help check ci test clean clean-preview check-m0
help:
	@echo 'make check | test | application-host | application-firmware | ci | application-bit | clean'
check: application-check performance-check
test: application-test application-integration application-host
check-m0:
	@test -s "$(ROOT_DIR)/src/core/m0_designstart/core/cortexm0ds/cortexm0ds_logic.v" || { echo 'Missing licensed Cortex-M0 RTL. See THIRD_PARTY_NOTICES.md'; exit 1; }
ci: check-m0 application-ci performance-ci
application-ci application-system application-lint application-fpga application-stream: check-m0
clean-preview:
	@$(PYTHON) tools/Project.py clean --dry-run
clean:
	@$(PYTHON) tools/Project.py clean
include $(ROOT_DIR)/tools/Application.mk
include $(ROOT_DIR)/tools/Performance.mk
