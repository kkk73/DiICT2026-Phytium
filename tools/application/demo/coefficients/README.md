# App可选抽头与频率的CSV系数

采样率固定为每通道200 ksample/s。所有CSV无表头，一行有符号Q1.15整数，按h[0]到h[N−1]排列，可由现有上位机直接导入。新版裸机2.1和82抽头硬件均可使用，本次不修改C、RTL或bit。

文件名中的1k、20k等表示**低通设计截止频率**，不是要求输入该频率。低通采用Hamming窗与归一化sinc，再量化并校正DC增益。有限抽头会改变实际响应，下面给出量化后的首个−3 dB频率及各频点增益。

| 目录 | 抽头数 | 阶数 | segments | 可用软件通道 | 对称滤波群延时 |
| --- | ---: | ---: | ---: | --- | ---: |
| [Taps82/](Taps82/) | 82 | 81 | 31 | 0～3 | 202.5 μs |
| [Taps40/](Taps40/) | 40 | 39 | 7 | 0～7 | 97.5 μs |
| [Taps20/](Taps20/) | 20 | 19 | 4 | 0～7 | 47.5 μs |
| [Taps10/](Taps10/) | 10 | 9 | 1 | 0～7 | 22.5 μs |

40抽头建议用segments=7（10+10+20），因此八路都可用；20抽头用segments=4，10抽头用segments=1。切换长度时先停采，选择对应组合，再上传同样数量的系数并提交。裸机不会只凭CSV长度自动改变组合。

每个目录提供六份LowPass频率版本，以及Average.csv、Reference.csv、Direct.csv：

- LowPass1k/2k/3k/5k/10k/20k.csv：对应六个设计截止频率，系数总和32768。
- Average.csv：均值滤波，系数为相邻两个整数，对称分配量化余量，总和32768。
- Reference.csv：中心相邻两项16384，其他为0，用于与同长度对称滤波器对照；它是两点均值，具有相同群延时。
- Direct.csv：h[0]=32767，其他为0，无滤波群延时，增益32767/32768，供观察输入波形；它不要求系数对称。

## 量化后的低通响应

表中增益为幅度比；例如0.5表示约−6.02 dB。−3 dB列按DC增益下降到1/√2的第一个频点计算，均为数字滤波理论结果。

| 文件 | 首个−3 dB/kHz | 1 kHz增益 | 2 kHz增益 | 5 kHz增益 | 10 kHz增益 | 20 kHz增益 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| [Taps82/LowPass1k.csv](Taps82/LowPass1k.csv) | 1.660 | 0.88355 | 0.60092 | 0.01162 | 0.00229 | 0.00246 |
| [Taps82/LowPass2k.csv](Taps82/LowPass2k.csv) | 1.860 | 0.90593 | 0.66910 | 0.05262 | 0.00089 | 0.00066 |
| [Taps82/LowPass3k.csv](Taps82/LowPass3k.csv) | 2.293 | 0.93832 | 0.77031 | 0.14022 | 0.00056 | 0.00095 |
| [Taps82/LowPass5k.csv](Taps82/LowPass5k.csv) | 3.995 | 0.99350 | 0.95928 | 0.49689 | 0.00283 | 0.00063 |
| [Taps82/LowPass10k.csv](Taps82/LowPass10k.csv) | 9.018 | 1.00168 | 1.00422 | 1.00343 | 0.50037 | 0.00080 |
| [Taps82/LowPass20k.csv](Taps82/LowPass20k.csv) | 19.017 | 1.00109 | 1.00286 | 0.99977 | 0.99997 | 0.50061 |
| [Taps40/LowPass1k.csv](Taps40/LowPass1k.csv) | 3.339 | 0.97011 | 0.88495 | 0.44712 | 0.01087 | 0.00148 |
| [Taps40/LowPass2k.csv](Taps40/LowPass2k.csv) | 3.425 | 0.97150 | 0.89018 | 0.46738 | 0.02036 | 0.00125 |
| [Taps40/LowPass3k.csv](Taps40/LowPass3k.csv) | 3.578 | 0.97380 | 0.89878 | 0.50099 | 0.03746 | 0.00104 |
| [Taps40/LowPass5k.csv](Taps40/LowPass5k.csv) | 4.158 | 0.98053 | 0.92410 | 0.60284 | 0.10192 | 0.00043 |
| [Taps40/LowPass10k.csv](Taps40/LowPass10k.csv) | 7.920 | 0.99807 | 0.99138 | 0.91402 | 0.49676 | 0.00302 |
| [Taps40/LowPass20k.csv](Taps40/LowPass20k.csv) | 17.972 | 1.00047 | 1.00168 | 1.00497 | 1.00327 | 0.50034 |
| [Taps20/LowPass1k.csv](Taps20/LowPass1k.csv) | 6.749 | 0.99260 | 0.97067 | 0.82851 | 0.45616 | 0.01752 |
| [Taps20/LowPass2k.csv](Taps20/LowPass2k.csv) | 6.790 | 0.99268 | 0.97100 | 0.83038 | 0.46103 | 0.01988 |
| [Taps20/LowPass3k.csv](Taps20/LowPass3k.csv) | 6.861 | 0.99283 | 0.97157 | 0.83353 | 0.46927 | 0.02388 |
| [Taps20/LowPass5k.csv](Taps20/LowPass5k.csv) | 7.099 | 0.99328 | 0.97336 | 0.84353 | 0.49553 | 0.03729 |
| [Taps20/LowPass10k.csv](Taps20/LowPass10k.csv) | 8.424 | 0.99522 | 0.98100 | 0.88643 | 0.61108 | 0.11082 |
| [Taps20/LowPass20k.csv](Taps20/LowPass20k.csv) | 15.749 | 0.99944 | 0.99772 | 0.98354 | 0.90887 | 0.49700 |
| [Taps10/LowPass1k.csv](Taps10/LowPass1k.csv) | 13.936 | 0.99825 | 0.99302 | 0.95708 | 0.83796 | 0.48251 |
| [Taps10/LowPass2k.csv](Taps10/LowPass2k.csv) | 13.957 | 0.99826 | 0.99304 | 0.95720 | 0.83841 | 0.48371 |
| [Taps10/LowPass3k.csv](Taps10/LowPass3k.csv) | 13.991 | 0.99826 | 0.99307 | 0.95740 | 0.83912 | 0.48557 |
| [Taps10/LowPass5k.csv](Taps10/LowPass5k.csv) | 14.107 | 0.99829 | 0.99318 | 0.95806 | 0.84150 | 0.49184 |
| [Taps10/LowPass10k.csv](Taps10/LowPass10k.csv) | 14.670 | 0.99842 | 0.99367 | 0.96106 | 0.85238 | 0.52066 |
| [Taps10/LowPass20k.csv](Taps10/LowPass20k.csv) | 17.322 | 0.99886 | 0.99546 | 0.97195 | 0.89202 | 0.62835 |

**1 kHz的短滤波器不能当作陡峭的1 kHz低通。** 当前Hamming设计中，82、40、20、10抽头LowPass1k的实际−3 dB点分别约1.660、3.339、6.749、13.936 kHz。要在200 ksample/s下做窄过渡带，需要更多抽头或改变系统采样处理方式。

## 现在这个2 kHz GPIO方波怎么选

先选Direct.csv检查输入；再选82抽头LowPass3k.csv观察谐波被削弱后的平滑波形。LowPass20k.csv会保留更多方波谐波，形状更接近输入。82抽头Average.csv平滑作用更强，2 kHz波动会明显减小。20抽头可先用LowPass20k.csv，观察较短群延时的效果。

如果输入是1 kHz正弦、希望保留它，可先选82抽头LowPass3k.csv；LowPass1k.csv在1 kHz处也有衰减。输入20 kHz正弦时，AD7606自身的模拟滤波也会影响幅度，表中只计算数字FIR。

## 上传例子

上位机选择软件通道0、20 taps（segments=4），导入Taps20/LowPass20k.csv；40 taps选择segments=7，82 taps选择segments=31。物理CH1对应软件通道0。

独立命令行客户端示例；运行时先关闭占用UDP8080的GUI：

```bash
python3 tools/application/ControlClient.py --coeff tools/application/demo/coefficients/Taps20/LowPass20k.csv --channel 0 --segments 4
python3 tools/application/ControlClient.py --command "FIR:CLEAR 1" --command "ACQ:START"
```

客户端上传后保持停止；如需保留其他通道历史，只清目标通道。GUI可按相同顺序执行STOP→BEGIN→SEGM→COEF→COMMIT→CLEAR→START。

生成方法和频响约定参考[SciPy firwin窗函数设计说明](https://docs.scipy.org/doc/scipy/reference/generated/scipy.signal.firwin.html)；本生成器使用Python标准库独立计算，不依赖SciPy。重新生成：`python3 -B tools/application/GenerateCoefficients.py`。
