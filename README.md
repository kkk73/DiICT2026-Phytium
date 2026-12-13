# DiICT2026 · 八通道 FIR 采集 SoC

AD7606 同步采集八路 16 位信号，每路 200 ksample/s。硬件将同一采样时刻的八个点送入分段 FIR，处理结果通过异步 FIFO 进入千兆以太网发送端。Cortex-M0 负责启动、配置和状态查询，实时数据直接从采集端流向网络。

四路通道最多支持 82 个抽头，另四路最多支持 40 个抽头。各通道独立配置 Q1.15 系数。72 MHz 时钟下相邻采样组相隔 360 拍，满配置无等待仿真中每组处理用时 261 拍。

## 快速验证

使用 Python 3.11+、GNU Make、g++ 和 Verilator。以下命令无需安装 Arm 处理器 RTL。

```bash
make check
python3 -B tools/Application.py test --case ApplicationStream
make test
```

`make check` 检查源文件、命名和测试清单。单项测试 `ApplicationStream` 检查 ADC 模型、FIR 结果、跨时钟传输和 UDP 报文。`make test` 运行 30 项模块测试、5 项无 CPU 集成测试及 33 项主机测试。

## 完整系统

使用 Arm GNU Toolchain 的 `arm-none-eabi-` 工具链构建裸机程序。含 CPU 的验证和 FPGA 构建还需要自行取得 [Cortex-M0 RTL](THIRD_PARTY_NOTICES.md)。FPGA 工具为 Vivado 2023.2，器件为 xc7a100tfgg484-2L。

```bash
make application-firmware
make check-m0
make ci
make application-bit
```

`make ci` 包含 24 项真实处理器与裸机 C 的系统测试。构建结果位于 `workspace/application/`。保留需要的文件后，执行 `make clean-preview` 查看清理范围，再执行 `make clean`。

| 内容 | 入口 |
| --- | --- |
| 硬件设计 | [模块导览](src/application/README.md) · [分段 FIR](src/application/fir/README.md) |
| 软件 | [固件](software/application/README.md) · [SD 启动](software/application/boot/README.md) |
| FPGA | [构建和下载](tools/fpga/application/README.md) |
| 上位机 | [接收工具](tools/application/README.md) · [控制协议](tools/application/ControlProtocol.md) |
| 验证 | [源码和测试清单](tools/ApplicationSources.json) |

## 历史版本

`main` 维护八通道采集系统。标签 `dual-82` 同时保留独立的性能版，包含三路并行对称 FIR、128 位 BRAM 复制和可移除性能计数器。需要比较两版时，可在仓库根目录执行 `git worktree add --detach ../DiICT-dual dual-82`。
