# 对同一次构建的已布线设计继续优化，保留全部时钟、CDC及功能配置。
source [file join [file dirname [info script]] Common.tcl]
set Workspace [CheckOutputPath [file join $OutputRoot fpga bram] fpga]
cd $Workspace
set_param general.maxThreads 4
open_checkpoint [file join $Workspace fpga_bram_post_route.dcp]
phys_opt_design -directive AggressiveExplore
route_design -directive MoreGlobalIterations
write_checkpoint -force [file join $Workspace fpga_bram_post_route.dcp]
WriteReports $Workspace fpga_bram ""
report_timing_summary -delay_type min -max_paths 50 -file fpga_bram_timing_hold.rpt
report_cdc -details -file fpga_bram_cdc.rpt
report_bus_skew -file fpga_bram_bus_skew.rpt
check_timing -file fpga_bram_check_timing.rpt
report_utilization -hierarchical -hierarchical_depth 8 -file fpga_bram_hierarchy_route.rpt
foreach Type {setup hold} {
    set Path [lindex [get_timing_paths -$Type -max_paths 1] 0]
    if {$Path eq "" || [get_property SLACK $Path] < 0} {
        error "refined $Type timing failed; bitstream suppressed"
    }
}
source [file join $ScriptDir CheckClocks.tcl]
report_drc -file fpga_bram_drc.rpt
write_bitstream -force fpga_bram.bit
puts "PERFORMANCE_REFINE_PASS $Workspace"
close_design
