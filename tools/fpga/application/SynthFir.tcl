# Standalone FIR or scheduler, not a complete CPU/ADC/network system.
source [file join [file dirname [info script]] ../performance/Common.tcl]
set OutputRoot [file join $RootDir workspace application]
set FirTop FirManual
if {[info exists ::env(DIICT_FIR_TOP)]} { set FirTop $::env(DIICT_FIR_TOP) }
if {$FirTop ni {FirManual FirScheduler FirMath}} { error "unsupported FIR top: $FirTop" }
set Profile [dict get [dict create FirManual full81 FirScheduler scheduler FirMath math10] $FirTop]
set FlattenMode rebuilt
if {[info exists ::env(DIICT_FIR_KEEP_HIERARCHY)]} {
    if {$::env(DIICT_FIR_KEEP_HIERARCHY) ni {0 1}} { error "keep hierarchy must be 0 or 1" }
    if {$::env(DIICT_FIR_KEEP_HIERARCHY)} {
        set FlattenMode none
        append Profile _hierarchy
    }
}
set Directory [CheckOutputPath [file join $OutputRoot fir_synth $Profile]]
file mkdir $Directory
cd $Directory
set Sources [LoadSourceGroup $FirTop [file join $RootDir tools ApplicationSources.json]]
set_param general.maxThreads 4
create_project -in_memory -part $PartName
ReadSources $Sources $Directory
read_xdc [file join $RootDir tools fpga application FirClock.xdc]
synth_design -top $FirTop -part $PartName -no_iobuf -flatten_hierarchy $FlattenMode
report_utilization -file [file join $Directory Utilization.rpt]
report_utilization -hierarchical -hierarchical_depth 6 -file [file join $Directory Hierarchy.rpt]
report_timing_summary -delay_type max -max_paths 10 -file [file join $Directory Timing.rpt]
puts "APPLICATION_FIR_SYNTHESIS_DONE $FirTop flatten=$FlattenMode $Directory"
close_project
