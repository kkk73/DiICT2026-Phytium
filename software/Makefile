# Default firmware route, plus an explicit application entry.
SOFTWARE_ROOT := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
.PHONY: all application clean
all:
	+$(MAKE) --no-print-directory -C "$(SOFTWARE_ROOT)/performance" all
application:
	+$(MAKE) --no-print-directory -C "$(SOFTWARE_ROOT)/application" all
clean:
	+$(MAKE) --no-print-directory -C "$(SOFTWARE_ROOT)/performance" clean
	+$(MAKE) --no-print-directory -C "$(SOFTWARE_ROOT)/application" clean
