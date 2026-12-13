# 完整采集顶层综合；ADC与网口引脚已连接，板级时序需另行检查。
source [file join [file dirname [info script]] ../performance/Common.tcl]
set OutputRoot [file join $RootDir workspace application]
set Directory [CheckOutputPath [file join $OutputRoot fpga acquisition]]
set BootMode sd
if {[info exists ::env(DIICT_APPLICATION_BOOT)]} { set BootMode $::env(DIICT_APPLICATION_BOOT) }
if {$BootMode ni {sd rom}} { error "DIICT_APPLICATION_BOOT must be sd or rom" }
set SdBootEnable [expr {$BootMode eq "sd"}]
set FirmwareName [expr {$SdBootEnable ? "SdBoot-word.mem" : "BootAcquisition-word.mem"}]
set Firmware [file join $OutputRoot firmware $FirmwareName]
set IpRoot [file join $OutputRoot ip clocks ip]
foreach Input [list $Firmware [file join $IpRoot soc_clk_wiz soc_clk_wiz.xci] \
               [file join $IpRoot NetworkClock NetworkClock.xci]] {
    if {![file isfile $Input]} { error "missing build input: $Input" }
}
file mkdir $Directory
cd $Directory
set_param general.maxThreads 4
create_project -force ApplicationAcquisition $Directory -part $PartName
set_property XPM_LIBRARIES {XPM_MEMORY} [current_project]
ImportGeneratedIps [list [file join $IpRoot soc_clk_wiz soc_clk_wiz.xci] \
                        [file join $IpRoot NetworkClock NetworkClock.xci]]
set_property verilog_define {DIICT_FPGA_XILINX} [current_fileset]
ReadSources [LoadSourceGroup Fpga [file join $RootDir tools ApplicationSources.json]] $Directory
read_xdc [file join $RootDir tools fpga performance Board.xdc]
read_xdc [file join $RootDir tools fpga application EthernetPins.xdc]
read_xdc [file join $RootDir tools fpga application AdcPins.xdc]
read_xdc [file join $RootDir tools fpga application SdPins.xdc]
set_property top FpgaApplicationTop [current_fileset]
set_property generic "ProgramHex=$Firmware SdBootEnable=$SdBootEnable" [current_fileset]
synth_design -top FpgaApplicationTop -part $PartName
source [file join $RootDir tools fpga application StreamTiming.tcl]
report_utilization -file [file join $Directory Utilization.rpt]
report_utilization -hierarchical -hierarchical_depth 8 -file [file join $Directory Hierarchy.rpt]
report_timing_summary -delay_type max -max_paths 20 -file [file join $Directory Timing.rpt]
report_cdc -details -file [file join $Directory Cdc.rpt]
report_clocks -file [file join $Directory Clocks.rpt]
report_bus_skew -file [file join $Directory BusSkew.rpt]
report_exceptions -file [file join $Directory Exceptions.rpt]
write_checkpoint -force [file join $Directory PostSynth.dcp]
puts "APPLICATION_FULL_SYNTHESIS_DONE $Directory (no bitstream; board IO timing pending)"
close_project
