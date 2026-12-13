# Static Tcl/source-path validation; does not synthesize or generate IP.
source [file join [file dirname [info script]] Common.tcl]
set Checked 0
foreach File [concat [glob [file join $ScriptDir *.tcl]] [glob [file join $ScriptDir *.xdc]]] {
    set Input [open $File r]
    set Text [read $Input]
    close $Input
    if {![info complete $Text]} { error "incomplete Tcl script: $File" }
    incr Checked
}
foreach Group {Cpu Dma} {
    set Sources [LoadSourceGroup $Group]
    puts "FPGA_SOURCE_GROUP $Group [llength $Sources] files"
}
foreach Name {ResetRelease ProgramRom SramStorage FpgaBramTop DdrAdapter DdrController FpgaDdrTop} {
    set Source [file join $RootDir src performance fpga ${Name}.sv]
    if {![file isfile $Source]} { error "missing FPGA source: $Source" }
}
source [file join $ScriptDir DdrPinmap.tcl]
if {[dict size $::ddr3_pinmap] != 48} {
    error "expected 48 DDR pin mappings, got [dict size $::ddr3_pinmap]"
}
if {![catch {CheckOutputPath [file join $RootDir src]}]} {
    error "output guard accepted source directory"
}
if {![catch {CheckOutputPath [file join $OutputRoot firmware] fpga}]} {
    error "FPGA output guard accepted firmware directory"
}
set DdrTop [open [file join $RootDir src performance fpga FpgaDdrTop.sv] r]
set DdrText [read $DdrTop]
close $DdrTop
if {![regexp {DdrController[[:space:]]+UDdr[[:space:]]*\(} $DdrText]} {
    error "DDR instance name no longer matches calibration timing exception"
}
set Controller [open [file join $RootDir src performance fpga DdrController.sv] r]
set DdrText [read $Controller]
close $Controller
if {![regexp {logic[[:space:]]+CalibMeta,[[:space:]]*CalibSync} $DdrText]} {
    error "calibration synchronizer name no longer matches timing exception"
}
puts "FPGA_SCRIPT_CHECK PASS scripts=$Checked part=$PartName clocks=MemoryConfig.json"
