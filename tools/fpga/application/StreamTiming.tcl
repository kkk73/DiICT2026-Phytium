# 跨域数据依靠握手和 Gray 指针；限制物理传播时间，不让时钟分组覆盖这些检查。
set ClockSoc [get_clocks clk_out1_soc_clk_wiz]
set ClockNet [get_clocks clk_out1_NetworkClock]
set ClockRx [get_clocks RgmiiRxClk]
if {[llength $ClockSoc] != 1 || [llength $ClockNet] != 1 || [llength $ClockRx] != 1} {
    error "application SoC/network clocks are missing"
}
set_max_delay -datapath_only 8.000 -from $ClockSoc -to $ClockNet
set_max_delay -datapath_only 8.000 -from $ClockNet -to $ClockSoc

# RX时钟来自PHY，命令经独立异步FIFO进入SoC，不按同频时钟处理。
set_max_delay -datapath_only 8.000 -from $ClockRx -to $ClockSoc
set_max_delay -datapath_only 8.000 -from $ClockSoc -to $ClockRx

foreach {DestinationName ExpectedBits} {
    *UFrames/WriteMeta_reg* 5
    *UFrames/ReadMeta_reg*  5
    *UBytes/WriteMeta_reg*  5
    *UBytes/ReadMeta_reg*   5
    *UApplication/CompletedMeta_reg* 32
} {
    set Destination [get_cells -hierarchical -filter "IS_SEQUENTIAL == 1 && NAME =~ $DestinationName"]
    # Gray最高位可能与二进制指针合并，沿接收寄存器D脚寻找真实源端，避免漏掉这一位。
    set DataPins [get_pins -of_objects $Destination -filter {REF_PIN_NAME == D}]
    set Source [get_cells -of_objects [all_fanin -flat -startpoints_only -to $DataPins] \
        -filter {IS_SEQUENTIAL == 1}]
    if {[llength $Source] != $ExpectedBits || [llength $Destination] != $ExpectedBits} {
        error "incomplete Gray CDC bus: $DestinationName sources=[llength $Source] destinations=[llength $Destination] expected=$ExpectedBits"
    }
    set_bus_skew -from $Source -to $Destination 4.000
    puts "APPLICATION_GRAY_TIMING $DestinationName bits=$ExpectedBits"
}
