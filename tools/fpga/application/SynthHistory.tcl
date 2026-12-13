# Isolated storage packing experiment; not a modified FIR implementation.
source [file join [file dirname [info script]] ../performance/Common.tcl]
set OutputRoot [file join $RootDir workspace application]
foreach Mode {0 1} Name {distributed block} {
    set Directory [CheckOutputPath [file join $OutputRoot history_synth $Name]]
    file mkdir $Directory
    cd $Directory
    set_param general.maxThreads 4
    create_project -in_memory -part $PartName
    ReadSources [list [file join $RootDir tools verify probes application FirHistoryProbe.sv]] $Directory
    read_xdc [file join $RootDir tools fpga application FirClock.xdc]
    synth_design -top FirHistoryProbe -generic UseBram=$Mode -part $PartName -no_iobuf -flatten_hierarchy rebuilt
    report_utilization -file [file join $Directory Utilization.rpt]
    report_utilization -hierarchical -hierarchical_depth 4 -file [file join $Directory Hierarchy.rpt]
    report_timing_summary -delay_type max -max_paths 5 -file [file join $Directory Timing.rpt]
    puts "APPLICATION_HISTORY_SYNTHESIS_DONE $Name $Directory"
    close_project
}
