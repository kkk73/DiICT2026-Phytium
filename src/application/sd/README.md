# SD SPI外设

`SdSpi`让App的M0逐字节访问板载microSD卡。只增加一个SPI字节收发器；SD命令、初始化、CRC和启动镜像检查由C启动程序负责。性能版不编译本目录。

| 地址 | 名称 | 含义 |
| --- | --- | --- |
| 0x40020120 | Control | bit0为CSN；bits15:8为半周期分频值D；其余位必须为0 |
| 0x40020124 | Data | 写低8位开始传输；读回最近收到的8位 |
| 0x40020128 | Status | bit0为Busy，只读 |

使用SPI mode 0：空闲时CLK为0，最高位先发，上升沿采样，下降沿换位，每字节8个时钟。频率为`72 MHz / (2 × (D + 1))`；启动程序初始化取D=179，即200 kHz，读数据取D=8，即4 MHz。MISO经过两级同步；本版驱动只使用这两档，不把任意分频值都作为已验证的工作频率。

Busy时禁止改Control或再次写Data，错误访问返回SLVERR。每次传输结束保持CS不变，允许连续命令和数据；软件负责拉高CS及补充空闲时钟。系统RESET会终止传输并释放CS，KEY1不复位SPI，启动程序会先等待前一个字节结束再初始化卡。

`AxiRegisterBus`处理AXI握手，`ApplicationStream`把0x120～0x128偏移接到本模块。板顶实际端口为SdClk/U7、SdCsN/Y8、SdMosi/AA8、SdMiso/Y9，全部LVCMOS33；`SdPins.xdc`设置管脚，`CheckSdPins.tcl`核对布线结果。

控制器本身可以传送任意字节。正式启动驱动只有初始化和CMD17读取，不提供写卡函数。它没有复用用户demo里的自动写卡逻辑。

验证入口：`python3 tools/Application.py test --case SdSpi`。完整M0读卡启动见[启动说明](../../../software/application/boot/README.md)。
