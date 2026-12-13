# Explicit board action only: program volatile FPGA SRAM through hw_server.
# This does not start cs_server or program configuration flash.
set ScriptDir [file normalize [file dirname [info script]]]
set RootDir [file normalize [file join $ScriptDir ../../..]]
set BitFile [file join $RootDir workspace performance fpga ddr fpga_ddr.bit]
if {[llength $argv] > 1} { error "usage: ProgramDdr.tcl ?BitFile?" }
if {[llength $argv] == 1} { set BitFile [file normalize [lindex $argv 0]] }
if {![file isfile $BitFile] || [file size $BitFile] == 0} {
    error "missing DDR bitstream: $BitFile"
}
connect -url TCP:127.0.0.1:3121
puts [targets]
targets -set -filter {name =~ "xc7a100t"}
fpga -file $BitFile
puts "PROGRAM_DONE $BitFile"
disconnect
