# CPU与数据域分别生成时钟，频率与固件共用MemoryConfig.json。
set script_dir [file normalize [file dirname [info script]]]
set root_dir [file normalize [file join $script_dir ../../..]]
set workspace_dir [file join $root_dir workspace performance ip soc_clock]
set ip_dir [file join $workspace_dir ip]
set part_name xc7a100tfgg484-2L
set ConfigFile [open [file join $root_dir tools performance MemoryConfig.json] r]
set ConfigText [read $ConfigFile]
close $ConfigFile
foreach Name {CpuClockHz DataClockHz} {
    if {![regexp [format {"%s"\s*:\s*([0-9]+)} $Name] $ConfigText Match Value]} { error "missing $Name" }
    set $Name [format %.3f [expr {$Value / 1000000.0}]]
}

set_param general.maxThreads 4
file mkdir $workspace_dir
if {[file exists $workspace_dir/.Xil]} { file delete -force $workspace_dir/.Xil }
if {[file exists $ip_dir]} { file delete -force $ip_dir }
file mkdir $ip_dir

create_project -force soc_clk_wiz_ip $workspace_dir -part $part_name
create_ip -name clk_wiz -vendor xilinx.com -library ip -version 6.0 \
    -module_name soc_clk_wiz -dir $ip_dir
set_property -dict [list \
    CONFIG.PRIM_SOURCE {No_buffer} \
    CONFIG.PRIM_IN_FREQ {50.000} \
    CONFIG.CLKOUT1_REQUESTED_OUT_FREQ $CpuClockHz \
    CONFIG.CLKOUT2_USED {true} \
    CONFIG.CLKOUT2_REQUESTED_OUT_FREQ $DataClockHz \
    CONFIG.USE_RESET {true} \
    CONFIG.RESET_TYPE {ACTIVE_LOW} \
    CONFIG.USE_LOCKED {true}] [get_ips soc_clk_wiz]

generate_target all [get_ips soc_clk_wiz]
validate_ip [get_ips soc_clk_wiz]
set generated_files [get_files -all *soc_clk_wiz*]
if {[llength $generated_files] == 0} {
    error "SoC clock generation did not produce any files"
}
puts "SOC_CLK_WIZ_FILES $generated_files"
puts "SOC_CLK_WIZ_XCI [file join $ip_dir soc_clk_wiz.xci]"
close_project
