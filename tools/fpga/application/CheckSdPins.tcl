# 在布线设计上核对SD实际引脚；MISO通过两级同步器进入系统域。
proc CheckSdPins {RootDir Directory} {
    set Expected [dict create SdClk U7 SdCsN Y8 SdMosi AA8 SdMiso Y9]
    set Output [open [file join $Directory SdPins.rpt] w]
    dict for {Name Pin} $Expected {
        set Port [get_ports -quiet $Name]
        if {[llength $Port] != 1} { error "missing SD port: $Name" }
        set Actual [get_property PACKAGE_PIN $Port]
        set Standard [get_property IOSTANDARD $Port]
        if {$Actual ne $Pin || $Standard ne "LVCMOS33"} {
            error "SD pin mismatch: $Name expected=$Pin/LVCMOS33 actual=$Actual/$Standard"
        }
        puts $Output "$Name $Actual $Standard"
    }
    close $Output
    puts "APPLICATION_SD_PIN_CHECK_PASS ports=4 io=LVCMOS33"
}
