# 应用寄存器与 AXI 访问

地址为 `0x40020000`，中断使用M0的IRQ11。`AxiRegisterBus` 负责AXI时序，`AppRegisters` 负责寄存器和命令；两者不存第二份FIR系数。样本走独立流接口，配置总线不承担实时采样搬运。

AXI接口沿用本工程的精简信号集合，没有ID和WSTRB。仅支持32-bit对齐、长度1拍的FIXED/INCR访问。AW和W独立握手，返回R/B在等待期间保持。无效读burst按声明长度返回SLVERR，最后一拍标记LAST；无效写burst收完声明长度或WLAST后报错，不执行寄存器命令。未定义寄存器、只读地址写入、运行时修改系数等请求返回SLVERR，不阻塞CPU等待。

## 偏移表

以下偏移均相对基址。RO只读，RW读写，WO写命令；WO读回0。

| 偏移 | 名称 | 类型 | 含义 |
| --- | --- | --- | --- |
| 0x00 | Id | RO | `0x41505031`，ASCII APP1 |
| 0x04 | Version | RO | `0x00010000` |
| 0x08 | Control | RW | bit0 Run，bit1 TestMode软件注入；其余位写0 |
| 0x0c | Status | RO | bit0配置完成，1整体忙，2 FIR配置错误，3 ADC错误，4网络配置已生效，5软件组等待接收 |
| 0x10 | Channel | RW | 通道0～7，选择后续配置/清历史的通道 |
| 0x14 | ChannelConfig | RW | bit0启用，bits12:8为10A/10B/20/40/2段选择；短通道不能选择40/2 |
| 0x18 | CoeffAddress | RW | `(Segment << 6) \| Index`；Segment0～4，Index小于各段tap数 |
| 0x1c | CoeffData | WO | 写入低16-bit系数，Q1.15；高16-bit必须0 |
| 0x20 | Command | WO | 1清选中通道历史，2清错误状态，4提交网络配置；不能同时置多个命令位 |
| 0x24 | IrqStatus | RW/W1C | bit0结果到达，bit1配置/ADC/无效写请求错误；写1清除 |
| 0x28 | IrqEnable | RW | 对应两项中断使能 |
| 0x2c | Period | RO | 360个SoC周期/组 |
| 0x30 | LastFrame | RO | 最近一组进入发送FIFO的原采样序号 |
| 0x34 | LastFlags | RO | bits7:0通道位图，bits15:8饱和位图 |
| 0x38 | Accepted | RO | 保留，读0 |
| 0x3c | Produced | RO | 保留，读0 |
| 0x40 | RunCycles | RO | 保留，读0 |
| 0x44 | Sent | RO | 实际发送完成的FIR1+LOG1总包数，功能性序号，清错误状态时不归零 |
| 0x48 | Port | RW | 源/目的UDP端口，1～65535 |
| 0x4c / 0x50 | SourceIp / DestinationIp | RW | IPv4地址，例如`0xc0a80004` |
| 0x54 / 0x58 | SourceMacLow / High | RW | MAC低32-bit、高16-bit |
| 0x5c / 0x60 | DestinationMacLow / High | RW | 目的MAC低32-bit、高16-bit |
| 0x64 | ClockHz | RO | 72000000，当前SoC时钟配置 |
| 0x68 | AdcError | RO | bit0无法及时保存，1 BUSY超时，2 FRSTDATA错误 |
| 0x6c | TestFrame | RW | 软件注入的组号 |
| 0x70～0x8c | TestData[0..7] | RW | 软件输入低16-bit，高16-bit写0，步长4 |
| 0x90～0xac | ResultData[0..7] | RO | 最近一组结果，16-bit符号扩展至32-bit，步长4 |
| 0xb0 | TestCommit | WO | 写1提交已准备的八路数据 |
| 0xb4 | WaitCycles | RO | 保留，读0 |

通道组合合法且所需系数已写完后才能启动。软件先写Run=0，等待Busy=0，再修改通道、系数和网络地址。更新系数保持历史；改变段组合自动清该通道历史，另有显式清历史命令。地址修改先保存在SoC端，发Command=4并收到网口域确认后才能Run=1；未提交地址时禁止启动。

网络地址、系数和历史的修改只在整个通路停止并排空后进行。选择器Channel/CoeffAddress本身没有计算副作用，可提前选择。软件组的8个数据和序号准备好后写TestCommit；只有Run=1、TestMode=1且没有前组等待时才接受。提交后至实际握手前，禁止覆盖这组数据。

结果寄存器是最近结果的快照，CPU连续读取多个字时可能跨过下一个采样组；需要一致快照时先停机并排空再读。全速数据从UDP输出，不要求CPU逐组中断或读8个寄存器。当前Acquisition程序不使能逐组结果中断；ApplicationTest程序使能IRQ11验证中断处理。

DMA与采集性能统计已从功能版移除，旧统计地址固定读零；LastFrame、结果、中断、FIFO和Sent继续正常工作。清错误命令不清FIFO或历史。Sent表示发送逻辑已完成帧，不保证电脑已收到，也不包括丢失确认或重传机制。

测试包括AW/W不同时间到达、返回等待保持、无效长度/对齐、256拍错误读的完整收尾，以及运行中配置拒绝、停机修改、清历史、单播地址提交和软件输入。

网口日志寄存器位于同一窗口的0x100～0x10c，由ApplicationStream转给独立NetConsole。详见[network/README.md](../network/README.md)。普通FIR结果快照和IRQ只由FIR结果更新，日志不会覆盖它们。

网口命令接收位于同一AXI窗口的0x140～0x14c，由独立NetCommand处理；状态、字节索引、数据与确认四个寄存器见[ControlProtocol.md](../../../tools/application/ControlProtocol.md)。命令通过校验和及FCS后经异步FIFO进入CPU本地域RAM，M0读取和执行后确认。命令不直接绕过C程序操作FIR。
