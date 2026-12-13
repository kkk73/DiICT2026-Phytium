connect -url TCP:127.0.0.1:3121
targets -set -filter {name =~ "xc7a100t*"}
puts "FPGA_CONFIGURED [fpga -state]"
puts [fpga -config-status]
disconnect
