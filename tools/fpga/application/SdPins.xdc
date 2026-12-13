# 板载microSD卡槽，来自用户提供的本板例程；3.3 V SPI模式。
set_property PACKAGE_PIN U7  [get_ports {SdClk}]
set_property PACKAGE_PIN Y8  [get_ports {SdCsN}]
set_property PACKAGE_PIN AA8 [get_ports {SdMosi}]
set_property PACKAGE_PIN Y9  [get_ports {SdMiso}]
set_property IOSTANDARD LVCMOS33 [get_ports {SdClk SdCsN SdMosi SdMiso}]
set_property PULLUP TRUE [get_ports {SdCsN SdMosi SdMiso}]
set_property SLEW SLOW [get_ports {SdClk SdCsN SdMosi}]
