# 同一器件/112.5MHz/寄存器夹具下比较2、3、4路独立FIR核，不生成SoC bit。
source [file join [file dirname [info script]] Common.tcl]
if {[llength $argv] < 1 || [llength $argv] > 3} {
    error "usage: BuildParallel.tcl 2|3|4 ?synth|route|check? ?DspFirst=0?"
}
set Lanes [lindex $argv 0]
if {$Lanes ni {2 3 4}} { error "lanes must be 2, 3 or 4" }
set Stage route
if {[llength $argv] > 1} { set Stage [lindex $argv 1] }
if {$Stage ni {synth route check}} { error "stage must be synth, route or check" }
set DspFirst 0
if {[llength $argv] > 2} { set DspFirst [lindex $argv 2] }
if {$DspFirst ni {0 1}} { error "DspFirst must be 0 or 1" }
set Name $Lanes
if {$DspFirst} { append Name -balanced }
set Directory [CheckOutputPath [file join $OutputRoot parallel fpga $Name] parallel]
file mkdir $Directory
cd $Directory
set_param general.maxThreads 4
create_project -in_memory -part $PartName
if {$Stage eq "check"} {
    open_checkpoint [file join $Directory Routed.dcp]
    set_property HD.CLK_SRC BUFGCTRL_X0Y0 [get_ports Clk]
    phys_opt_design -hold_fix
    route_design -directive Explore
} else {
    ReadSources [LoadSourceGroup ParallelTiming] $Directory
    synth_design -top FirParallelTiming -part $PartName -mode out_of_context -flatten_hierarchy rebuilt -generic "Lanes=$Lanes DspFirst=$DspFirst"
    create_clock -name CoreClk -period 8.888889 [get_ports Clk]
    set_property HD.CLK_SRC BUFGCTRL_X0Y0 [get_ports Clk]
    # 夹具外部的连线不代表实际板级IO；核心及夹具寄存器之间全部按CoreClk检查。
    set_false_path -from [get_ports {Stimulus[*]}]
    set_false_path -to [get_ports {Observation[*]}]
    # 这里只忽略异步复位端口，不忽略数据或控制路径。
    set_false_path -from [get_ports ResetN]
    report_utilization -file [file join $Directory UtilizationSynth.rpt]
    report_utilization -hierarchical -file [file join $Directory HierarchySynth.rpt]
    report_timing_summary -delay_type max -max_paths 20 -file [file join $Directory TimingSynth.rpt]
    if {$Stage eq "synth"} {
        puts "PARALLEL_SYNTH_DONE lanes=$Lanes $Directory"
        close_design
        exit
    }
    opt_design
    place_design -directive Explore
    phys_opt_design -directive AggressiveExplore
    route_design
    phys_opt_design -directive AggressiveExplore
    route_design -directive Explore
}
set Output [open [file join $Directory BuildConfig.json] w]
puts $Output [format {{"Lanes":%d,"DspFirst":%d,"ClockHz":112500000,"ClockSource":"BUFGCTRL_X0Y0"}} $Lanes $DspFirst]
close $Output
report_utilization -file [file join $Directory UtilizationRoute.rpt]
report_utilization -hierarchical -file [file join $Directory HierarchyRoute.rpt]
report_timing_summary -delay_type max -max_paths 30 -file [file join $Directory TimingSetup.rpt]
report_timing_summary -delay_type min -max_paths 30 -file [file join $Directory TimingHold.rpt]
check_timing -file [file join $Directory CheckTiming.rpt]
report_drc -file [file join $Directory Drc.rpt]
report_route_status -file [file join $Directory RouteStatus.rpt]
set Input [open [file join $Directory CheckTiming.rpt] r]
set Checks [read $Input]
close $Input
foreach Name {no_clock multiple_clock generated_clocks unconstrained_internal_endpoints loops latch_loops} {
    if {![regexp [format {checking %s \(0\)} $Name] $Checks]} { error "unconstrained or invalid internal timing: $Name" }
}
write_checkpoint -force [file join $Directory Routed.dcp]
foreach Type {setup hold} {
    set Paths [get_timing_paths -$Type -max_paths 1]
    if {[llength $Paths] != 1} { error "missing $Type path" }
    set Slack [get_property SLACK [lindex $Paths 0]]
    puts "PARALLEL_TIMING lanes=$Lanes type=$Type slack=$Slack"
    if {$Slack < 0} { error "parallel $Lanes $Type timing failed: $Slack ns" }
}
puts "PARALLEL_ROUTE_DONE lanes=$Lanes $Directory"
close_design
