# Compare the live application DMA with an explicit source snapshot.
source [file join [file dirname [info script]] ../performance/Common.tcl]
set ProjectRoot $RootDir
set OutputRoot [file join $ProjectRoot workspace application]
if {[llength $argv] > 2} { error "usage: SynthDma.tcl ?SourceRoot? ?RunName?" }
set SourceRoot $ProjectRoot
set RunName current
if {[llength $argv] > 0} { set SourceRoot [file normalize [lindex $argv 0]] }
if {[llength $argv] > 1} { set RunName [lindex $argv 1] }
if {![regexp {^[A-Za-z0-9-]+$} $RunName]} { error "invalid run name: $RunName" }
set RootDir $SourceRoot
set Sources [LoadSourceGroup Dma [file join $SourceRoot tools ApplicationSources.json]]
set RootDir $ProjectRoot
set Directory [CheckOutputPath [file join $OutputRoot dma_synth $RunName]]
file mkdir $Directory
cd $Directory
set_param general.maxThreads 4
create_project -in_memory -part $PartName
ReadSources $Sources $Directory
# Match the earlier independent DMA comparison: add the diagnostic clock
# after synthesis; resource counts do not claim an achieved clock frequency.
synth_design -top DmaController -part $PartName -no_iobuf -flatten_hierarchy rebuilt
create_clock -name ACLK -period 13.888889 [get_ports ACLK]
report_utilization -file [file join $Directory Utilization.rpt]
report_utilization -hierarchical -hierarchical_depth 5 -file [file join $Directory Hierarchy.rpt]
report_timing_summary -delay_type max -max_paths 10 -file [file join $Directory Timing.rpt]
puts "APPLICATION_DMA_SYNTHESIS_DONE source=$SourceRoot $Directory"
close_project
