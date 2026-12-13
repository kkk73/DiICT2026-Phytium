# 同一构建任务中，从已经通过检查的布线结果生成bit，避免重复布局布线。
source [file join [file dirname [info script]] Common.tcl]
set Workspace [CheckOutputPath [file join $OutputRoot fpga clock_bram] fpga]
set Input [file join $Workspace fpga_bram_post_route.dcp]
if {![file isfile $Input]} { error "run make performance-timing first: $Input" }
cd $Workspace
open_checkpoint $Input
foreach Type {setup hold} {
    set Path [lindex [get_timing_paths -$Type -max_paths 1] 0]
    if {$Path eq "" || [get_property SLACK $Path] < 0} { error "cannot generate bit: $Type timing failed" }
}
source [file join $ScriptDir CheckClocks.tcl]
report_drc -file [file join $Workspace fpga_bram_drc.rpt]
write_bitstream -force [file join $Workspace fpga_bram.bit]
puts "PERFORMANCE_BIT_DONE [file join $Workspace fpga_bram.bit]"
close_design
