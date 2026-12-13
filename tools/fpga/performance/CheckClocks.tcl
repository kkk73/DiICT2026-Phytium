# 完整片内时序和 CDC 检查；外部输入输出沿用已有板级约束。
check_timing -file [file join $Workspace ClockChecks.rpt]
set Input [open [file join $Workspace ClockChecks.rpt] r]
set Checks [read $Input]
close $Input
foreach Name {no_clock multiple_clock generated_clocks unconstrained_internal_endpoints loops latch_loops} {
    if {![regexp [format {checking %s \(0\)} $Name] $Checks]} {
        error "internal clock/path check failed: $Name"
    }
}
report_route_status -file [file join $Workspace RouteStatus.rpt]
# 在布局布线和正常 setup/hold 检查后，额外检查 CDC、Gray 总线和布线完整性。
set CdcText [report_cdc -details -return_string]
if {[regexp {CDC-[0-9]+\s+Critical} $CdcText]} {
    error "critical CDC structure found; bitstream suppressed"
}
set SkewText [report_bus_skew -return_string]
if {[regexp -nocase {VIOLATED} $SkewText]} {
    error "Gray bus skew failed; bitstream suppressed"
}
set Unrouted [get_nets -hierarchical -filter {ROUTE_STATUS == UNROUTED || ROUTE_STATUS == PARTIAL}]
if {[llength $Unrouted] != 0} { error "unrouted nets found: [llength $Unrouted]" }
puts "PERFORMANCE_CLOCK_CHECK PASS cpu_period_ns=[get_property PERIOD [get_clocks clk_out1_soc_clk_wiz]] data_period_ns=[get_property PERIOD [get_clocks clk_out2_soc_clk_wiz]]"

set ConfigFile [open [file join $RootDir tools performance MemoryConfig.json] r]
set ConfigText [read $ConfigFile]
close $ConfigFile
foreach {Field ClockName} {CpuClockHz clk_out1_soc_clk_wiz DataClockHz clk_out2_soc_clk_wiz} {
    if {![regexp [format {"%s"\s*:\s*([0-9]+)} $Field] $ConfigText Match Hertz]} { error "missing $Field" }
    set Period [get_property PERIOD [get_clocks $ClockName]]
    if {abs($Period - 1.0e9/$Hertz) > 0.001} { error "generated $ClockName period $Period disagrees with $Hertz Hz" }
}

foreach {Label ClockName} {Cpu clk_out1_soc_clk_wiz Data clk_out2_soc_clk_wiz} {
    set Clock [get_clocks $ClockName]
    set Path [lindex [get_timing_paths -setup -from $Clock -to $Clock -max_paths 1] 0]
    if {$Path eq ""} { error "missing $Label domain setup path" }
    puts "PERFORMANCE_DOMAIN $Label period_ns=[get_property PERIOD $Clock] setup_ns=[get_property SLACK $Path]"
}
