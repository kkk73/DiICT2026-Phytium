# 功能版裸机软件

M0固件和应用驱动单独构建，不依赖性能版镜像。`make application-firmware` 生成并检查13个ELF镜像：Base、Uart、Dma、Irq、Base72、Acquisition、ApplicationTest。另有Boot、AcquisitionApp、BootTestApp三个ELF；另有SdBoot、SdAcquisitionApp及本次ConsoleApp；默认板级使用SdBoot启动程序，从SD读取应用。BootAcquisition保留作ROM对照。输出位于 `workspace/application/firmware/`。

| 程序 | 作用 |
| --- | --- |
| `console/Main.c` | 网口双向命令、FIR配置/读回、SRAM/DMA/FIR自检，上电等待START |
| `base/Main.c` | SRAM检查、UART和观察邮箱；Base72适配72 MHz UART分频 |
| `uart/Main.c` | UART逐字节发送检查 |
| `dma/Main.c` | 六通道内存/UART DMA、链式/循环及拒绝旧FIR/DDR配置 |
| `irq/Main.c` | DMA完成中断 |
| `acquisition/Main.c` | 实际采集程序：配置八路FIR、网络地址，清历史，再启动ADC |
| 同文件，`APPLICATION_SELF_TEST` | 软件注入16组八路数据，检查FIR结果、IRQ11和发送完成序号；生成ApplicationTest镜像 |

`drivers/AppDriver.h/.c` 集中维护 `0x40020000` 的偏移和访问函数。`AppLoadChannel` 在停机排空时写组合及各段系数，`AppSetNetwork` 提交目的IP/MAC和UDP端口，`AppInject` 提交一组软件测试数据。配置后的首次启动由写 `AppControl` 完成。完整寄存器表见 [control/README.md](../../src/application/control/README.md)。

采集程序启动时打印 `APP1 CPU=72000000 ADC=8x200000 FIR=82/40 UDP=8080`。前四路选择82 taps、后四路40 taps，系数分别为 `floor(32768/82)=399`、`floor(32768/40)=819`，构成简单均值低通。定点系数总和略小于1，所以直流幅度略有衰减；这只是可直接运行的演示配置，替换系数不需改FIR RTL。

CPU单独复位时外设可能仍在运行。程序会先停止旧任务、等待发送完成、清状态，再写配置并显式清历史。物理帧序号不会因CPU重启清零。旧Capture程序仍只输出版本与采集；新的ConsoleApp通过UDP8081接收文本命令，使用LOG1应答，完整命令表见[裸机控制](console/README.md)。不使用初赛square/start命令。

均值系数在编译期计算，避免调用不适配M0的除法运行库；固件构建检查最终ELF只含Thumb ARMv6-M代码。

程序存储16 KiB（SD版4 KiB启动区只读、12 KiB应用区可写），SRAM16 KiB，末尾16 bytes留给CPU观察邮箱。当前没有Zephyr。DMA驱动仍要求版本 `0x00030000`，六通道只处理内存/UART；ADC数据不经过该DMA。

```bash
make application-system
python3 tools/application/ReceiveSamples.py --frames 1000 --output Samples.csv
```

系统测试运行真实指定M0及编译后的C固件。Acquisition测试从ADC模型自动采样、通过FIR和UDP完整检查；ApplicationTest验证软件配置、注入、中断和排空。当前SD版CPU/SoC为72 MHz，已通过完整布局布线检查；用户另行确认SD启动、波形与网口文字正常，详见app-sd-boot报告。

App固件不再依赖性能计数器。ApplicationTest用软件IRQ回调的完成标记等待每组结果，并检查LastFrame及结果；采集程序启动信息带 `PERF=off`。旧统计地址仍可读，但固定为0，新驱动不再提供相应字段。


网口日志与Bootloader见[boot/README.md](boot/README.md)。默认板级镜像为SdBoot-word.mem，自动采集卡为BootSd.img，交互控制卡为ControlSd.img；BootAcquisition-word.mem保留作ROM启动对照；Acquisition仍保留作不带Boot的前仿对照。NetConsole是可供M0写入的MMIO外设，日志共用UDP8080，不需要另接串口线。新增ConsoleApp通过网口配置和测试，使用本次带RX硬件的bit及ControlSd.img。ControlSd.img默认Control0，Capture1，Test2；BootSd.img保留旧Capture/Test两个槽，便于原SD回归。

App硬件已改为共享同步样本缓冲和系数预取，软件接口和ControlSd.img保持兼容；注入样本仍须等待AppStatus[5]清零。新bit见[app-fir-small](../../tools/verify/reports/app-fir-small/README.md)。
