# Vivado硬件编程脚本，不是XSDB脚本。执行本文件会覆盖MCS所用地址的Flash扇区。
# 板卡：xc7a100t，N25Q128 3.3 V；Vivado2023.2使用MT25QL128兼容器件条目。
if {[llength $argv] < 1 || [llength $argv] > 2} {
    error "usage: ProgramFlash.tcl McsFile ?ServerUrl?"
}
set McsFile [file normalize [lindex $argv 0]]
if {![file isfile $McsFile] || [file size $McsFile] == 0 || [file extension $McsFile] ne ".mcs"} {
    error "missing or invalid MCS: $McsFile"
}
set ServerUrl localhost:3121
if {[llength $argv] == 2} { set ServerUrl [lindex $argv 1] }
set ScriptDir [file normalize [file dirname [info script]]]
if {[catch {exec python3 -B [file join $ScriptDir CheckServer.py] $ServerUrl 2>@1} CheckResult]} {
    error "hw_server preflight failed; no Flash operation has started.\n$CheckResult"
}
puts $CheckResult
set PartName mt25ql128-spi-x1_x2_x4
set CfgPart [lindex [get_cfgmem_parts $PartName] 0]
if {$CfgPart eq ""} { error "configuration memory not supported: $PartName" }
set RootDir [file normalize [file join [file dirname [info script]] ../../..]]
set WorkDir [file join $RootDir workspace flash program]
file mkdir $WorkDir
cd $WorkDir

# 必须在打开Hardware Manager之前关闭，避免本环境cs_server卡住。
set_param labtools.enable_cs_server false
open_hw_manager
set ServerOpen 0
set TargetOpen 0
set Failed [catch {
    puts "FLASH_CONNECT_BEGIN server=$ServerUrl cs_server=disabled"
    connect_hw_server -url $ServerUrl
    set ServerOpen 1
    puts "FLASH_CONNECT_PASS server=$ServerUrl"
    set Targets [get_hw_targets]
    if {[llength $Targets] != 1} {
        error "expected one JTAG target; found [llength $Targets]: $Targets"
    }
    current_hw_target [lindex $Targets 0]
    open_hw_target
    set TargetOpen 1
    set Devices {}
    foreach Device [get_hw_devices] {
        if {[string match xc7a100t* [get_property PART $Device]]} { lappend Devices $Device }
    }
    if {[llength $Devices] != 1} { error "expected exactly one xc7a100t device: $Devices" }
    set Device [lindex $Devices 0]
    current_hw_device $Device
    refresh_hw_device -update_hw_probes false $Device
    create_hw_cfgmem -hw_device $Device $CfgPart
    set Memory [get_property PROGRAM.HW_CFGMEM $Device]
    set_property PROGRAM.FILES [list $McsFile] $Memory
    set PrmFile [file rootname $McsFile].prm
    if {[file isfile $PrmFile]} { set_property PROGRAM.PRM_FILE $PrmFile $Memory }
    set_property PROGRAM.ADDRESS_RANGE use_file $Memory
    set_property PROGRAM.ERASE 1 $Memory
    set_property PROGRAM.BLANK_CHECK 1 $Memory
    set_property PROGRAM.CFG_PROGRAM 1 $Memory
    set_property PROGRAM.VERIFY 1 $Memory
    puts "FLASH_PROGRAM_BEGIN device=$Device part=$PartName file=$McsFile"
    # 先加载厂商的JTAG到SPI编程电路，再执行Flash擦除、写入和校验。
    create_hw_bitstream -hw_device $Device [get_property PROGRAM.HW_CFGMEM_BITFILE $Device]
    program_hw_devices $Device
    refresh_hw_device -update_hw_probes false $Device
    program_hw_cfgmem $Memory
    puts "FLASH_PROGRAM_PASS part=$PartName file=$McsFile"
    puts "POWER_CYCLE_REQUIRED: select Master SPI M2:M0=001, then power off/on"
} Reason Options]
if {$TargetOpen} { catch {close_hw_target} }
if {$ServerOpen} { catch {disconnect_hw_server} }
catch {close_hw_manager}
if {$Failed} { return -options $Options $Reason }
