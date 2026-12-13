# 在实际实现设计上核对23条ADC端口，避免只检查输入文件却漏掉最终管脚。
proc CheckAdcPins {RootDir Directory} {
    set Input [open [file join $RootDir tools fpga application AdcPins.xdc] r]
    set Text [read $Input]
    close $Input
    set Assignments [regexp -all -inline {set_property PACKAGE_PIN\s+([A-Z0-9]+)\s+\[get_ports\s+\{([A-Za-z0-9\[\]]+)\}\]} $Text]
    if {[llength $Assignments] != 69} { error "expected 23 ADC PACKAGE_PIN assignments" }
    set Output [open [file join $Directory AdcPins.rpt] w]
    foreach {Match Pin Name} $Assignments {
        set Port [get_ports -quiet $Name]
        if {[llength $Port] != 1} { error "missing ADC port: $Name" }
        set Actual [get_property PACKAGE_PIN $Port]
        set Standard [get_property IOSTANDARD $Port]
        if {$Actual ne $Pin || $Standard ne "LVCMOS33"} {
            error "ADC pin mismatch: $Name expected=$Pin/LVCMOS33 actual=$Actual/$Standard"
        }
        puts $Output "$Name $Actual $Standard"
    }
    close $Output
    puts "APPLICATION_ADC_PIN_CHECK_PASS ports=23 io=LVCMOS33"
}
