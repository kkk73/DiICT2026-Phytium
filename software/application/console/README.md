# App裸机控制与测试程序

`ConsoleApp`供接实物ADC后的配置和测试使用，不依赖Zephyr。M0在SD启动后加载它，先配置八通道均值滤波并保持停止，电脑发`ACQ:START`才开始采样。命令通过UDP8081进入，结果和文字通过原UDP8080的LOG1返回；FIR1波形格式不变。旧的Capture程序仍保留，可单独选择自动采集。

## 程序怎样拆分

| 文件 | 做什么 |
| --- | --- |
| Main.c | 启动、1 ms SysTick、读取网口命令邮箱、字符检查、发送应答和每秒准备提示 |
| Instrument.c | 命令分派、请求号、最近一次应答缓存、8条错误队列 |
| CommandText.c | 有长度限制的字符串、int32解析和输出、M0软件无符号除法 |
| FirConfig.c | 当前/待提交配置、通道组合、Q1.15系数、停机排空、提交、清历史和启动 |
| SelfTest.c | 专用SRAM缓冲检查、DMA复制、软件注入与FIR逐点比较 |

没有动态分配、操作系统线程或运行时文件系统。程序、栈和数据仍使用原来的程序BRAM与SRAM。硬件性能计数器仍只在performance版。

## 先跑一次

1. 构建`make application-ci application-bit`，使用本次RX硬件的Application.bit，不能只换旧bit的SD应用。
2. 将`ControlSd.img`用Etcher写入SD卡；这是原始扇区镜像，无FAT。默认Control槽，另有Capture、Test两个程序。不能把.bit写入卡。
3. 电脑设为192.168.0.100/24，千兆直连。先关闭占用UDP8080的旧GUI，再运行：

```bash
python3 tools/application/ControlClient.py
```

输入下列命令，客户端自动添加请求号，并拆LOG1应答：

```text
*IDN?
SYST:VERS?
SYST:STAT?
TEST:RAM?
TEST:DMA?
TEST:FIR? 96
ACQ:START
ACQ:STOP
```

GUI继续显示波形时，应把控制客户端接入GUI已有的8080 socket，不能同时再启动第二个独立接收程序。命令格式见[控制协议](../../../tools/application/ControlProtocol.md)。

## 命令表

大小写不敏感，参数为逗号分隔的十进制整数。这里列的是命令内容，UDP还需请求号；完整封装见[ControlProtocol.md](../../../tools/application/ControlProtocol.md)。

| 命令 | 作用或查询结果 |
| --- | --- |
| `*IDN?` | 返回DIICT、App、器件及固件版本 |
| `SYST:VERS?` | 接口版本、命令长度、时钟、通道数和最大tap数 |
| `SYST:STAT?` | Control,Status,AdcError,配置版本,有无待提交配置,LastFrame,Sent |
| `SYST:ERR?` | 取出最早一条软件错误，空队列为`0,"No error"` |
| `*CLS` | 清软件错误队列，不清ADC故障或历史 |
| `ACQ:START` | 用当前配置启动真实ADC；2.1版先停止排空并清除已有ADC故障，运行正常时重复调用不重启采样；有待提交配置时仍拒绝 |
| `ACQ:STOP` | 停止接新采样，等旧ADC/FIR/发送任务完成 |
| `ADC:STAT?` | 当前ADC错误,最近ADC错误,成功恢复次数；2.1版新增 |
| `ACQ:PER?` | 返回360,72000000；当前采样率固定，不提供设置命令 |
| `CONF:BEGIN` | 停机排空后，将当前配置复制为待提交配置 |
| `CONF:ABORT` | 丢弃待提交的软件配置，不改当前硬件 |
| `CONF:COMMIT` | 检查系数齐全并写入硬件，成功返回新配置版本 |
| `FIR:SEGM ch,mask` | 设置待提交通道组合；mask=0禁用通道。会清掉该通道待提交系数，需重新填写 |
| `FIR:COEF ch,offset,c0,...` | 写1～16个待提交系数，连续下标，范围-32768～32767 |
| `FIR:COEF? ch,offset,count` | 读当前已提交的软件系数，count=1～16；不是硬件系数RAM的直接读回 |
| `FIR:CONF? ch` | 返回通道号,启用,段位图,tap数，读取当前配置 |
| `FIR:AVG ch` | 将已选择长度的待提交系数全设为floor(32768/taps)；1 tap时用32767 |
| `FIR:IMP ch` | 待提交系数设为[32767,0,...]，近似单位传递 |
| `FIR:CLEAR mask` | 停机后清指定通道历史，bit0为通道0；255为全部 |
| `SYST:CLEAR` | 停机排空后清ADC/调度器故障及IRQ状态 |
| `*RST` | 停止、恢复默认八通道均值配置、清历史；不复位CPU、不清请求号 |
| `TEST:RAM?` | 检查专用256-byte SRAM缓冲的四组数据图样 |
| `TEST:DMA?` | DMA通道0复制256 bytes并逐字比较，其他通道不作覆盖性自检 |
| `TEST:FIR? [frames]` | 当前配置的位精确FIR自检，16～256组，默认96 |
| `*TST? [frames]` | 依次做上述SRAM、DMA和FIR检查 |
| `*OPC?` | 返回1，表示本请求之前顺序执行的命令已经返回 |

`SYST:STAT?`的Control bit0为Run、bit1为软件注入模式；Status bit0为Configured、bit1为Busy、bit2为调度器错误、bit3为ADC错误、bit4为网络配置有效。其他位按[寄存器说明](../../../src/application/control/README.md)。Sent包括波形和日志发送完成序号，不能拿它当采样组数或DMA带宽。每条命令的应答本身会再次使用网络，所以收到STOP应答时网络不必处于完全空闲。

### 组合和系数

段位图：bit0=10、bit1=10、bit2=20、bit3=40、bit4=2 taps。选择的段按这个顺序计算连续系数及相应历史，再相加，不是多次级联。通道0～3可选mask1～31；通道4～7只能选择低三位（最多40 taps）。mask31为82 taps，mask7为40，mask12为20+40=60，mask16为2。至少保留一个启用通道。

例如把通道0改为20-tap均值，其他通道保持原设置：

```text
ACQ:STOP
CONF:BEGIN
FIR:SEGM 0,4
FIR:AVG 0
CONF:COMMIT
FIR:CONF? 0
FIR:COEF? 0,0,16
FIR:CLEAR 255
ACQ:START
```

自定义系数用有符号Q1.15整数表示，实数为`integer/32768`。不能直接传小数。输入及输出均为int16码值；43-bit累加后按绝对值加16384、右移15，再还原符号并饱和到[-32768,32767]。负半LSB也向远离零方向舍入。

系数上传可直接用CSV，一行或一列整数，不带标题：

```bash
python3 tools/application/ControlClient.py --coeff MyFilter.csv --channel 0 --segments 31
```

工具会停止、开始配置、分16个一组上传、提交并逐组读当前软件保存值核对，最后保持停止，方便用户决定何时采集。读回证明命令与软件配置一致；`TEST:FIR?`再通过实际FIR计算验证硬件使用的系数。提交期间不允许采集，所以不会输出一组混合新旧系数的结果；硬件提交中途出错会禁止START，必须重新成功提交。只改系数保留历史，改组合由硬件自动清该通道历史；有需要时显式`FIR:CLEAR`。

### 自检与实物测试

自检只允许在停止且没有待提交配置时执行。FIR自检停机清历史，用软件注入代替ADC，按当前启用通道和系数计算64-bit软件卷积，再与真实FIR结果逐点比较，同时检查通道及饱和位图。输入含正冲激、零、负满幅和固定种子的随机数；结束后停止并再次清历史。注入结果也可能通过FIR1发出，组号从0x80000000开始，GUI应标记为测试数据，并在恢复实物采集时重开采样会话。

成功返回`0,PASS`；FIR不符返回`FAIL,frame,channel,expected,actual`（channel=8表示位图不符）并向错误队列放入-200；SRAM/DMA失败返回ERR -200。超时或硬件错误也可能使FIR检查失败，此时应同时查`SYST:STAT?`。自检不测ADC模拟精度、真实采样时刻、网络丢包率或整块SRAM健康。

建议实物顺序：先查询版本和状态→做三项自检→写一阶近似直通→输入已知直流/正弦→检查通道顺序、符号和量程→改均值或自定义低通→记录幅值和相位。原始ADC值不在现有FIR1中，不能把两条不同通道曲线称为同一路滤波前后对照。测群延时时需另计ADC采样周期、滤波相位及网络传输时间。

## 出错时

常见错误：-109参数格式、-113未知命令、-221当前状态不允许、-222数值超出范围、-200执行失败、-350错误队列满，1001为本项目请求号使用错误。查`SYST:ERR?`直到0；硬件故障还需停机、查AdcError、解决原因，再`SYST:CLEAR`。软件错误队列与硬件故障锁存分别处理。

命令采用SCPI常见的层级名称、查询、错误队列和公共命令，但这里只实现表中子集，不宣称符合完整SCPI、IEC功能安全或工业认证。未加入Zephyr、身份认证、网络升级、持久化参数、ARP、TCP、Modbus或远程SD槽选择。CRC检查用于发现损坏，不能替代认证。

## 2.1版：换输入后恢复采样

2 kHz、0～3.3 V的GPIO方波在AD7606的±5 V和±10 V输入范围内。错误4是本工程根据FRSTDATA读序标志生成的状态，不是AD7606拒绝某种波形的返回码。现有RTL仍锁存错误并停止转换；原C程序直接拒绝再次START，造成需要按RESET的操作体验。

2.1版只修改C，不修改RTL或bit。`ACQ:START`先完成停止、排空、清错与ADC局部复位，再启动；正常运行时重复START直接返回成功。真实采样期间发现错误4会自动执行同一恢复流程。BUSY超时及堵塞仍需显式START，待提交配置必须COMMIT或ABORT，不自动丢弃。

`ADC:STAT?`返回三个十进制数：当前错误、最近错误、恢复次数。例如`0,4,1`表示错误4已经清除并成功恢复一次。恢复不清FIR系数或历史，也不重启M0与网络，但会产生采样间断。现有RTL若持续判错，每组都可能被丢弃；C恢复不能绕过硬件校验，恢复次数不能代替采样数据正确性的验证。

采样期间CPU轮询状态以缩短恢复等待，停止后继续使用WFI。通信包和端口不变，GUI可沿用现有协议。把[更新的ControlSd.img](../../../tools/verify/reports/app-adc-recovery/ControlSd.img)写SD卡后重启M0，`*IDN?`应返回版本2.1；现有82抽头bit及Flash配置保留。前仿过程和证据见[软件恢复测试](../../../tools/verify/reports/app-adc-recovery/README.md)。
