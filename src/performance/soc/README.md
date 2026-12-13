# 性能版跨时钟连接

CPU、AHB-to-AXI、程序 ROM 和 SRAM 使用 CPU 时钟。DMA、FIR、数据 crossbar 和 UART 使用数据时钟。CPU保持72 MHz，数据域频率由MemoryConfig.json设置，实际达频以布线报告为准。

| 文件 | 做什么 |
| --- | --- |
| `WideTypes.sv` | 64/128位DMA请求与响应结构；64位构建的高半数据由综合裁除 |
| `WideMemoryBus.sv` | 原32位CPU/总线与DMA宽口共同访问数据BRAM，读写分别仲裁 |
| `WideDataMemory.sv` | 16 KiB宽字BRAM，按Size/地址写字节、窄读右对齐、持续每拍一字 |
| `AxiDataMemory.sv` | 数据域的双端口BRAM，独立读写，读突发连续每拍返回一个 32-bit 字 |
| `AxiTypes.sv` | 将现有无 ID、无 WSTRB 的 AXI 子集按主端请求、从端响应整理成两个结构体，不改变协议 |
| `AxiBus.sv` | 为自研 `AxiCrossbar` 提供结构体连接，不添加存储或流水 |
| `CpuMemoryBus.sv` | 保存 CPU 本地 ROM/SRAM 和访问仲裁，CPU 访问外设、DMA 访问本地存储分别通过一个 AXI CDC |
| `AxiAsyncBridge.sv` | 用五个独立异步 FIFO 传递 AW、W、B、AR、R，保持每个通道的顺序和背压 |
| `AsyncFifo.sv` | 8 项 LUTRAM 加一个接收域输出寄存器；通过已寄存 Gray 指针交换可读、可写位置 |

`SocSystem.SplitClock=0` 保留单时钟连接；`SplitClock=1` 将 CPU 放到本地总线，数据 crossbar 的 ROM/SRAM 地址窗统一转发回本地总线。原有地址、字节访问、burst、错误响应和中断号保持不变。没有为 CPU 的每次取指增加跨域往返。

DMA↔FIR 的样本和清历史握手都留在数据域。UART供CPU访问；性能版DMA不再支持UART端点。数据 BRAM 与 DMA/FIR 同域，不经过 MIG 或 DDR AXI Clock Converter。

## FIFO 和复位

发送端只写空闲位置，随后更新寄存的 Gray 指针。接收端等写指针经过两级同步，再将该位置复制到本域输出寄存器；复制后即可释放原 RAM 位置。输出阻塞时数据保持，接收输出的同拍可以预取下一项，连续传输可达到每个接收时钟一项。

两端由同一个全局复位同时断言，再分别同步释放。全局复位丢弃所有未完成任务；CPU 单独重启不清空跨域队列，已经被接受的事务继续完成。中断先在来源域寄存，再通过 CPU 域两级同步；各中断为独立电平，不将它们当作需要一起取值的数据总线。

`ClockTiming.tcl` 对 CPU/Data 跨域路径设置传播时间要求，并分别检查 20 组 Gray 总线。没有使用全局 false path 或时钟分组来隐藏这些连接。板级各域复位分别等待 PLL 锁定并同步释放。

## 地址检查与计数

高速 crossbar 启用 `FastAddressCheck`：合法传输不能跨 4 KiB，因而可用 13-bit 加法计算页内末字节，最高位表示跨页。仍检查对齐、允许的位宽与 burst、地址译码和溢出，减少完整 32-bit 末地址计算到 READY 的组合路径。共用 crossbar 的默认参数保留原算法，App 不启用该选择。

DMA 四个通用计数器先寄存事件和清零请求，再更新计数。统计晚一拍可见，清零与同拍事件的优先顺序保留；不改变 DMA 功能状态机或 FIR 数据流水。专用流水计数仍按数据域时钟计数。任务完成后读回统计，CPU SysTick 周期和 DMA/FIR 周期分别换算时间。

独立 CDC 测试覆盖四种时钟比例、五通道随机背压、队列非空时全局复位及 96 拍连续输出。`CrossbarFast` 用 6291456 组页内地址、长度、位宽和 burst 与独立 64-bit 模型比较。无 CPU 集成测试与真实 M0+C 测试分别覆盖两种时钟连接；CPU 重启测试在外设读已经握手、响应尚未完成时触发重启。

复现入口为 `make ci`、`make performance-timing`。`make performance-bram` 在实现及检查通过后生成 bit；本轮是否生成、烧录及最终时序见工程验证报告。

## 数据 BRAM

当前顶层使用`WideDataMemory`，默认128位，另支持64位。宽字存储按字节写使能，保持16 KiB容量并综合为4个BRAM tile；宽度增加不会复制容量。读口为同步RAM加输出缓冲，支持连续每拍返回一字，写口独立推进。32位访问由`WideMemoryBus`放到对应lane，Size和地址选择字节，窄读右对齐。`AxiDataMemory`保留为32位历史参考及测试。

读和写可以同时访问不同地址。软件应保证搬运源、目的不重叠；同一拍对同一地址读写的值不作为功能保证。支持对齐的字节、半字、整字、FIXED/INCR burst；无 WSTRB 的既有接口通过 Size/地址确定写入字节，窄读返回右对齐数据。错误事务返回 SLVERR/DECERR，并完成对应长度的响应。

全局复位清除事务控制，不清空整片数据 BRAM；C 程序初始化本次使用的位置。数据区默认16 KiB，容量由 `tools/performance/MemoryConfig.json` 同时传给 FPGA 参数及板级 C 程序。
