# Synthesize one block from the live tree or an explicit source snapshot.
source [file join [file dirname [info script]] Common.tcl]
if {[llength $argv] < 1 || [llength $argv] > 3} {
    error "usage: SynthBlock.tcl Ffa|Dma ?SourceRoot? ?RunName?"
}
set Group [lindex $argv 0]
if {$Group ni {Ffa Dma}} { error "unsupported block: $Group" }
set SourceRoot $RootDir
if {[llength $argv] > 1} { set SourceRoot [file normalize [lindex $argv 1]] }
set Name current
if {[llength $argv] > 2} { set Name [lindex $argv 2] }
if {![regexp {^[A-Za-z0-9-]+$} $Name]} { error "invalid run name: $Name" }
set Directory [CheckOutputPath [file join $OutputRoot blocks $Group $Name] blocks]
set Sources {}
set SourceGroup $Group
if {$Group eq "Ffa"} { set SourceGroup Parallel }
foreach File [LoadSourceGroup $SourceGroup] {
    set Relative [string range $File [expr {[string length $RootDir] + 1}] end]
    set File [file join $SourceRoot $Relative]
    if {![file isfile $File]} { error "missing source file: $File" }
    lappend Sources $File
}
if {$Group eq "Ffa"} {
    set Top FirParallel
    set Clock Clk
} else {
    set Top DmaController
    set Clock ACLK
}
file mkdir $Directory
cd $Directory
set_param general.maxThreads 4
create_project -in_memory -part $PartName
ReadSources $Sources $Directory
if {$Group eq "Ffa"} {
    synth_design -top $Top -part $PartName -no_iobuf -flatten_hierarchy rebuilt -generic {Lanes=3 DspFirst=1}
} else {
    synth_design -top $Top -part $PartName -no_iobuf -flatten_hierarchy rebuilt
}
create_clock -name $Clock -period 8.888889 [get_ports $Clock]
report_utilization -file [file join $Directory Utilization.rpt]
report_utilization -hierarchical -hierarchical_depth 5 \
    -file [file join $Directory Hierarchy.rpt]
report_timing_summary -delay_type max -max_paths 20 \
    -file [file join $Directory Timing.rpt]
puts "BLOCK_SYNTHESIS_DONE group=$Group source=$SourceRoot name=$Name $Directory"
close_project
