# 本板网口连接，按用户提供的 27_udp_loop demo 引脚表整理。
# 引脚对应 FpgaApplicationTop 的端口名，原始 demo 名称保存在本地参考中。
# 此文件只分配网口引脚和 RX 时钟，不包含完整的 RGMII 输入/输出时序。
# 系统 CLK_50M/J19 和 RESET/L18 继续由基础板级文件分配。

create_clock -name RgmiiRxClk -period 8.000 [get_ports RgmiiRxClk]

set_property PACKAGE_PIN K18 [get_ports RgmiiRxClk]
set_property PACKAGE_PIN K19 [get_ports RgmiiRxControl]
set_property PACKAGE_PIN L14 [get_ports {RgmiiRxData[0]}]
set_property PACKAGE_PIN M15 [get_ports {RgmiiRxData[1]}]
set_property PACKAGE_PIN L16 [get_ports {RgmiiRxData[2]}]
set_property PACKAGE_PIN M16 [get_ports {RgmiiRxData[3]}]

set_property PACKAGE_PIN K17 [get_ports RgmiiTxClk]
set_property PACKAGE_PIN N20 [get_ports RgmiiTxControl]
set_property PACKAGE_PIN K16 [get_ports {RgmiiTxData[0]}]
set_property PACKAGE_PIN L15 [get_ports {RgmiiTxData[1]}]
set_property PACKAGE_PIN L13 [get_ports {RgmiiTxData[2]}]
set_property PACKAGE_PIN M13 [get_ports {RgmiiTxData[3]}]
set_property PACKAGE_PIN N22 [get_ports PhyResetN]

set_property IOSTANDARD LVCMOS33 [get_ports RgmiiRxClk]
set_property IOSTANDARD LVCMOS33 [get_ports RgmiiRxControl]
set_property IOSTANDARD LVCMOS33 [get_ports {RgmiiRxData[*]}]
set_property IOSTANDARD LVCMOS33 [get_ports RgmiiTxClk]
set_property IOSTANDARD LVCMOS33 [get_ports RgmiiTxControl]
set_property IOSTANDARD LVCMOS33 [get_ports {RgmiiTxData[*]}]
set_property IOSTANDARD LVCMOS33 [get_ports PhyResetN]
