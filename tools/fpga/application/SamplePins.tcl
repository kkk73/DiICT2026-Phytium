# 非侵入式JTAG SAMPLE：只读引脚，不使用EXTEST、不驱动引脚、不重配FPGA。
# 依赖本机Vivado的XC7A100TL/FGG484 BSDL，保存独立I/O快照，不能替代示波器时序测量。
set Samples 512
if {[llength $argv] > 0} { set Samples [lindex $argv 0] }
if {![string is integer -strict $Samples] || $Samples < 1 || $Samples > 10000} { error "invalid sample count" }
set Bsdl $::env(XILINX_VIVADO)/data/parts/xilinx/artix7/public/bsdl/xc7a100tl_fgg484.bsd
set Input [open $Bsdl r]
set Text [read $Input]
close $Input
if {![regexp {BOUNDARY_LENGTH[^;]+is 989;} $Text] || ![regexp {SAMPLE\s+\(000001\)} $Text]} {
    error "unexpected BSDL length or SAMPLE instruction"
}
set PinList {
    Reset L18 Key1 F19 Led0 K13 Led1 M18 Led2 N18 Led3 N19
    AdcBusy W5 AdcFirst V7 AdcCsN U6 AdcReadN V5 AdcConvstA W4 AdcConvstB V4 AdcReset Y3
    RgmiiTxClk K17 RgmiiTxControl N20 RgmiiTxData0 K16 RgmiiTxData1 L15 RgmiiTxData2 L13 RgmiiTxData3 M13
    RgmiiRxClk K18 RgmiiRxControl K19 PhyResetN N22
}
set Cells {}
foreach {Name Pin} $PinList {
    foreach Kind {input output3} {
        set Pattern [format {(\d+) \(BC_2, IO_%s, %s,} $Pin $Kind]
        if {![regexp $Pattern $Text Match Index]} { error "missing BSDL cell $Pin/$Kind" }
        lappend Cells [list $Name $Pin $Kind $Index]
    }
}
connect -url TCP:127.0.0.1:3121
jtag targets -open 1
after 500
puts "JTAG_CHAIN [jtag targets]"
jtag targets -set -filter {name =~ "xc7a100t*"}
set Seq [jtag sequence]
$Seq irshift -state IDLE -integer 6 9
$Seq drshift -capture -state IDLE -tdi 0 32
set Device [$Seq run -single -integer]
puts [format "JTAG_IDCODE %08x" $Device]
if {($Device & 0x0fffffff) != 0x03631093} { error "unexpected FPGA IDCODE" }
$Seq clear
# 每次读取都重新选择IDCODE和SAMPLE，防止服务器后台轮询改变IR。
$Seq atomic 1
$Seq irshift -state IDLE -integer 6 9
$Seq drshift -capture -state IDLE -tdi 0 32
$Seq irshift -state IDLE -integer 6 1
$Seq drshift -capture -state IDLE -tdi 0 989
puts "Index,TimeMs,Name,Pin,Kind,Cell,Value"
for {set Index 0} {$Index < $Samples} {incr Index} {
    set Values [$Seq run -bits]
    if {[llength $Values] != 2} { error "unexpected capture count" }
    set Identity [expr "0b[string reverse [lindex $Values 0]]"]
    if {($Identity & 0x0fffffff) != 0x03631093} { error "capture IDCODE mismatch" }
    set Bits [lindex $Values 1]
    # XSDB不同返回模式可能保留字节填充；只使用最低位先出的989位。
    if {[string length $Bits] != 989 && [string length $Bits] != 992} { error "unexpected SAMPLE length=[string length $Bits]" }
    set Bits [string range $Bits 0 988]
    set Now [clock milliseconds]
    foreach Cell $Cells {
        lassign $Cell Name Pin Kind Bit
        puts "$Index,$Now,$Name,$Pin,$Kind,$Bit,[string index $Bits $Bit]"
    }
}
$Seq clear
$Seq irshift -state IDLE -integer 6 9
$Seq run
$Seq delete
disconnect
