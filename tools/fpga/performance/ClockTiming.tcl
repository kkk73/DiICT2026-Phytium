# 仅限制真实 CPU/Data 跨域路径的传播时间；保留同步器后级和各域内部时序检查。
set CpuClock [get_clocks clk_out1_soc_clk_wiz]
set DataClock [get_clocks clk_out2_soc_clk_wiz]
if {[llength $CpuClock] != 1 || [llength $DataClock] != 1} {
    error "CPU/data clocks missing"
}
set_max_delay -datapath_only 8.000 -from $CpuClock -to $DataClock
set_max_delay -datapath_only 8.000 -from $DataClock -to $CpuClock

set GrayBuses 0
foreach Fifo [get_cells -hierarchical -filter {ORIG_REF_NAME == AsyncFifo || REF_NAME == AsyncFifo}] {
    foreach Receiver {ReadMeta WriteMeta} {
        set Destination [get_cells -hierarchical -filter "IS_SEQUENTIAL == 1 && NAME =~ $Fifo/${Receiver}_reg*"]
        set Pins [get_pins -of_objects $Destination -filter {REF_PIN_NAME == D}]
        set Source [get_cells -of_objects [all_fanin -flat -startpoints_only -to $Pins] \
            -filter {IS_SEQUENTIAL == 1}]
        if {[llength $Destination] != 4 || [llength $Source] != 4} {
            error "incomplete Gray bus $Fifo/$Receiver sources=[llength $Source] destinations=[llength $Destination]"
        }
        set_bus_skew -from $Source -to $Destination 4.000
        incr GrayBuses
    }
}
if {$GrayBuses != 20} { error "expected 20 Gray buses in two five-channel AXI bridges, found $GrayBuses" }
puts "PERFORMANCE_CLOCK_CONSTRAINTS cpu_period=[get_property PERIOD $CpuClock] data_period=[get_property PERIOD $DataClock] gray_buses=$GrayBuses"
