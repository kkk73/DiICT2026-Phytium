# Default firmware route, plus an explicit application entry.
SOFTWARE_ROOT := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
.PHONY: all application clean
all: application
application:
	+$(MAKE) --no-print-directory -C "$(SOFTWARE_ROOT)/application" all
clean:
	+$(MAKE) --no-print-directory -C "$(SOFTWARE_ROOT)/application" clean
