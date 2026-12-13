# Shared helpers; performance is the default source list and output root.
# Application scripts explicitly select their own manifest and output root.
set ScriptDir [file normalize [file dirname [info script]]]
set RootDir [file normalize [file join $ScriptDir ../../..]]
set OutputRoot [file join $RootDir workspace performance]
set PartName xc7a100tfgg484-2L

proc CheckOutputPath {Directory {Section ""}} {
    global OutputRoot
    set Directory [file normalize $Directory]
    set AllowedRoot [file join $OutputRoot $Section]
    if {![string match "${AllowedRoot}/*" $Directory]} {
        error "output must be below $AllowedRoot: $Directory"
    }
    return $Directory
}

proc LoadSourceGroup {Group {Manifest ""}} {
    global RootDir
    if {$Manifest eq ""} { set Manifest [file join $RootDir tools PerformanceSources.json] }
    set Input [open $Manifest r]
    set Text [read $Input]
    close $Input
    # These manifest groups are flat lists of repository paths. Read that
    # restricted representation directly: Vivado sets PYTHON to a bundled
    # directory, so launching a host Python interpreter here is unreliable.
    set Pattern [format {"%s"\s*:\s*\[([^\]]*)\]} $Group]
    if {![regexp $Pattern $Text Match Body]} {
        error "missing flat source-list group $Group in $Manifest"
    }
    set Sources {}
    foreach {Match Relative} [regexp -all -inline {"([^"\\]+)"} $Body] {
        set Source [file normalize [file join $RootDir $Relative]]
        if {![string match "${RootDir}/src/*" $Source] || ![file isfile $Source]} {
            error "invalid $Group source: $Source"
        }
        lappend Sources $Source
    }
    if {[llength $Sources] == 0} { error "empty source group: $Group" }
    return $Sources
}

proc ReadSources {Sources OutputDir} {
    # Vivado 2023.2 differs from Verilator on ANSI logic declarations under
    # default_nettype none. Relax disposable copies, never repository RTL.
    set RelaxedDir [file join $OutputDir rtl_relaxed]
    file mkdir $RelaxedDir
    foreach Source $Sources {
        set Input [open $Source r]
        set Text [read $Input]
        close $Input
        regsub -all {`default_nettype[ \t]+none} $Text {`default_nettype wire} Text
        set Relaxed [file join $RelaxedDir [file tail $Source]]
        set Output [open $Relaxed w]
        puts -nonewline $Output $Text
        close $Output
        read_verilog -sv $Relaxed
    }
}

proc ImportGeneratedIps {IpFiles} {
    foreach Xci $IpFiles {
        if {![file isfile $Xci]} { error "missing generated IP: $Xci" }
        import_ip -files $Xci
    }
    generate_target synthesis [get_ips]
    foreach Ip [get_ips] { create_ip_run $Ip }
    set Runs [get_runs -quiet *_synth_1]
    if {[llength $Runs] != [llength $IpFiles]} {
        error "expected [llength $IpFiles] IP synthesis runs, got: $Runs"
    }
    launch_runs $Runs -jobs 3
    foreach Run $Runs {
        wait_on_run $Run
        if {[get_property STATUS $Run] ne "synth_design Complete!"} {
            error "IP synthesis failed: $Run: [get_property STATUS $Run]"
        }
    }
}

proc WriteReports {Directory Name Suffix} {
    report_clocks -file [file join $Directory "${Name}_clocks${Suffix}.rpt"]
    report_utilization -file [file join $Directory "${Name}_utilization${Suffix}.rpt"]
    report_timing_summary -delay_type max -max_paths 50 \
        -file [file join $Directory "${Name}_timing${Suffix}.rpt"]
}

proc FinishSynthesis {Directory Name} {
    write_checkpoint -force [file join $Directory "${Name}_post_synth.dcp"]
    WriteReports $Directory $Name _synth
    report_utilization -hierarchical -hierarchical_depth 6 \
        -file [file join $Directory "${Name}_hierarchy_synth.rpt"]
    report_high_fanout_nets -max_nets 30 \
        -file [file join $Directory "${Name}_fanout_synth.rpt"]
}

proc FinishImplementation {Directory Name {WriteBit 1}} {
    FinishSynthesis $Directory $Name
    opt_design
    place_design -directive Explore
    phys_opt_design -directive AggressiveExplore
    write_checkpoint -force [file join $Directory "${Name}_post_place.dcp"]
    WriteReports $Directory $Name _place
    route_design
    phys_opt_design -directive AggressiveExplore
    route_design -directive Explore
    # 接近目标的布线路径再作一轮物理优化；不改变时钟或时序检查。
    set SetupPath [lindex [get_timing_paths -setup -max_paths 1] 0]
    if {$SetupPath ne "" && [get_property SLACK $SetupPath] < 0.0} {
        phys_opt_design -directive AggressiveExplore
        route_design -directive MoreGlobalIterations
    }
    write_checkpoint -force [file join $Directory "${Name}_post_route.dcp"]
    WriteReports $Directory $Name ""
    check_timing -file [file join $Directory "${Name}_check_timing.rpt"]
    report_timing_summary -delay_type min -max_paths 50 \
        -file [file join $Directory "${Name}_timing_hold.rpt"]
    report_cdc -details -file [file join $Directory "${Name}_cdc.rpt"]
    report_bus_skew -file [file join $Directory "${Name}_bus_skew.rpt"]
    report_utilization -hierarchical -hierarchical_depth 8 -file [file join $Directory "${Name}_hierarchy_route.rpt"]
    foreach Delay {setup hold} {
        set Path [lindex [get_timing_paths -$Delay -max_paths 1] 0]
        if {$Path eq ""} { error "no $Delay timing path found; bitstream suppressed" }
        set Slack [get_property SLACK $Path]
        if {$Slack < 0.0} {
            error "FPGA $Delay timing failed ($Slack ns); bitstream suppressed"
        }
    }
    if {$WriteBit} {
        write_bitstream -force [file join $Directory "${Name}.bit"]
        puts "FPGA_BITSTREAM [file join $Directory ${Name}.bit]"
    }
}
