# FPGA 构建和下载

板卡使用 xc7a100tfgg484-2L，输入时钟 50 MHz。核对 [板级连接](BoardConnections.json) 和同目录 XDC 后，将 Vivado 2023.2 加入 PATH，并按[外部依赖说明](../../../THIRD_PARTY_NOTICES.md)放置处理器源码。

```bash
make application-bit
```

生成的 FPGA 配置为 `workspace/application/fpga/timing/Application.bit`。M0 的启动程序随 FPGA 配置加载，应用程序来自 `workspace/application/firmware/ControlSd.img`。写入 SD 卡前请备份卡内数据，详见 [SD 启动](../../../software/application/boot/README.md)。

在已连接 JTAG、已运行 hw_server 的电脑上，将 DIICT_VITIS_BIN 设为 Vitis 的 bin 目录。以下命令仅加载易失配置。

```bash
bash tools/fpga/application/RunXsdb.sh
```

板端默认地址为 192.168.0.4。电脑可使用 192.168.0.100/24，通过 UDP 8081 发送 `*IDN?` 和 `ACQ:START`，在 UDP 8080 接收 LOG1 应答与 FIR1 波形。
