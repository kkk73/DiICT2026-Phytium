# 只转换文件，不连接hw_server。N25Q128为128 Mbit，即16 MiB。
if {[llength $argv] != 2} {
    error "usage: GenerateFlash.tcl BitFile McsFile"
}
set BitFile [file normalize [lindex $argv 0]]
set McsFile [file normalize [lindex $argv 1]]
if {![file isfile $BitFile] || [file size $BitFile] == 0 || [file extension $BitFile] ne ".bit"} {
    error "missing or invalid bitstream: $BitFile"
}
if {[file size $BitFile] >= 16*1024*1024 || [file extension $McsFile] ne ".mcs"} {
    error "expected a bitstream smaller than 16 MiB and an .mcs output"
}
file mkdir [file dirname $McsFile]
# -size的单位是MiB。起点0x0，仅装FPGA bit；不把SD应用拼进Flash。
write_cfgmem -force -format mcs -interface SPIx1 -size 16 \
    -loadbit [list up 0x0 $BitFile] -file $McsFile
puts "FLASH_IMAGE_PASS interface=SPIx1 size_mib=16 offset=0x0 file=$McsFile"
