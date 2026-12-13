# Vivado batch entry: BuildDdr.tcl ?EnablePerfCounters=1? ?OutputDirectory? ?bit|synth|route?
# The MIG/AXI clock-converter boundary matches the archived board design.
source [file join [file dirname [info script]] Common.tcl]
if {[llength $argv] > 3} {
    error "usage: BuildDdr.tcl ?EnablePerfCounters=1? ?OutputDirectory? ?bit|synth|route?"
}
set Stage bit
if {[llength $argv] > 2} { set Stage [lindex $argv 2] }
if {$Stage ni {bit synth route}} { error "stage must be bit, synth or route" }
set PerfOn 1
if {[llength $argv] > 0} { set PerfOn [lindex $argv 0] }
if {$PerfOn ni {0 1}} { error "EnablePerfCounters must be 0 or 1" }
set Variant ddr
if {!$PerfOn} { set Variant ddr_no_perf }
set Workspace [file join $OutputRoot fpga $Variant]
if {[llength $argv] > 1} { set Workspace [lindex $argv 1] }
set Workspace [CheckOutputPath $Workspace fpga]
set Firmware [file join $OutputRoot firmware firmware-board-ddr-100-word.mem]
set IpRoot [file join $OutputRoot ip ddr ip]
set DdrXdc [file join $OutputRoot ip ddr ddr3_mig.xdc]
set IpFiles [list \
    [file join $IpRoot mig_ddr3 mig_ddr3.xci] \
    [file join $IpRoot ddr3_clk_wiz ddr3_clk_wiz.xci] \
    [file join $IpRoot ddr3_axi_cdc ddr3_axi_cdc.xci] \
    [file join $OutputRoot ip soc_clock ip soc_clk_wiz soc_clk_wiz.xci]]
foreach Required [concat [list $Firmware $DdrXdc] $IpFiles] {
    if {![file isfile $Required]} { error "missing build input: $Required" }
}
set Sources [concat [list \
    [file join $RootDir src/performance/fpga/ResetRelease.sv] \
    [file join $RootDir src/performance/fpga/ProgramRom.sv] \
    [file join $RootDir src/performance/fpga/DdrAdapter.sv] \
    [file join $RootDir src/performance/fpga/DdrController.sv] \
    [file join $RootDir src/performance/fpga/FpgaDdrTop.sv]] [LoadSourceGroup Cpu]]
if {[file exists $Workspace]} { file delete -force $Workspace }
file mkdir $Workspace
cd $Workspace
set_param general.maxThreads 4
create_project -force PerformanceDdr $Workspace -part $PartName
set_property XPM_LIBRARIES {XPM_MEMORY} [current_project]
ImportGeneratedIps $IpFiles
set_property verilog_define {DIICT_FPGA_XILINX DIICT_DDR_MIG} [current_fileset]
ReadSources $Sources $Workspace
read_xdc [file join $ScriptDir Board.xdc]
read_xdc $DdrXdc
set_property top FpgaDdrTop [current_fileset]
set_property generic "ProgramHex=$Firmware EnablePerfCounters=$PerfOn" [current_fileset]
synth_design -top FpgaDdrTop -part $PartName
# Cut only the asynchronous calibration first-stage D input. Keep the second
# synchronizer stage and the AXI clock-converter paths fully timed.
set CalibEntry [get_pins -quiet UDdr/CalibMeta_reg/D]
if {[llength $CalibEntry] != 1} {
    error "expected one DDR calibration first-stage D pin, got: $CalibEntry"
}
set_false_path -to $CalibEntry
set LockedEntry [get_pins -quiet UDdr/LockedMeta_reg/D]
if {[llength $LockedEntry] != 1} { error "DDR lock synchronizer is missing" }
set_false_path -to $LockedEntry
source [file join $ScriptDir ClockTiming.tcl]
if {$Stage eq "synth"} {
    FinishSynthesis $Workspace fpga_ddr
    puts "FPGA_SYNTHESIS_DONE counters=$PerfOn $Workspace"
} else {
    FinishImplementation $Workspace fpga_ddr 0
    source [file join $ScriptDir CheckClocks.tcl]
    if {$Stage eq "bit"} { write_bitstream -force [file join $Workspace fpga_ddr.bit] }
    report_bus_skew -file [file join $Workspace fpga_ddr_bus_skew.rpt]
}
close_project
