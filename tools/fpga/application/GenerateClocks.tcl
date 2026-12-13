# 两个独立 Clock Wizard：CPU/SoC 72 MHz，网口 125 MHz 和转发时钟。
source [file join [file dirname [info script]] ../performance/Common.tcl]
set OutputRoot [file join $RootDir workspace application]
set Directory [CheckOutputPath [file join $OutputRoot ip clocks]]
# IP目录是生成物；先删除旧版本，避免create_ip沿用少时钟输出的配置。
if {[file isdirectory [file join $Directory ip]]} { file delete -force [file join $Directory ip] }
file mkdir [file join $Directory ip]
create_project -force ApplicationClocks $Directory -part $PartName
foreach {Name Frequency} {soc_clk_wiz 72.000 NetworkClock 125.000} {
    create_ip -name clk_wiz -vendor xilinx.com -library ip -version 6.0 \
        -module_name $Name -dir [file join $Directory ip]
    set_property -dict [list CONFIG.PRIM_SOURCE {No_buffer} CONFIG.PRIM_IN_FREQ {50.000} \
        CONFIG.CLKOUT1_REQUESTED_OUT_FREQ $Frequency CONFIG.USE_RESET {true} \
        CONFIG.RESET_TYPE {ACTIVE_LOW} CONFIG.USE_LOCKED {true}] [get_ips $Name]
    if {$Name eq "NetworkClock"} {
        # 本板实测0度恢复FIR1收包；保留参数覆盖用于对照，PHY内部延迟值未读回。
        set Phase 0.000
        if {[info exists ::env(DIICT_RGMII_TX_PHASE)]} { set Phase $::env(DIICT_RGMII_TX_PHASE) }
        if {![string is double -strict $Phase] || $Phase < -360 || $Phase > 360} { error "invalid TX clock phase" }
        set_property -dict [list CONFIG.CLKOUT2_USED {true} \
            CONFIG.CLKOUT2_REQUESTED_OUT_FREQ {125.000} \
            CONFIG.CLKOUT2_REQUESTED_PHASE $Phase \
            CONFIG.CLKOUT3_USED {true} CONFIG.CLKOUT3_REQUESTED_OUT_FREQ {200.000}] [get_ips $Name]
    }
    generate_target all [get_ips $Name]
    validate_ip [get_ips $Name]
}
puts "APPLICATION_CLOCKS_GENERATED $Directory"
close_project
