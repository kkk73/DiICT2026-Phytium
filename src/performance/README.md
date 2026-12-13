# 性能版 SoC

本目录由初赛已验证设计迁移，CPU/ROM/SRAM保持72 MHz，DMA/FIR/数据总线使用独立可配置时钟，采用三路对称FIR 和 DMA v4。当前可运行的 RTL、软件、Testbench 和 FPGA 维护脚本均在新版目录。

```text
M0(72MHz) → 本地ROM/SRAM(32bit)
       ↕ AXI CDC
32bit crossbar → FIR / UART / DMA配置 / 数据BRAM窄口 ─┐
                                                    ├→ WideMemoryBus → 16KiB BRAM
六通道DmaController → DmaWideCopy(128bit) ───────────┘
                  └→ 原32bit双bank → FIR输入/输出 → BRAM
```

宽口只服务两个地址均在数据BRAM内的对齐内存复制，64/128位共用控制RTL；描述符仍走32位口。不符合条件的任务使用原32位执行器。CPU、CSR、跨时钟桥和FIR接口不扩宽。宽口与窄口在数据存储前分别仲裁读写，读保持至RLAST、写保持至B，CPU可以访问同一片数据BRAM。

## 模块

| 位置 | 模块 | 职责 |
| --- | --- | --- |
| `soc/` | `CpuMemoryBus`、`AxiAsyncBridge`、`AsyncFifo` | CPU本地访问、高速外设访问及DMA访问本地存储的跨域连接 |
| `dma/` | `DmaController`、`DmaRegisters`、`DmaCsrBus` | 六通道独立配置、描述符级调度、链式、状态与中断 |
| `dma/` | `DmaAxiMaster` | 独立 AXI 读写 burst、单 outstanding、路径选择 |
| `dma/` | `DmaWideCopy` | 对齐BRAM复制，64/128-bit、两个16-beat LUTRAM bank、独立读写 |
| `dma/` | `DmaMemoryPipeline` | 内存复制、bank 填充排空、尾包与错误收尾 |
| `dma/` | `DmaFirPipeline` | 数据 BRAM 读入、16-bit 样本解包、FIR 输出打包与 BRAM 写回 |
| `dma/` | `DmaPerfCounter`、`DmaMonitor` | 搬运量、等待、活跃期、重叠和空泡计数 |
| `fir/parallel/` | `FirParallel`、`FirCoefficientStore` | 1～82抽头可配置对称三路计算、系数LUTRAM及提交装载 |
| `fir/` | `FirScalar` | 三点打包、部分组预览、有效lane输出、顺序与版本关联 |
| `fir/` | `FirEndpoint`、`FirPerfCounter` | AXI 寄存器、双系数 bank 提交、流接口与可移除计数 |
| `uart/` | `Uart`、`UartTx`、`UartRx` | 自研 APB UART、TX/RX、FIFO与中断 |
| `fpga/` | `FpgaBramTop` | 板级时钟、复位、LED、存储接口及 CPU 连接 |
| `fpga/` | `ProgramRom`、`SramStorage` | Vivado ROM/BRAM 边界及前仿路径 |
| `soc/` | `WideTypes`、`WideMemoryBus`、`WideDataMemory` | 宽口类型、窄宽两主口仲裁、16 KiB同步BRAM及字节使能 |
| `soc/` | `AxiDataMemory` | 原32位BRAM参考及独立测试 |

共用单元在 `../common/`，CPU 包装在 `../core/`，crossbar、AXI/APB、地址译码和存储总线包装在 `../soc/`。指定 Cortex-M0 包完整复制到 `../core/m0_designstart/`，文件内容与许可保持原样。

## DMA 取舍

六通道独立配置共享执行器。保留内存复制、完整MEMORY→FIR→MEMORY、链式、burst并行读写及完成/错误中断；取消循环、主动停止、块级抢占、旧单向FIR和UART DMA端点。直接配置和描述符都进入相同payload流水；每个描述符执行完再轮询通道。计数器移到公共执行接口，可独立测量纯DMA带宽。详见[DMA v4](dma/README.md)。

当前六通道、16-beat最大burst；原32位bank为64 bytes，宽口每bank为16×数据字节数，不把固定实现包装成任意可配置 DMA。未新增二维搬运、虚拟通道、跨通道触发或复杂事务重排。

## 验证与下一步

根目录 `make ci` 提供49项RTL（27模块、5无CPU集成、17真实M0+C）及33项主机检查。宽口新增两种位宽的连续RAM读写、真实M0复制、六通道链式、4 KiB拆分、错误收尾、随机背压和窄口回退测试；板级copy命令还检查不复位连续两次执行。

`make performance-timing` 完成CPU72/Data112.5 MHz整机布线检查；`make performance-bram`生成bit。当前三路128位结果及DMA/FIR独立指标见[82抽头版本](../../tools/verify/reports/fir-order82/README.md)。
跨时钟连接见 [soc/README.md](soc/README.md)。DMA/FIR 的通用计数事件先寄存，统计晚一拍可见；任务完成后读回统计，分别使用 CPU 与数据域频率换算时间。DMA/FIR 计数器关闭并移除源文件的组合也单独检查。

三路/四路可配置长度对称FIR核已在parallel目录实现并通过独立数值测试，正式SoC已选三路核，外部FIR宽流接口尚未接入。核稳态吞吐、标量接口吞吐、BRAM 搬运后的整机吞吐分别测量：当前核为3 samples/cycle、12拍，标量接口上限为 1 sample/cycle，提频提高的是每秒样本数。
