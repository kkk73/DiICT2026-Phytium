# 在Vivado中运行，替换所有硬件命令；不会连接下载线或写Flash。
set RootDir [file normalize [file join [file dirname [info script]] ../../../..]]
set Program [file join $RootDir tools fpga flash ProgramFlash.tcl]
set Image [file join $RootDir tools verify reports flash-n25q128 Application.mcs]
foreach Command {exec get_cfgmem_parts open_hw_manager connect_hw_server get_hw_targets current_hw_target open_hw_target
                 get_hw_devices get_property current_hw_device refresh_hw_device create_hw_cfgmem
                 set_property create_hw_bitstream program_hw_devices program_hw_cfgmem close_hw_target
                 disconnect_hw_server close_hw_manager} {
    if {[llength [info commands $Command]]} { rename $Command Original$Command }
}
proc exec {args} {
    if {[lindex $args 0] eq "python3" && [file tail [lindex $args 2]] eq "CheckServer.py"} {
        if {!$::PreflightOnline} { error "simulated unavailable server" }
        return "HW_SERVER_TCP_CHECK MOCK PASS"
    }
    return [uplevel 1 [linsert $args 0 Originalexec]]
}
proc get_cfgmem_parts {Name} {
    if {$Name ne "mt25ql128-spi-x1_x2_x4"} { error "wrong catalog query" }
    return $Name
}
proc open_hw_manager {} {
    if {[get_param labtools.enable_cs_server]} { error "cs_server still enabled" }
    incr ::Access
}
proc connect_hw_server {args} { set ::ConnectedServer [lindex $args 1] }
proc get_hw_targets {} { return $::Targets }
proc current_hw_target {Target} { return $Target }
proc open_hw_target {} { set ::Opened 1 }
proc get_hw_devices {} { return [dict keys $::DeviceParts] }
proc get_property {Property Object} {
    switch $Property {
        PART { return [dict get $::DeviceParts $Object] }
        PROGRAM.HW_CFGMEM { return MockMemory }
        PROGRAM.HW_CFGMEM_BITFILE { return MockHelper.bit }
        default { return [Originalget_property $Property $Object] }
    }
}
proc current_hw_device {Device} { return $Device }
proc refresh_hw_device {args} {}
proc create_hw_cfgmem {args} {
    if {[lindex $args 2] ne "mt25ql128-spi-x1_x2_x4"} { error "wrong memory part" }
}
proc set_property {Property Value Object} {
    if {$Object eq "MockMemory"} {
        dict set ::Properties $Property $Value
    } else {
        Originalset_property $Property $Value $Object
    }
}
proc create_hw_bitstream {args} { set ::Helper 1 }
proc program_hw_devices {Device} {
    if {!$::Helper} { error "missing helper image" }
    set ::HelperLoaded 1
}
proc program_hw_cfgmem {Memory} {
    if {!$::HelperLoaded || $Memory ne "MockMemory"} { error "wrong programming order" }
    foreach Property {PROGRAM.ERASE PROGRAM.BLANK_CHECK PROGRAM.CFG_PROGRAM PROGRAM.VERIFY} {
        if {[dict get $::Properties $Property] != 1} { error "missing $Property" }
    }
    if {[dict get $::Properties PROGRAM.ADDRESS_RANGE] ne "use_file"} { error "unexpected whole-device erase" }
    if {[dict get $::Properties PROGRAM.FILES] ne [list $::Image]} { error "wrong programming image" }
    if {$::FailProgram} { error "injected program failure" }
    set ::Programmed 1
}
proc close_hw_target {} { set ::Closed 1 }
proc disconnect_hw_server {} { set ::Disconnected 1 }
proc close_hw_manager {} { set ::ManagerClosed 1 }
proc ResetCase {} {
    set ::Targets {Target0}
    set ::DeviceParts [dict create Device0 xc7a100t]
    set ::Properties {}
    set ::PreflightOnline 1
    foreach Variable {Access Opened Helper HelperLoaded Programmed Closed Disconnected ManagerClosed FailProgram} {
        set ::$Variable 0
    }
}
proc RunCase {Name ExpectError} {
    set Failed [catch {uplevel #0 [list source $::Program]} Reason]
    if {$Failed != $ExpectError} { error "$Name unexpected result: $Reason" }
    if {$::Access && (!$::Disconnected || !$::ManagerClosed)} { error "$Name connection not closed" }
    if {$::Opened && !$::Closed} { error "$Name target not closed" }
    puts "FLASH_MOCK_CASE_PASS $Name"
}
ResetCase
set argv [list $Image]
RunCase normal 0
if {!$Programmed || $ConnectedServer ne "localhost:3121"} { error "normal programming flow incomplete" }
ResetCase
set argv [list $Image localhost:4000]
RunCase alternate_server 0
if {$ConnectedServer ne "localhost:4000"} { error "server argument ignored" }
ResetCase
set argv [list $Image]
set Targets {Target0 Target1}
RunCase multiple_cables 1
ResetCase
set DeviceParts [dict create Device0 xc7a35t]
RunCase wrong_device 1
ResetCase
set DeviceParts [dict create Device0 xc7a100t Device1 xc7a100t]
RunCase multiple_devices 1
ResetCase
set FailProgram 1
RunCase program_failure_cleanup 1
ResetCase
set argv [list [file join $RootDir workspace Missing.mcs]]
RunCase missing_image 1
if {$Access} { error "missing image attempted hardware access" }
ResetCase
set argv {}
RunCase missing_arguments 1
if {$Access} { error "missing arguments attempted hardware access" }
ResetCase
set argv [list $Image]
set PreflightOnline 0
RunCase server_unreachable 1
if {$Access} { error "offline server opened hardware manager" }
puts "FLASH_SCRIPT_MOCK PASS cases=9 cs_server=disabled hardware_access=none"
