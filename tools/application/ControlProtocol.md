# App UDP控制协议2

板端保留FIR1/LOG1的28-byte UDP8080格式，新增UDP8081文本输入。App默认不采样，先等电脑完成配置再START。现有硬件没有ARP，客户端默认向广播192.168.0.255:8081发送，板端接收后仍向既定广播8080回LOG1，不根据请求来源自动改变目的地址。

## 一次请求

```text
电脑 -> FPGA UDP8081: @1 *IDN?\n
FPGA -> 电脑 UDP8080/LOG1拼接: @1 OK DIICT,APP1,XC7A100T,2.0\n
电脑 -> FPGA UDP8081: @2 ACQ:START\n
FPGA -> 电脑 UDP8080/LOG1拼接: @2 OK \n
```

`\n`表示一个实际LF字节。允许末尾CRLF，也允许没有行尾。每个数据报只含一条ASCII可打印文本，总长度包含请求号、空格和行尾在内，最多192 bytes。禁止行内控制字符、多个命令、分号串联、小数和二进制块。命令名不区分大小写，不实现SCPI的任意长短形式或相对路径缩写。参数为十进制int32，系数另限int16。

回复为`@id OK [data]`或`@id ERR code,"message"`。必须按LF收完整行并匹配id，不能把READY提示、别的请求或FIR1当作应答。`TEST:FIR?`的`OK FAIL,...`是一次完成但未通过的测试，也要显示失败。错误的整帧校验不会产生软件应答。

## 请求号、丢包和重发

- 单个控制端串行发送，请求号1～2147483647，严格递增，收到本条完整应答才发下一条。
- 同一个最近请求号、相同命令文字重发，返回缓存的应答，不再执行。只保存最近一条，不是无限历史。文字大小写/空格改变也不算完全相同。
- 最近号配不同文字，或小于最近号，返回ERR 1001，不执行。不能拿新请求号盲目重试COMMIT/START等写操作。
- 开启新客户端先发送特殊只读请求`@0 SYST:SEQ?`，得到`@0 OK last`，下一条使用last+1。这个查询不改队列和最近请求缓存。
- 客户端默认每条等2秒、同内容最多发3次。超时只表示不知道是否已执行，先用原号原内容重试，再查状态。示例客户端会保留未解决的命令，不允许改发另一条。
- 全局RESET/KEY1重启会丢失C缓存与配置，必须开始新会话、清LOG1拼接状态、重新查序号和配置。不能把跨CPU重启的重复请求看作有持久执行保护。
- RX邮箱忙时丢整条新请求，不覆盖处理中内容。M0处理完并缓存应答后才释放邮箱；应答仍可能在网络中丢失。单控制端规则也避免了不同电脑相互抢占请求号。

`ControlClient.py`提供可运行示例。独立使用时关闭占用8080的GUI；GUI集成时复用一个socket和LOG1解析器。命令应答、日常日志、波形数据分别分派，不能为等应答暂停收波形。

## 硬件接收做了什么

RGMII两沿经IDDR重组成GMII字节，固定16 tap的IDELAY使用200 MHz校准时钟，稳定后继续复位315 ns再启动校准（厂商要求至少50 ns）。值来自本板参考工程，是首次接收命令上板配置，尚需实物确认；不能用发送已成功来证明接收相位也正确。

`UdpReceiver`检查Ethernet目的MAC、IPv4 IHL=5、版本、头校验和、TTL、目的IP、无分片、UDP端口/长度/校验和和帧FCS。只收静态本机或广播，1～192字节载荷，不支持VLAN、IP选项、ARP、TCP、DHCP或10/100模式。IPv4 UDP校验和为0时按RFC768允许，非0则检查含伪头的完整校验和。

通过全部检查才发布接收RAM。随后经16项9-bit异步FIFO复制到CPU本地域RAM，最后一个字节跨域到达才置Ready。CPU确认前不接受下一条。没有直接把多位RX数据逐位同步给CPU。

| MMIO地址 | 作用 |
| --- | --- |
| 0x40020140 RO | bit0 Ready；bits15:8命令长度。未Ready时长度0 |
| 0x40020144 RW | 字节索引，0～191 |
| 0x40020148 RO | Ready且索引有效时返回低8-bit字节，否则0 |
| 0x4002014c WO | Ready时写1释放，非法写返回SLVERR |

输入源地址未做身份认证，错误队列和重复请求机制也不防恶意操作。当前用于独立实验网络，未实现认证、加密、持久化操作记录或工业安全认证。

## 配置与验证

完整命令和操作示例见[裸机程序](../../software/application/console/README.md)。配置流程固定为STOP→BEGIN→写组合/系数→COMMIT→读软件配置→可选FIR自检→清历史→START。不能在采样期间逐个覆盖系数。

三级验证分别检查双沿接收和坏包/邮箱/跨时钟；无CPU时的RX到AXI读回；真实M0执行Boot/SD、配置、相同请求重发、FIR/DMA/SRAM自检、启停和错误队列。TX捕获再用独立Python检查IP校验和和FCS。实际Windows收命令、ADC模拟精度和长期运行仍需上板测。

设计参考：[SCPI 1999规范](https://www.ivifoundation.org/downloads/SCPI/scpi-99.pdf)、[RFC768 UDP](https://datatracker.ietf.org/doc/html/rfc768)、[AMD UG471 SelectIO](https://docs.amd.com/v/u/en-US/ug471_7Series_SelectIO)、[AMD IDELAYCTRL](https://docs.amd.com/r/2025.2-English/ug953-vivado-7series-libraries/IDELAYCTRL)。这里只采用常见命令结构，不宣称实现完整规范。
