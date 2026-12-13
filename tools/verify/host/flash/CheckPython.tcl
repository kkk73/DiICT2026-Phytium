# 在真实Vivado环境执行Python子进程，只探测测试用TCP端口，不调用硬件命令。
if {[llength $argv] != 2} { error "usage: CheckPython.tcl OpenEndpoint ClosedEndpoint" }
set RootDir [file normalize [file join [file dirname [info script]] ../../../..]]
set Checker [file join $RootDir tools fpga flash CheckServer.py]
puts "VIVADO_PYTHON [exec python3 -c {import sys; print(sys.executable); print(sys.version)}]"
set Cases [list \
    [list [lindex $argv 0] 0] \
    [list TCP:[lindex $argv 0] 0] \
    [list tcp://[lindex $argv 0] 0] \
    [list [lindex $argv 1] 1] \
    [list localhost 1] \
    [list localhost:0 1] \
    [list localhost:65536 1] \
    [list user@localhost:3121 1] \
    [list localhost:3121/path 1] \
    [list localhost:abc 1]]
foreach Case $Cases {
    lassign $Case Server ExpectedFailure
    set Failed [catch {exec python3 -B $Checker $Server 2>@1} Result]
    if {$Failed != $ExpectedFailure || [string match *Traceback* $Result]} {
        error "unexpected Python preflight result for $Server: $Result"
    }
    if {$Failed && ![string match *HW_SERVER_TCP_CHECK\ ERROR:* $Result]} {
        error "failure was not a handled endpoint error: $Result"
    }
    if {!$Failed && ![string match HW_SERVER_TCP_CHECK\ PASS* $Result]} {
        error "missing TCP success marker: $Result"
    }
    puts "VIVADO_PYTHON_CASE_PASS server=$Server rejected=$Failed"
}
puts "FLASH_VIVADO_PYTHON PASS cases=10 hardware_access=none"
