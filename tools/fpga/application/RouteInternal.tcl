# 完整板顶布局布线，使用ADC实物引脚；可选bit参数用于首次上板。
# 片内时序及CDC必须通过，ADC/RGMII外部时序仍由板测和后续分析确认。
if {[llength $argv] > 1 || ([llength $argv] == 1 && [lindex $argv 0] ne "bit")} {
    error "usage: RouteInternal.tcl ?bit?"
}
set GenerateBit [expr {[llength $argv] == 1}]
source [file join [file dirname [info script]] ../performance/Common.tcl]
set OutputRoot [file join $RootDir workspace application]
set Input [CheckOutputPath [file join $OutputRoot fpga acquisition PostSynth.dcp]]
set Directory [CheckOutputPath [file join $OutputRoot fpga timing]]
if {![file isfile $Input]} { error "run application-fpga first: missing $Input" }
file mkdir $Directory
cd $Directory
set_param general.maxThreads 4
open_checkpoint $Input
opt_design
place_design -directive Explore
phys_opt_design -directive AggressiveExplore
route_design -directive Explore
phys_opt_design -directive AggressiveExplore
route_design -directive Explore

report_utilization -file [file join $Directory Utilization.rpt]
report_utilization -hierarchical -hierarchical_depth 8 -file [file join $Directory Hierarchy.rpt]
report_timing_summary -delay_type min_max -max_paths 20 -file [file join $Directory Timing.rpt]
report_cdc -details -file [file join $Directory Cdc.rpt]
report_bus_skew -file [file join $Directory BusSkew.rpt]
report_route_status -file [file join $Directory RouteStatus.rpt]
check_timing -file [file join $Directory CheckTiming.rpt]
write_checkpoint -force [file join $Directory PostRoute.dcp]

source [file join $RootDir tools fpga application CheckInternal.tcl]
CheckInternalTiming $Directory
source [file join $RootDir tools fpga application CheckAdcPins.tcl]
CheckAdcPins $RootDir $Directory
source [file join $RootDir tools fpga application CheckSdPins.tcl]
CheckSdPins $RootDir $Directory
report_io -file [file join $Directory Io.rpt]
puts "APPLICATION_INTERNAL_ROUTE_PASS (external ADC/RGMII timing remains unverified)"
if {$GenerateBit} {
    report_drc -file [file join $Directory Drc.rpt]
    write_bitstream -force [file join $Directory Application.bit]
    puts "APPLICATION_BITSTREAM_DONE [file join $Directory Application.bit]"
}
close_design
