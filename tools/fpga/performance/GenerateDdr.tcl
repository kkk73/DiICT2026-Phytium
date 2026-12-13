# Reproducible MIG configuration/generation for the confirmed DDR3 device.
#
# The board pin map is a checked-in input derived from the supplied board
# mapping.  An override may be supplied with DIICT_DDR3_PINMAP for board
# revisions, but the script refuses placeholders or incomplete mappings.
set script_dir [file normalize [file dirname [info script]]]
set root_dir [file normalize [file join $script_dir ../../..]]
set workspace_dir [file join $root_dir workspace performance ip ddr]
if {[file exists $workspace_dir]} {
    # This is a reproducible build directory, not source.  Remove stale IP
    # instances so repeated runs cannot silently create mig_ddr3_2, _3, ... .
    file delete -force $workspace_dir
}
file mkdir $workspace_dir
set part_name xc7a100tfgg484-2L

if {[info exists ::env(DIICT_DDR3_PINMAP)]} {
    set pinmap_file [file normalize $::env(DIICT_DDR3_PINMAP)]
} else {
    set pinmap_file [file join $script_dir DdrPinmap.tcl]
}
if {![file exists $pinmap_file]} {
    error "DDR3 pin map is required: $pinmap_file"
}
source $pinmap_file
if {![info exists ::ddr3_pinmap]} {
    error "$pinmap_file must define ::ddr3_pinmap as a dict"
}

set required_pins {}
for {set i 0} {$i < 15} {incr i} { lappend required_pins "ddr3_addr\[$i\]" }
for {set i 0} {$i < 3} {incr i} { lappend required_pins "ddr3_ba\[$i\]" }
foreach name {ddr3_cas_n ddr3_ras_n ddr3_we_n ddr3_reset_n} { lappend required_pins $name }
foreach name {ddr3_ck_p\[0\] ddr3_ck_n\[0\] ddr3_cke\[0\] ddr3_odt\[0\]} { lappend required_pins $name }
for {set i 0} {$i < 16} {incr i} { lappend required_pins "ddr3_dq\[$i\]" }
for {set i 0} {$i < 2} {incr i} {
    lappend required_pins "ddr3_dm\[$i\]" "ddr3_dqs_p\[$i\]" "ddr3_dqs_n\[$i\]"
}
foreach name $required_pins {
    if {![dict exists $::ddr3_pinmap $name]} {
        error "DDR3 pin map missing $name"
    }
    set entry [dict get $::ddr3_pinmap $name]
    if {[llength $entry] ni {2 4}} {
        error "DDR3 pin map entry $name must be {PAD IOSTANDARD {IN_TERM} {SLEW}}"
    }
    if {[lindex $entry 0] eq "REPLACE" || [lindex $entry 0] eq ""} {
        error "DDR3 pin map entry $name still contains a placeholder PAD"
    }
}

set prj_file [file join $workspace_dir mig_ddr3_artix7.prj]
set ip_dir [file join $workspace_dir ip]
file mkdir $ip_dir
set ch [open $prj_file w]
puts $ch {<?xml version="1.0" encoding="UTF-8" standalone="no" ?>}
puts $ch {<Project NoOfControllers="1">}
puts $ch {  <ModuleName>mig_ddr3</ModuleName>}
puts $ch {  <dci_inouts_inputs>1</dci_inouts_inputs>}
puts $ch {  <dci_inputs>1</dci_inputs>}
puts $ch {  <Debug_En>OFF</Debug_En>}
puts $ch {  <DataDepth_En>1024</DataDepth_En>}
puts $ch {  <LowPower_En>ON</LowPower_En>}
puts $ch {  <XADC_En>Enabled</XADC_En>}
puts $ch {  <TargetFPGA>xc7a100t-fgg484/-2L</TargetFPGA>}
puts $ch {  <Version>4.2</Version>}
puts $ch {  <SystemClock>No Buffer</SystemClock>}
puts $ch {  <ReferenceClock>Use System Clock</ReferenceClock>}
puts $ch {  <SysResetPolarity>ACTIVE LOW</SysResetPolarity>}
puts $ch {  <BankSelectionFlag>FALSE</BankSelectionFlag>}
puts $ch {  <InternalVref>1</InternalVref>}
puts $ch {  <dci_hr_inouts_inputs>50 Ohms</dci_hr_inouts_inputs>}
puts $ch {  <dci_cascade>0</dci_cascade>}
puts $ch {  <Controller number="0">}
puts $ch {    <MemoryDevice>DDR3_SDRAM/Components/MT41K256M16XX-107</MemoryDevice>}
puts $ch {    <TimePeriod>2500</TimePeriod>}
puts $ch {    <VccAuxIO>1.8V</VccAuxIO>}
puts $ch {    <PHYRatio>4:1</PHYRatio>}
puts $ch {    <InputClkFreq>200</InputClkFreq>}
puts $ch {    <UIExtraClocks>0</UIExtraClocks>}
puts $ch {    <MMCM_VCO>800</MMCM_VCO>}
puts $ch {    <MMCMClkOut0>1.000</MMCMClkOut0>}
puts $ch {    <MMCMClkOut1>1</MMCMClkOut1>}
puts $ch {    <MMCMClkOut2>1</MMCMClkOut2>}
puts $ch {    <MMCMClkOut3>1</MMCMClkOut3>}
puts $ch {    <MMCMClkOut4>1</MMCMClkOut4>}
puts $ch {    <DataWidth>16</DataWidth>}
puts $ch {    <DeepMemory>1</DeepMemory>}
puts $ch {    <DataMask>1</DataMask>}
puts $ch {    <ECC>Disabled</ECC>}
puts $ch {    <Ordering>Normal</Ordering>}
puts $ch {    <BankMachineCnt>4</BankMachineCnt>}
puts $ch {    <CustomPart>FALSE</CustomPart>}
puts $ch {    <NewPartName></NewPartName>}
puts $ch {    <RowAddress>15</RowAddress>}
puts $ch {    <ColAddress>10</ColAddress>}
puts $ch {    <BankAddress>3</BankAddress>}
puts $ch {    <MemoryVoltage>1.5V</MemoryVoltage>}
puts $ch {    <UserMemoryAddressMap>BANK_ROW_COLUMN</UserMemoryAddressMap>}
puts $ch {    <PinSelection>}
foreach name $required_pins {
    set entry [dict get $::ddr3_pinmap $name]
    lassign $entry pad iostandard
    set in_term ""
    set slew "FAST"
    if {[llength $entry] == 4} {
        set in_term [lindex $entry 2]
        set slew [lindex $entry 3]
    }
    puts $ch "      <Pin IN_TERM=\"$in_term\" IOSTANDARD=\"$iostandard\" PADName=\"$pad\" SLEW=\"$slew\" VCCAUX_IO=\"NORMAL\" name=\"$name\"/>"
}
puts $ch {    </PinSelection>}
puts $ch {    <System_Control>}
puts $ch {      <Pin Bank="Select Bank" PADName="No connect" name="sys_rst"/>}
puts $ch {      <Pin Bank="Select Bank" PADName="No connect" name="init_calib_complete"/>}
puts $ch {    </System_Control>}
puts $ch {    <TimingParameters><Parameters tcke="5" tfaw="35" tras="34" trcd="13.91" trefi="7.8" trfc="260" trp="13.91" trrd="6" trtp="7.5" twtr="7.5"/></TimingParameters>}
puts $ch {    <mrBurstLength name="Burst Length">8 - Fixed</mrBurstLength>}
puts $ch {    <mrBurstType name="Read Burst Type and Length">Sequential</mrBurstType>}
puts $ch {    <mrCasLatency name="CAS Latency">6</mrCasLatency>}
puts $ch {    <mrMode name="Mode">Normal</mrMode>}
puts $ch {    <mrDllReset name="DLL Reset">No</mrDllReset>}
puts $ch {    <mr2PartialArraySelfRefresh name="Partial-Array Self Refresh">Full Array</mr2PartialArraySelfRefresh>}
puts $ch {    <mr2CasWriteLatency name="CAS write latency">5</mr2CasWriteLatency>}
puts $ch {    <mr2AutoSelfRefresh name="Auto Self Refresh">Enabled</mr2AutoSelfRefresh>}
puts $ch {    <mr2SelfRefreshTempRange name="High Temparature Self Refresh Rate">Normal</mr2SelfRefreshTempRange>}
puts $ch {    <mr2RTTWR name="RTT_WR - Dynamic On Die Termination (ODT)">Dynamic ODT off</mr2RTTWR>}
puts $ch {    <mrPdMode name="DLL control for precharge PD">Slow Exit</mrPdMode>}
puts $ch {    <emrDllEnable name="DLL Enable">Enable</emrDllEnable>}
puts $ch {    <emrOutputDriveStrength name="Output Driver Impedance Control">RZQ/7</emrOutputDriveStrength>}
puts $ch {    <emrMirrorSelection name="Address Mirroring">Disable</emrMirrorSelection>}
puts $ch {    <emrCSSelection name="Controller Chip Select Pin">Disable</emrCSSelection>}
puts $ch {    <emrRTT name="RTT (nominal) - On Die Termination (ODT)">RZQ/4</emrRTT>}
puts $ch {    <emrPosted name="Additive Latency (AL)">0</emrPosted>}
puts $ch {    <emrOCD name="Write Leveling Enable">Disabled</emrOCD>}
puts $ch {    <emrDQS name="TDQS enable">Enabled</emrDQS>}
puts $ch {    <emrRDQS name="Qoff">Output Buffer Enabled</emrRDQS>}
puts $ch {    <PortInterface>AXI</PortInterface>}
puts $ch {    <AXIParameters>}
puts $ch {      <C0_C_RD_WR_ARB_ALGORITHM>RD_PRI_REG</C0_C_RD_WR_ARB_ALGORITHM>}
puts $ch {      <C0_S_AXI_ADDR_WIDTH>29</C0_S_AXI_ADDR_WIDTH>}
puts $ch {      <C0_S_AXI_DATA_WIDTH>32</C0_S_AXI_DATA_WIDTH>}
puts $ch {      <C0_S_AXI_ID_WIDTH>1</C0_S_AXI_ID_WIDTH>}
puts $ch {      <C0_S_AXI_SUPPORTS_NARROW_BURST>1</C0_S_AXI_SUPPORTS_NARROW_BURST>}
puts $ch {    </AXIParameters>}
puts $ch {  </Controller>}
puts $ch {</Project>}
close $ch

# Emit a matching board XDC from the same authoritative map.  This is kept in
# the generated workspace because the XDC is a build product and may differ
# for a board revision supplied via DIICT_DDR3_PINMAP.
set xdc_file [file join $workspace_dir ddr3_mig.xdc]
set xdc [open $xdc_file w]
puts $xdc "# Generated by [file tail [info script]]; do not edit."
foreach name $required_pins {
    set entry [dict get $::ddr3_pinmap $name]
    lassign $entry pad iostandard
    set in_term ""
    set slew "FAST"
    if {[llength $entry] == 4} {
        set in_term [lindex $entry 2]
        set slew [lindex $entry 3]
    }
    puts $xdc "set_property PACKAGE_PIN $pad \[get_ports {$name}\]"
    puts $xdc "set_property IOSTANDARD $iostandard \[get_ports {$name}\]"
    puts $xdc "set_property SLEW $slew \[get_ports {$name}\]"
    if {$in_term ne ""} {
        puts $xdc "set_property IN_TERM $in_term \[get_ports {$name}\]"
    }
}
close $xdc

create_project -force ddr3_mig_ip $workspace_dir -part $part_name
create_ip -name mig_7series -vendor xilinx.com -library ip -version 4.2 \
    -module_name mig_ddr3 -dir $ip_dir
set_property CONFIG.XML_INPUT_FILE $prj_file [get_ips mig_ddr3]

# The MIG wrapper receives the board 50 MHz oscillator.  Keep clock generation
# and AXI CDC as explicit vendor IPs; their generated HDL is a build product.
create_ip -name clk_wiz -vendor xilinx.com -library ip -version 6.0 \
    -module_name ddr3_clk_wiz -dir $ip_dir
set_property -dict [list \
    CONFIG.PRIM_SOURCE {No_buffer} \
    CONFIG.PRIM_IN_FREQ {50.000} \
    CONFIG.CLKOUT1_REQUESTED_OUT_FREQ {200.000} \
    CONFIG.USE_RESET {true} \
    CONFIG.RESET_TYPE {ACTIVE_LOW} \
    CONFIG.USE_LOCKED {true}] [get_ips ddr3_clk_wiz]

create_ip -name axi_clock_converter -vendor xilinx.com -library ip -version 2.1 \
    -module_name ddr3_axi_cdc -dir $ip_dir
set_property -dict [list \
    CONFIG.ADDR_WIDTH {29} \
    CONFIG.DATA_WIDTH {32} \
    CONFIG.ID_WIDTH {1} \
    CONFIG.ACLK_ASYNC {1}] [get_ips ddr3_axi_cdc]

generate_target all [get_ips mig_ddr3]
generate_target all [get_ips ddr3_clk_wiz]
generate_target all [get_ips ddr3_axi_cdc]
validate_ip [get_ips mig_ddr3]
validate_ip [get_ips ddr3_clk_wiz]
validate_ip [get_ips ddr3_axi_cdc]
set generated_files [get_files -all *mig_ddr3*]
set clk_files [get_files -all *ddr3_clk_wiz*]
set cdc_files [get_files -all *ddr3_axi_cdc*]
if {[llength $generated_files] == 0 || [llength $clk_files] == 0 || [llength $cdc_files] == 0} {
    error "DDR3 generation did not produce all MIG/clock/CDC files"
}
puts "DDR3_MIG_PRJ $prj_file"
puts "DDR3_MIG_XDC $xdc_file"
puts "DDR3_MIG_FILES $generated_files"
puts "DDR3_CLK_WIZ_FILES $clk_files"
puts "DDR3_AXI_CDC_FILES $cdc_files"
close_project
