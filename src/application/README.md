# 功能版采集处理系统

当前已接好完整RTL、C驱动和[裸机命令程序](../../software/application/console/README.md)：AD7606 同步采集八路 16-bit 数据，经共享 FIR 阵列处理，由 FPGA 主动发送 UDP 到电脑。Cortex-M0 只做配置、启动、停止、状态和中断处理，样本不经过 CPU 或内存 DMA。当前默认SD启动；原自动采集SD版已有波形和LOG1实物反馈，当前控制版默认停机，收到ACQ:START才采样。

```mermaid
flowchart LR
    ADC[AD7606 并口] --> Read[AdcReader 整组采样]
    Read --> FIR[FirScheduler + FirPool]
    FIR --> FIFO[FrameFifo 16组跨时钟缓冲]
    FIFO --> UDP[UdpTransmitter]
    UDP --> RGMII[RgmiiTransmitter]
    RGMII --> PHY[板载 PHY → 电脑]
    PHY --> RX[RgmiiReceiver + UdpReceiver]
    RX --> CMD[NetCommand 命令邮箱]
    CMD --> AXI
    CPU[Cortex-M0] --> AXI[AHB/AXI + crossbar]
    AXI --> CSR[AxiRegisterBus + AppRegisters]
    CSR --> Read
    CSR --> FIR
    CSR --> UDP
```

## 模块分工

| 目录/模块 | 具体做什么 |
| --- | --- |
| `core/CpuSystem.sv` | 集成指定 M0、AHB→AXI、自研观察模块；应用中断使用 IRQ11 |
| `soc/SocSystem.sv` | CPU/DMA crossbar、16 KiB程序存储、16 KiB SRAM、UART、DMA，连接新的应用寄存器窗口 |
| [`control/`](control/README.md) | AXI 单拍寄存器协议、配置检查、系数写入、软件输入、最后结果、中断 |
| [`adc/AdcReader.sv`](adc/README.md) | 同时触发八路转换，等待 BUSY，逐路读并口，输出一整组带序号的数据 |
| [`fir/`](fir/README.md) | FirBuffer统一保存通道样本和系数，FirSegment仅保留任务窗口；10+10+20+40+2 分段共享阵列，四路最高82 taps、四路最高40 taps |
| [`network/`](network/README.md) | 整组异步 FIFO、网络配置握手、UDP/IP/Ethernet 组包、CRC、RGMII双沿收发与命令邮箱 |
| [`stream/ApplicationStream.sv`](stream/README.md) | 连接实时通路，合并停机排空状态和发送序号 |
| `dma/` | 保留六通道内存/UART搬运，链式、有限循环、停止及中断；不接 FIR 端点 |
| [`boot/`](boot/README.md) | 受保护启动区和SD应用可写程序BRAM |
| [`sd/`](sd/README.md) | M0 SPI字节外设，仅用于SD启动 |
| `uart/` | 自研 APB UART，用于启动信息和后续软件控制 |
| [`fpga/FpgaApplicationTop.sv`](../../tools/fpga/application/README.md) | 50 MHz 输入，72 MHz SoC、125 MHz 网口、双沿管脚、系统及 CPU 单独复位 |

共用 FIFO、AHB→AXI、crossbar、AXI→APB 和存储模块继续复用 `src/common/`、`src/core/`、`src/soc/`。CPU 包由用户提供。采集与网络输出不依赖SPI；仅SD启动使用SPI。本版不包含DAC、DDR、ARP或Zephyr；新增UDP8081控制接收。工程使用 tools/ApplicationSources.json 指定模块。

## 启动与停止

M0 装载八路组合和系数，清空各路历史，提交网络地址，最后写 Run。原自动采集演示使用前四路82 taps、后四路40 taps均值滤波；当前ConsoleApp由电脑配置后启动。每360个 SoC 时钟发起一组 ADC 转换；在72 MHz配置下对应每路200 ksample/s。

写 Run=0 后不再启动新的转换，已经开始转换、进入 FIR 或等待发送的数据会继续完成。只有全部数据发完、跨域配置确认后，才允许更改系数和网络地址。系数更新保留历史；显式清历史单独发命令。改变通道组合会清空该通道历史。

波形数据发送不会等待电脑确认；控制命令由M0应答。片上 FIFO 满时通过 ready 逐级施加等待；ADC 不能无限等待，后续组无法保存时锁存错误并停采，已接收的数据继续排空。`Sent` 表示帧已离开发送逻辑，不代表电脑已收到。

## 验证和使用

```bash
make application-ci          # 30模块 + 5个无CPU集成 + 24个真实M0+C系统测试
make application-stream      # 本次新通路相关的8项测试
make application-fpga        # 整机综合，不生成bit
make application-timing      # 片内setup/hold、布线和Gray位间偏差检查
python3 tools/application/ReceiveSamples.py --frames 1000 --output Samples.csv
```

电脑通过 UDP 8080 接收采样和日志，通过 UDP 8081 配置系统。详见[控制协议](../../tools/application/ControlProtocol.md)。
