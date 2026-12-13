# 在已经打开的布线设计上检查片内时序及对应报告，不放宽原有时钟要求。
proc CheckInternalTiming {Directory} {
    foreach Type {setup hold} {
        set Path [get_timing_paths -$Type -max_paths 1]
        if {![llength $Path]} { error "missing internal $Type timing path" }
        set Slack [get_property SLACK [lindex $Path 0]]
        puts "APPLICATION_INTERNAL_TIMING $Type slack_ns=$Slack"
        if {$Slack < 0} { error "internal $Type timing still fails: $Slack ns" }
    }

    foreach Name {RouteStatus BusSkew CheckTiming Cdc} {
        set Input [open [file join $Directory ${Name}.rpt] r]
        set Text($Name) [read $Input]
        close $Input
    }
    foreach {Name Pattern} {Routable routable Complete {fully routed}} {
        if {![regexp [format {# of %s nets\.+\s*:\s*([0-9]+)} $Pattern] $Text(RouteStatus) Match Count($Name)]} {
            error "missing route status: $Name"
        }
    }
    if {$Count(Routable) != $Count(Complete) ||
        ![regexp {# of nets with routing errors\.+\s*:\s*0\s*:} $Text(RouteStatus)]} {
        error "application still has incomplete or invalid routes"
    }
    set Skews [regexp -all -inline -line {^Slack \((?:MET|VIOLATED)\)\s*:\s*(-?[0-9.]+)ns} $Text(BusSkew)]
    if {[llength $Skews] != 10} { error "expected all five Gray bus skew results" }
    foreach {Match Slack} $Skews {
        if {$Slack < 0} { error "Gray bus skew still fails: $Slack ns" }
    }
    foreach Name {no_clock multiple_clock generated_clocks unconstrained_internal_endpoints loops latch_loops} {
        if {![regexp [format {checking %s \(0\)} $Name] $Text(CheckTiming)]} {
            error "application internal clock/path check failed: $Name"
        }
    }
    if {[regexp -line {^CDC-[0-9]+\s+Critical} $Text(Cdc)]} {
        error "application CDC report contains critical structures"
    }
    puts "APPLICATION_INTERNAL_CHECK_PASS routed_nets=$Count(Routable) gray_buses=5 internal_clocks_and_paths=complete"
}
