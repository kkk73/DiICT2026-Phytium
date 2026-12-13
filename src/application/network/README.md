# UDP收发与跨时钟连接

这一版由 FPGA 主动发送 IPv4 UDP，固定千兆 RGMII。每个采样组一个包，所有多字节字段按网络字节序排列。新增UDP8081文本接收；不实现ARP、DHCP、MDIO或10/100 Mbps切换；电脑可使用广播接收，单播时由 M0 显式配置电脑IP和MAC。

## 模块

- `FrameFifo`：16组、每组176-bit，保存32-bit序号、8-bit通道掩码、8-bit饱和掩码及8×16-bit结果。写侧SoC时钟、读侧125 MHz；Gray指针通过两级同步器，只允许整组读写。两侧复位一起断言，再分别同步释放。数据存储不复位。
- `NetworkConfig`：源端保存176-bit地址配置，翻转请求；目标同步请求后一次锁存，返回确认。软件必须停机、发完旧包后才可提交，不能在同一个包中混用新旧地址。
- `UdpTransmitter`：依次发送前导码、Ethernet/IPv4/UDP头、FIR1数据、Ethernet CRC32，最后等待至少12字节的IFG。IPv4头校验和计算完整；IPv4 UDP校验和字段为0。帧和配置在接收时保存，整个包连续发出。
- `RgmiiTransmitter`：每个125 MHz时钟发送一个字节，上升沿低4位、下降沿高4位；TX_CTL两个沿均为有效标记。Vivado使用ODDR，前仿使用双沿行为模型。转发时钟独立于数据相位设置，需结合本板PHY确认。

## 数据格式

| UDP载荷偏移 | 长度 | 内容 |
| --- | ---: | --- |
| 0 | 4 | ASCII `FIR1` |
| 4 | 4 | 原采样组序号，uint32 |
| 8 | 1 | 启用通道位图，bit0对应通道0 |
| 9 | 1 | 各通道16-bit饱和标志 |
| 10 | 2 | 保留，0 |
| 12 | 16 | 通道0～7，int16，最高字节在前 |

固定28-byte载荷，UDP长度36，IPv4总长度56。Ethernet从目的MAC到载荷共70 bytes，加FCS4、前导码/SFD8为82字节，另有12字节时间的IFG。每秒200000组时占用 `(82+12)×8×200000 = 150.4 Mbit/s`；这是协议字节的计算值，不是板测吞吐。有效16-bit样本共25.6 Mbit/s。

默认FPGA MAC `00:11:22:33:44:55`、IP `192.168.0.4`，目的MAC广播、目的IP `192.168.0.255`，两端UDP端口8080。单播更改由CPU寄存器完成。电脑网卡需使用相应网段；启动初期PHY尚未建立连接时的包可能丢失。当前没有链路状态回读或重传。

```bash
python3 tools/application/ReceiveSamples.py --frames 1000 --output Samples.csv
```

程序将启用通道逐行写成 `Frame,Channel,Sample,Saturated`，并统计序号跳过的组数。它检查重复、乱序、标志和载荷长度。大量小包对电脑处理速度也有要求；长时间抓取仍需板测。

## 验证

FIFO测试验证4000组，使用两种互换快慢的时钟比例，覆盖填满、回绕、随机等待、顺序，以及带未读组时两侧一起复位后的恢复。UDP测试抓取完整GMII字节；独立Python检查长度、IPv4校验和、zlib CRC32及载荷，集成测试再逐组比较完整卷积模型的结果。RGMII测试检查256种字节在两沿的对应关系。网络配置切换由集成测试验证，地址改为指定单播后再检查每个包。

跨域物理检查见 `tools/fpga/application/StreamTiming.tcl`。Gray数据使用最大传播时间和位间偏差检查；稳定配置依靠请求/确认。结构报告可能提示多位同步或RAM读数据，需要按这些机制复核，不能单凭报告标题认定已通过板级CDC验证。

## M0网口文字输出

`NetConsole`是M0的MMIO发送外设，基址`0x40020100`，与采集配置共用AXI地址窗口。它保存最多16个文字字节；换行、满16字节或Flush将其提交为一条LOG1。CPU轮询Ready后再写，不覆盖还在等待发送的文字。寄存器定义与驱动见`software/application/drivers/NetConsole.h/.c`。

| 绝对地址 | 访问 | 内容 |
| --- | --- | --- |
| 0x40020100 | RO | bit0可写，bit1有待发包，bits12:8已缓存文字字节数 |
| 0x40020104 | WO，读0 | 写低8-bit文字，其他位必须0 |
| 0x40020108 | WO，读0 | 写1提交未满的文字；空包不发送 |
| 0x4002010c | RO | 已被发送FIFO接收的日志包序号，下个包使用此序号 |

只支持32-bit对齐访问。忙时写、非法字节高位和非法Flush值返回SLVERR。`NetConsoleWrite()`会轮询并提交，但函数返回不表示UDP已到电脑；发送完成由原有排空判断追踪。日志不产生独立IRQ。

`ApplicationStream`按包轮流接收FIR结果和日志，等待FIFO时保持所选来源。仍使用原16组、176-bit异步FIFO，没有再加一套跨域队列。内部通道位图0标记日志；有效FIR采样组至少启用一路，所以两者可区分。`UdpTransmitter`将该标记转成LOG1包，正常FIR1包不变。下游发送完成序号现在包含两种包，以保证停机真正排空；它不再等于FIR结果组数。

LOG1载荷也是28 bytes：0～3为ASCII LOG1，4～7为big-endian日志序号，8为文字长度1～16，9～11为0，12～27为文字并补0。源/目的IP、MAC、UDP端口与FIR1相同。日志和FIR采样组使用各自的序号，接收端必须分别统计。

`ReceiveSamples.py`会把LOG1文字输出到终端stderr，把FIR1继续写入CSV。命令格式见`tools/application/ControlProtocol.md`，同一个socket分出波形和文字面板即可。新增网口命令输入见下节；不是远程Shell。

## 命令接收

`RgmiiReceiver`封装固定16 tap IDELAY、200 MHz IDELAYCTRL和IDDR，输出RX有效、错误和字节。校准完成后同步释放RX复位。此RX配置参考本板demo，实际命令接收尚待上板；TX仍保持已验证的0度转发时钟。

`UdpReceiver`只收本机/广播IPv4、UDP8081，检查FCS、IP校验和、UDP长度及校验和，拒绝分片、IP选项和过长内容。伪头在逐字节收头时累加，帧末只折叠进位，避免把多个加法器串进125 MHz关键路径。

`NetCommand`先写RX域RAM，整帧通过后再用9-bit异步FIFO复制到CPU域RAM，收到最后字节才置Ready。CPU确认前不收下一条；繁忙时整包丢弃，由主机重试，不覆盖当前命令。CPU访问0x40020140～0x4002014c，无独立中断，每1 ms轮询。寄存器、请求封装与命令见[控制协议](../../../tools/application/ControlProtocol.md)。
