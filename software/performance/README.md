# 性能版 Cortex-M0 固件

本目录是独立的新固件源码，不从归档目录编译。`startup/`、`linker/`、`include/` 和 `drivers/` 保留可用裸机结构；C API 名称继续兼容已有调用方式。

| 程序 | 验证内容 |
| --- | --- |
| `smoke/` | CPU 启动、程序存储、SRAM、UART 启动输出 |
| `uart-smoke/` | 自研 UART 驱动和串行发送 |
| `fir-smoke/` | 系数、提交、FIR 输入输出与状态 |
| `dma-smoke/` | 六通道、描述符链、删除功能拒绝；DMA_USE_BRAM版本验证64/128位4096-byte复制 |
| `irq-smoke/` | 完成/错误中断、状态清除及恢复 |
| `board/BoardDemo.c` | 串口配置方波、BRAM→FIR→BRAM、结果/hash 和性能打印 |

`make firmware` 构建前仿程序及 CPU72/配置的数据频率 的板级 BRAM 固件。所有生成文件放在 `workspace/performance/firmware/`，任务完成后由根 `make clean` 删除。

板级程序为 `firmware-board-bram-word.mem`，UART时钟与分频由MemoryConfig.json生成，接近115200 baud；CPU SysTick 使用 72 MHz。启动信息打印固件版本、CPU/FIR 时钟、BRAM 容量和最大样本数。

数据容量集中在 `tools/performance/MemoryConfig.json`，构建脚本同时据此设置 RTL 和生成 `BoardMemory.h`。当前数据BRAM为16 KiB：输入`0x60000000`、输出`0x60002000`，各8 KiB，可存4096个16-bit样本。程序 ROM 和 CPU SRAM 各 16 KiB，另行保留。显式 DDR 固件入口仅用于之前的参考测试，不属于默认构建。

DMA接口为v4（0x00040000），dma_desc_config只接收通道、链首地址和启动配置，不再接收预算、循环次数；删除主动停止及描述符完成数API。六通道配置在运行或排队期间不可修改；驱动先检查RUNNING。描述符支持完整FIR流水，循环和旧标量/UART端点报错。详细接口见[DMA说明](../../src/performance/dma/README.md)，地址和IRQ集中在include/diict_mmio.h。新固件必须配新版硬件。

板级串口指令示例：

```text
square 12000 8 64
filter avg9
start
```

根目录 `make txn-emit` 可打印当前事务的指令；`make compare-csv COMMANDS=... DUT=...` 根据指令生成黄金数据并逐样本对比。烧录、串口实测均需显式执行，不属于前仿 CI。

固件3.1.0支持准确打印0.5 MHz步进的时钟，带宽公式使用完整Hz数值，不把112.5 MHz截断为112 MHz。板上仍可用square命令生成周期方波，超过4096点会拒绝；伪随机周期完整精度检查由无CPU集成Testbench运行。

裸机板级固件为3.2.0，dma_pipe_perf=v4；每次start在任务空闲时清除公共DMA统计，再记录本次运行。硬件详细计数本身按显式清零后累计，纯内存复制、完整FIR都可统计，不再仅限FIR搬运。

当前板级BRAM固件为3.5.0。启动打印`cpu_axi_bits=32 dma_axi_bits=128`，从硬件0x08c读取宽口位数。独立DMA测试命令：

```text
copy 4096
```

复制输入区到输出区，CPU先写确定性32位序列、清目的区，再启动DMA并逐字读回比较。长度最大8192 bytes，须为实际宽字节数的倍数。打印PERF_COPY_HW（执行器活动周期及拍数）、PERF_COPY_PIPE（空拍/背压）和PERF_COPY_RATE（读/写/合计MB/s×100），最后BRAM COPY PASS。CPU准备、读回和UART打印不计入DMA活动周期。此周期包含执行准备/结束，比测试台首AR至末B窗口稍长，不混用两个分母。

`firmware-bandwidth`用同一Cortex-M0程序检查64与128位硬件。板级copy命令另在真实M0系统测试中连续执行两次，检查清零后统计不累加前次任务。原square/filter/start命令继续使用32位FIR搬运接口。

本轮固件打印fir_core_lanes=3、fir_core_latency=12及fir_stream_lanes=1，从FIR只读0x030/0x034读取能力。三路包装支持末组不足三点、跨任务不清历史，以及源暂停时排出真实样本；补零不进入历史和统计。原square/filter/start及copy命令不变，当前bit见fir-order82/performance/，详见[82抽头版本](../../tools/verify/reports/fir-order82/README.md)。

## 选择阶数

`filter avg9`选择9抽头（8阶）；`filter avg 82`选择82抽头（81阶），也允许1～82的其他整数。然后执行`start`或`start quiet`。输出FILTER_INFO包含taps、order和group_delay_samples_x2，后者等于N−1。均值滤波从h[0]开始，减小长度会直接减小群延时。3.5.0固件须配本轮支持长度寄存器的bit；App的ControlSd.img属于另一版，不能用于性能版。
