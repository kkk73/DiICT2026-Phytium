# 功能版电脑工具

上位机命令格式见 [ControlProtocol.md](ControlProtocol.md)，协议对应28-byte FIR1采样和LOG1文字载荷。现有 `ReceiveSamples.py` 可用于命令行接收；GUI由Windows端另行实现。

新版ReceiveSamples.py把文字打印到stderr、样本保存到CSV；Windows程序按提示词新增LOG1分流后才能显示网口日志。

`PackSd.py`用于生成和检查SDM1启动卡镜像，支持最多4个程序及默认编号选择；不使用FAT。构建默认镜像执行`make application-firmware`。正式首次测试文件和Etcher操作步骤见[SD启动](../verify/reports/app-sd-boot/README.md)。

## 配置和测试

`ControlClient.py`通过广播UDP8081发送带请求号的SCPI风格命令，从UDP8080 LOG1等完整应答。支持交互、命令文件、Q1.15 CSV系数上传与读回；没有第三方Python依赖。

```bash
python3 tools/application/ControlClient.py --command '*IDN?' --command 'SYST:STAT?'
python3 tools/application/ControlClient.py --command '*TST? 96'
python3 tools/application/ControlClient.py --coeff Coefficients.csv --channel 0 --segments 31
```

独立使用先关闭GUI；集成GUI时复用现有8080 socket。协议见[ControlProtocol.md](ControlProtocol.md)，完整板端命令和实物测试步骤见[ConsoleApp](../../software/application/console/README.md)。新ControlSd.img上电保持停止，必须明确发ACQ:START才有实物波形。

信号发生器的四组设置和Q1.15系数CSV见[信号发生器演示](demo/README.md)。

更多可直接导入的CSV见[系数库](demo/coefficients/README.md)：82/40/20/10抽头，1～20 kHz低通、均值、参考和直通。生成器为GenerateCoefficients.py，使用Python标准库。
