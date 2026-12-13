# FPGA BRAM baseline, xc7a100tfgg484-2L.
# RESET and KEY1 are confirmed active-low board inputs. LED0..LED3 use the
# confirmed board pins; the former
# LED4 typo is intentionally absent.

set_property PACKAGE_PIN J19 [get_ports CLK_50M]
set_property IOSTANDARD LVCMOS33 [get_ports CLK_50M]
create_clock -name CLK_50M -period 20.000 [get_ports CLK_50M]

set_property PACKAGE_PIN L18 [get_ports RESET]
set_property IOSTANDARD LVCMOS33 [get_ports RESET]

set_property PACKAGE_PIN F19 [get_ports KEY1]
set_property IOSTANDARD LVCMOS33 [get_ports KEY1]

set_property PACKAGE_PIN U2 [get_ports UART_RX]
set_property IOSTANDARD LVCMOS33 [get_ports UART_RX]

set_property PACKAGE_PIN V2 [get_ports UART_TX]
set_property IOSTANDARD LVCMOS33 [get_ports UART_TX]

set_property PACKAGE_PIN K13 [get_ports LED0]
set_property PACKAGE_PIN M18 [get_ports LED1]
set_property PACKAGE_PIN N18 [get_ports LED2]
set_property PACKAGE_PIN N19 [get_ports LED3]
set_property IOSTANDARD LVCMOS33 [get_ports {LED0 LED1 LED2 LED3}]
