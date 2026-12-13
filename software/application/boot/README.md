# App Bootloader

默认App FPGA从SD卡加载应用；原ROM校验启动保留作对照。两者共用`BootVectors.S`，不修改指定M0内部RTL。性能版不使用这套SD流程。

## SD启动

`SdBootMain.c`运行在0x0000的受保护启动区。先停止旧采集、排空已接收任务，再调用`SdCard.c`初始化卡，读取目录和默认应用，校验后写入0x1000开始的程序BRAM。设置应用向量位置、初始MSP和Thumb入口后，跳转到应用`Startup.S`；应用自行复制.data、清零.bss、配置外设和开中断。

`SdCard.c`通过[SD SPI外设](../../../src/application/sd/README.md)传输字节。初始化使用200 kHz，CMD0/CMD8检查回应，CMD55/ACMD41等待就绪，CMD58确认OCR和块寻址，再切4 MHz读取CMD17。命令回应、初始化循环和数据令牌等待均有次数限制；每个512-byte块检查CRC16-CCITT（0x1021，初值0），目录和应用检查CRC32（与Python zlib一致）。无卡或错误时不执行应用。

卡格式不使用FAT或分区表。`tools/application/PackSd.py`生成普通.img文件，由Etcher写卡；它不负责直接写磁盘。最多保存4个应用，通过目录中的默认编号选取一个执行。本版不含硬件按键选槽、自动回退或运行时切换。

## 程序与数据存储

物理程序BRAM仍为16 KiB，SRAM仍为16 KiB。

| 地址 | 用途 |
| --- | --- |
| 0x0000～0x0eff | Boot向量、代码及常量，最大3840 bytes，AXI不可写 |
| 0x0f00～0x0fff | SD版保留；ROM版放APP2清单，AXI不可写 |
| 0x1000～0x3fff | 应用向量和代码，最大12 KiB，SD版由启动程序写入 |
| 0x20000000～0x20003fef | 应用数据、堆栈；Boot读卡使用512-byte栈缓冲 |
| 0x20003ff0 | 状态邮箱：SD正在启动0x53444200；失败0x53444500 + 错误编号；应用启动后使用原APP状态 |
| 0x20003ff4 | 异常转发的应用向量基址，成功后0x1000 |
| 0x20003ff8 | SD所选应用编号；检查目录前为0xffffffff |
| 0x20003ffc | SD装载成功标记0x53444231，启动入口先清零 |

FPGA bit只初始化Boot，不预装SD应用。因此卡缺失时，不能靠旧ROM中的应用继续启动。KEY1只复位CPU，SPI可能还在传输；驱动先等字节结束，再释放CS并重新初始化卡。RESET重启全系统。程序BRAM不会被复位清空，但每次跳转前都要重新读卡并检查当前镜像。

## SDM1镜像布局

扇区为512 bytes。目录在LBA0，所有uint32均为little-endian：

| 字节偏移 | 内容 |
| --- | --- |
| 0 | ASCII `SDM1` |
| 4 | 版本1 |
| 8 | 应用数量1～4 |
| 12 | 默认应用编号0～数量减1 |
| 16 | 整个目录扇区CRC32；计算时将本字段置0 |
| 20～31 | 保留0 |
| 32+i×32 | 第i个32-byte应用记录 |

每项由16-byte ASCII名称、StartLBA、应用实际字节数、LoadAddress、应用CRC32组成。第i槽起始LBA固定为`1+256×i`，每槽预留256扇区即128 KiB，未使用部分填0xff。当前LoadAddress固定0x1000，应用字节数192～12288；槽预留容量不代表可执行空间。CRC32只计算实际应用字节。

目录头和默认槽、长度及地址均验证通过后，才能写应用区。最终SP必须在0x20000008～0x20003ff0且8-byte对齐；Reset入口必须为Thumb地址，落在当前应用向量表之后及镜像长度以内。CRC不提供签名认证。

默认卡包含Capture和Test两个独立应用，镜像262656 bytes。更换默认程序或重新编译应用后只需重写卡；改Boot或RTL才需要重做bit。写卡、烧录及错误编号详见[首次SD测试说明](../../../tools/verify/reports/app-sd-boot/README.md)。

## 中断与原ROM模式

指定M0没有VTOR。`BootException`从IPSR取得向量号，读取0x20003ff4所指的应用向量并跳转，保留EXC_RETURN。IRQ11、SysTick均由应用处理。真实M0前仿验证了ROM和SD应用的IRQ，以及采集应用的SysTick。

`DIICT_APPLICATION_BOOT=rom make application-bit`选择原只读程序存储器和BootAcquisition合并镜像。该模式0xf00保存APP2标识、长度、CRC32和版本，BootMain检查后运行ROM内应用；CRC错误写0x424f4f45并停止。历史结果在app-console-boot目录保留，旧bit已清理；需要ROM模式时按此命令重建并明确指定生成的bit路径。

当前没有Zephyr。后续仍需BSP、时钟/中断和异常入口适配，且要按镜像大小扩充当前12 KiB应用空间；不能直接把Zephyr镜像装到本版卡槽并假定能启动。

## 复现

```bash
make application-firmware
python3 tools/Application.py test --case SdSpi
python3 tools/Application.py test --case AppProgramMemory
python3 tools/Application.py test --case CpuSdBoot
python3 tools/Application.py test --case CpuSdSlot
python3 tools/Application.py test --case CpuSdRestart
make application-ci
make application-bit
```

测试卡模型会拒绝写卡命令。其余系统用例检查无卡、OCR不符、数据令牌错误、传输CRC16、目录CRC32、应用CRC32、非法长度、应用读失败、Thumb入口错误和数据等待超时；出错时检查没有执行应用或启动新采集。用户另外确认了实物SD启动后的持续波形及LOG1文字，见app-sd-boot/BoardTest.json；失败场景与KEY1重新装载仍以前仿证据为准。

## 交互控制应用

本次ControlSd.img默认运行ConsoleApp（槽0），另外保存自动采集Capture（槽1）和原软件测试Test（槽2）。启动程序与SDM1格式不变；新应用约7 KiB，仍在原12 KiB应用区内。控制版需要新RX硬件bit，启动后等待ACQ:START。下载文件与步骤见[app-control](../../../tools/verify/reports/app-control/README.md)，命令见[console/README.md](../console/README.md)。旧BootSd.img仍用于原Capture/Test两槽回归，不与ControlSd.img混写。
