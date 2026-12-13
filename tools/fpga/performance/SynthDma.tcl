# Standalone synthesis of the performance DMA.
# Usage: vivado -mode batch -source tools/fpga/performance/SynthDma.tcl \
#          -tclargs current ?OutputDirectory?
source [file join [file dirname [info script]] Common.tcl]
if {[llength $argv] < 1 || [llength $argv] > 2} {
    error "usage: SynthDma.tcl current ?OutputDirectory?"
}
set Mode [lindex $argv 0]
if {$Mode ne "current"} { error "mode must be current" }
set Workspace [file join $OutputRoot dma_area $Mode]
if {[llength $argv] > 1} { set Workspace [lindex $argv 1] }
set Workspace [CheckOutputPath $Workspace dma_area]
set Sources [LoadSourceGroup Dma]
set Top DmaController
if {[file exists $Workspace]} { file delete -force $Workspace }
file mkdir $Workspace
cd $Workspace
set_param general.maxThreads 4
create_project -in_memory -part $PartName
ReadSources $Sources $Workspace
synth_design -top $Top -part $PartName -no_iobuf -flatten_hierarchy rebuilt
create_clock -name ACLK -period 13.888889 [get_ports ACLK]
report_utilization -file [file join $Workspace utilization.rpt]
report_utilization -hierarchical -hierarchical_depth 4 \
    -file [file join $Workspace utilization_hierarchical.rpt]
report_timing_summary -delay_type max -max_paths 20 \
    -file [file join $Workspace timing_synth.rpt]
puts "DMA_AREA mode=$Mode counters=1 [file join $Workspace utilization.rpt]"
close_project
