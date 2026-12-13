# XSDB脚本：连接已有hw_server，只写FPGA易失配置，不启动cs_server。
# 用法：bash RunXsdb.sh ProgramApplication.tcl ?BitFile? ?ServerUrl?
# 单独复制本脚本与Application.bit到同一目录时，也可以不传参数。
if {[llength $argv] > 2} {
    error "usage: ProgramApplication.tcl ?BitFile? ?ServerUrl?"
}
set ScriptDir [file normalize [file dirname [info script]]]
set RootDir [file normalize [file join $ScriptDir ../../..]]
set Candidates [list \
    [file join $ScriptDir Application.bit] \
    [file join $RootDir workspace application fpga timing Application.bit]]
set BitFile ""
foreach Candidate $Candidates {
    if {[file isfile $Candidate]} { set BitFile $Candidate; break }
}
if {[llength $argv] >= 1} { set BitFile [file normalize [lindex $argv 0]] }
if {$BitFile eq "" || ![file isfile $BitFile] || [file size $BitFile] == 0} {
    error "missing Application.bit; pass its full path as the first argument"
}
set ServerUrl TCP:127.0.0.1:3121
if {[llength $argv] == 2} { set ServerUrl [lindex $argv 1] }
connect -url $ServerUrl
# WSL重连后适配器可能仍关闭，先显式打开当前单板下载器。
if {[catch {jtag targets -open 1} CableError]} { puts "JTAG_OPEN_NOTE $CableError" }
puts [targets]
if {[catch {
    targets -set -filter {name =~ "xc7a100t*"} -timeout 5
    fpga -file $BitFile
} Reason]} {
    disconnect
    error "FPGA programming failed: $Reason"
}
puts "PROGRAM_DONE $BitFile"
disconnect
