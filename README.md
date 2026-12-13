# DiICT2026 · 八通道可配置 FIR SoC

[English](README.en.md) · [决赛技术报告（中文 PDF，73 页）](DiICT2026_FIR_ASIC_Report_v2.pdf) · [控制协议](tools/application/ControlProtocol.md) · [Apache-2.0](LICENSE)

面向电机振动和电流监测，系统以每路 **200 ksample/s** 同步采集八路 16 位信号。各通道独立设置 FIR 长度和系数，滤波结果按采样时刻成组发送。上位机通过同一根网线配置滤波器、启停采集、接收波形和日志。

| FPGA 与 AD7606 实物连接 | 上位机波形和滤波器配置 |
|:---:|:---:|
| [![Artix-7 开发板与 AD7606 并口接线](assets/Board.jpg)](assets/Board.jpg) | [![八路波形和配置界面](assets/Scope.png)](assets/Scope.png) |

## 数据通路

[![八通道采集、FIR 处理和网络控制架构](assets/Architecture.png)](assets/Architecture.png)

**八路共享计算阵列。** 四路最多支持 82 抽头（81 阶），另四路最多支持 40 抽头。调度器按通道选用 10、10、20、40、2 抽头的计算段。各段读取同一卷积窗口的不同部分，部分和合并后统一舍入、饱和。每路保留独立的 Q1.15 系数和采样历史，实时样本无需 CPU 或内存 DMA 搬运。

**滤波长度与响应时间。** 在 200 ksample/s 下，线性相位 FIR 从 82 抽头切换为 20 抽头，群延时从 202.5 μs 降至 47.5 μs。硬件处理时间单独计量。72 MHz 时钟下，每组间隔 360 拍，满配置无背压仿真最长用时 261 拍（3.625 μs），还剩 99 拍。

## 快速验证

安装 Python 3.11+、GNU Make、g++ 和 Verilator。以下测试无需 Cortex-M0 RTL。

```bash
make check
python3 -B tools/Application.py test --case ApplicationStream
make test
```

`ApplicationStream` 从 ADC 并口模型送入数据，逐点核对 FIR 输出，再由 Python 检查以太网 CRC、IPv4 校验和及 UDP 载荷。成功日志中可见 `PASS APPLICATION_STREAM` 和 `PACKET_CHECK PASS`。

| 入口 | 覆盖范围 |
| --- | --- |
| `make check` | 工程结构、RTL 命名、源码和测试清单 |
| `make test` | 30 项模块测试、5 项无 CPU 集成测试、33 项主机测试 |
| `make application-firmware` | 构建裸机程序，检查 13 个固件镜像的 ARMv6-M 指令 |
| `make ci` | 完整验证，含 24 项 Cortex-M0 与裸机 C 系统测试 |

## FPGA 上板

固件使用 `arm-none-eabi-` 工具链。整机仿真和 FPGA 构建需自行取得 [Arm Cortex-M0 RTL](THIRD_PARTY_NOTICES.md)。原型器件为 `xc7a100tfgg484-2L`，使用 Vivado 2023.2。

```bash
make application-firmware
make check-m0
make ci
make application-bit
```

按[上板说明](tools/fpga/application/README.md)加载 `workspace/application/fpga/timing/Application.bit`，按[启动说明](software/application/boot/README.md)将 `workspace/application/firmware/ControlSd.img` 写入 SD 卡。启动后默认停采。板端地址为 `192.168.0.4`，电脑可设为 `192.168.0.100/24`。

```bash
python3 tools/application/ControlClient.py --command '*IDN?' --command 'ACQ:START'
python3 tools/application/ReceiveSamples.py --frames 1000 --output Samples.csv
python3 tools/application/ControlClient.py --command 'ACQ:STOP'
```

命令按顺序执行，避免多个程序同时占用 UDP 8080。仓库提供 [Python 客户端](tools/application/README.md)和[滤波器系数示例](tools/application/demo/coefficients/README.md)。图中的 Windows 界面为独立程序。

## 两版 FPGA 实现

| XC7A100T 布线后结果 | 功能版 · `main` | 性能版 · [dual-82](https://github.com/kkk73/DiICT2026-Phytium/tree/dual-82) |
| --- | ---: | ---: |
| Cortex-M0 主频 | 72 MHz | 72 MHz |
| FIR 时钟 | 72 MHz | 112.5 MHz |
| LUT | 15,651 | 24,118 |
| FF | 9,552 | 13,821 |
| BRAM tile | 10.5 | 13.5 |
| DSP48E1 | 117 | 126 |

性能版用于测量计算核心与搬运通路。三路对称 FIR 在流水填满、连续输入三点块时达到 **3 samples/cycle**。独立的 128 位 BRAM 复制测试读写各 4096 字节，读写数据活动周期并集为 286 拍，聚合带宽为 **8192 × 112.5 / 286 = 3222.38 MB/s**。两项结果分别见报告第 5.3 节，资源见表 25。

标签 `dual-82` 包含两版源码。可在另一个目录查看性能版，保持当前工作目录不变。

```bash
git worktree add --detach ../DiICT-dual dual-82
```

## 90 nm ASIC 物理实现

报告第 6 章记录了 **81 抽头功能版快照**的 DC 综合和 ICC2 布局布线。根据 SRAM 宏的实际面积，将 FIR 历史与系数存储从 17 个存储体归并为 4 个，宏面积从 0.657752 mm² 降至 0.227499 mm²，减少 **65.41%**。布线后总单元面积为 2.026213 mm²。当前 FPGA 主线已扩展到 82 抽头。

## 源码与许可

[硬件导览](src/application/README.md) · [FIR 调度](src/application/fir/Scheduler.md) · [裸机软件](software/application/README.md) · [测试清单](tools/ApplicationSources.json)

报告第 9 章列出比赛交付包的目录。公开仓库提供自研 RTL、测试、固件和构建脚本，不包含 Arm CPU 源码、工艺库或后端交付包。构建输出保存在 `workspace/`，可用 `make clean-preview` 预览，再用 `make clean` 清理。

本仓库自研代码采用 [Apache License 2.0](LICENSE)。报告、插图和第三方材料的授权范围见[许可说明](THIRD_PARTY_NOTICES.md)。
