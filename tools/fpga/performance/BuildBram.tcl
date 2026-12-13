# Vivado batch entry: BuildBram.tcl ?EnablePerfCounters=1? ?OutputDirectory? ?bit|synth|route?
# Example: vivado -mode batch -source tools/fpga/performance/BuildBram.tcl
source [file join [file dirname [info script]] Common.tcl]
if {[llength $argv] > 3} {
    error "usage: BuildBram.tcl ?EnablePerfCounters=1? ?OutputDirectory? ?bit|synth|route?"
}
set Stage bit
if {[llength $argv] > 2} { set Stage [lindex $argv 2] }
if {$Stage ni {bit synth route}} { error "stage must be bit, synth or route" }
set PerfOn 1
if {[llength $argv] > 0} { set PerfOn [lindex $argv 0] }
if {$PerfOn ni {0 1}} { error "EnablePerfCounters must be 0 or 1" }
set Variant bram
if {!$PerfOn} { set Variant bram_no_perf }
set Workspace [file join $OutputRoot fpga $Variant]
if {[llength $argv] > 1} { set Workspace [lindex $argv 1] }
set Workspace [CheckOutputPath $Workspace fpga]
set Firmware [file join $OutputRoot firmware firmware-board-bram-word.mem]
set ConfigFile [open [file join $RootDir tools performance MemoryConfig.json] r]
set ConfigText [read $ConfigFile]
close $ConfigFile
if {![regexp {"BaseAddr"\s*:\s*"0x60000000"} $ConfigText]} {
    error "BRAM BaseAddr must be 0x60000000"
}
if {![regexp {"DataBytes"\s*:\s*([0-9]+)} $ConfigText Match DataBytes]} {
    error "missing BRAM DataBytes"
}
if {$DataBytes < 4096 || $DataBytes > 262144 || ($DataBytes & ($DataBytes-1)) != 0} {
    error "BRAM DataBytes must be a power of two from 4096 to 262144"
}
set ClockXci [file join $OutputRoot ip soc_clock ip soc_clk_wiz soc_clk_wiz.xci]
foreach Required [list $Firmware $ClockXci] {
    if {![file isfile $Required]} { error "missing build input: $Required" }
}
set Sources [concat [list \
    [file join $RootDir src/performance/fpga/ResetRelease.sv] \
    [file join $RootDir src/performance/fpga/ProgramRom.sv] \
    [file join $RootDir src/performance/fpga/FpgaBramTop.sv]] [LoadSourceGroup Cpu]]

# Only the selected generated project is replaced. Inputs and formal submit
# images are outside this directory and are never modified by this flow.
if {[file exists $Workspace]} { file delete -force $Workspace }
file mkdir $Workspace
cd $Workspace
set_param general.maxThreads 4
create_project -force PerformanceBram $Workspace -part $PartName
set_property XPM_LIBRARIES {XPM_MEMORY} [current_project]
ImportGeneratedIps [list $ClockXci]
set_property verilog_define {DIICT_FPGA_XILINX} [current_fileset]
ReadSources $Sources $Workspace
read_xdc [file join $ScriptDir Board.xdc]
set_property top FpgaBramTop [current_fileset]
if {![regexp {"DmaDataBits"\s*:\s*([0-9]+)} $ConfigText Match DataBits]} { error "missing DmaDataBits" }
if {[info exists ::env(DIICT_DMA_BITS)]} { set DataBits $::env(DIICT_DMA_BITS) }
if {$DataBits ni {64 128}} { error "DmaDataBits must be 64 or 128" }
set_property generic "ProgramHex=$Firmware EnablePerfCounters=$PerfOn DataBytes=$DataBytes WideDataBits=$DataBits" [current_fileset]
synth_design -top FpgaBramTop -part $PartName
source [file join $ScriptDir ClockTiming.tcl]
if {$Stage eq "synth"} {
    FinishSynthesis $Workspace fpga_bram
    puts "FPGA_SYNTHESIS_DONE counters=$PerfOn $Workspace"
} else {
    FinishImplementation $Workspace fpga_bram 0
    source [file join $ScriptDir CheckClocks.tcl]
    if {$Stage eq "bit"} { write_bitstream -force [file join $Workspace fpga_bram.bit] }
}
close_project
