#!/usr/bin/env python3
"""生成App可直接上传的Q1.15系数及量化后的数字频率响应，无第三方依赖。"""
import argparse
import csv
import math
from pathlib import Path


SampleHz = 200000
Profiles = ((82, 31), (40, 7), (20, 4), (10, 1))
Cutoffs = (1000, 2000, 3000, 5000, 10000, 20000)


def RoundSigned(Value):
    return math.floor(Value + 0.5) if Value >= 0 else math.ceil(Value - 0.5)


def LowPass(Taps, Cutoff):
    Center = (Taps - 1) / 2
    Floating = []
    for Index in range(Taps):
        Offset = Index - Center
        Ideal = math.sin(2 * math.pi * Cutoff / SampleHz * Offset) / (math.pi * Offset)
        Window = 0.54 - 0.46 * math.cos(2 * math.pi * Index / (Taps - 1))
        Floating.append(Ideal * Window)
    Scale = 32768 / sum(Floating)
    Half = [RoundSigned(Value * Scale) for Value in Floating[:Taps // 2]]
    Values = Half + Half[::-1]
    # 保持对称，并把量化后的DC增益校正到1。
    Residual = 32768 - sum(Values)
    assert Residual % 2 == 0
    Values[Taps // 2 - 1] += Residual // 2
    Values[Taps // 2] += Residual // 2
    return Values


def Average(Taps):
    Base, Remainder = divmod(32768, Taps)
    Values = [Base] * Taps
    for Index in range(Remainder // 2):
        Values[Taps // 2 - 1 - Index] += 1
        Values[Taps // 2 + Index] += 1
    return Values


def Amplitude(Values, Hertz):
    Angle = 2 * math.pi * Hertz / SampleHz
    Real = math.fsum(Value * math.cos(Angle * Index) for Index, Value in enumerate(Values))
    Imag = math.fsum(Value * math.sin(Angle * Index) for Index, Value in enumerate(Values))
    return math.hypot(Real, Imag) / 32768


def First3Db(Values):
    Target = Amplitude(Values, 0) / math.sqrt(2)
    for Hertz in range(25, SampleHz // 2 + 1, 25):
        if Amplitude(Values, Hertz) <= Target:
            Low, High = Hertz - 25, Hertz
            for _ in range(30):
                Middle = (Low + High) / 2
                if Amplitude(Values, Middle) > Target:
                    Low = Middle
                else:
                    High = Middle
            return (Low + High) / 2
    return None


def Save(File, Values, Symmetric=True):
    assert all(isinstance(Value, int) and -32768 <= Value <= 32767 for Value in Values)
    assert not Symmetric or Values == Values[::-1]
    assert sum(Values) == (32768 if Symmetric else 32767)
    File.parent.mkdir(parents=True, exist_ok=True)
    with File.open('w', newline='') as Stream:
        csv.writer(Stream).writerow(Values)


def Generate(Output):
    Lines = [
        '# App可选抽头与频率的CSV系数', '',
        '采样率固定为每通道200 ksample/s。所有CSV无表头，一行有符号Q1.15整数，按h[0]到h[N−1]排列，可由现有上位机直接导入。新版裸机2.1和82抽头硬件均可使用，本次不修改C、RTL或bit。', '',
        '文件名中的1k、20k等表示**低通设计截止频率**，不是要求输入该频率。低通采用Hamming窗与归一化sinc，再量化并校正DC增益。有限抽头会改变实际响应，下面给出量化后的首个−3 dB频率及各频点增益。', '',
        '| 目录 | 抽头数 | 阶数 | segments | 可用软件通道 | 对称滤波群延时 |',
        '| --- | ---: | ---: | ---: | --- | ---: |',
    ]
    for Taps, Mask in Profiles:
        Channels = '0～3' if Taps > 40 else '0～7'
        Lines.append(f'| [Taps{Taps}/](Taps{Taps}/) | {Taps} | {Taps-1} | {Mask} | {Channels} | {(Taps-1)/2/SampleHz*1e6:g} μs |')
    Lines += ['', '40抽头建议用segments=7（10+10+20），因此八路都可用；20抽头用segments=4，10抽头用segments=1。切换长度时先停采，选择对应组合，再上传同样数量的系数并提交。裸机不会只凭CSV长度自动改变组合。', '',
              '每个目录提供六份LowPass频率版本，以及Average.csv、Reference.csv、Direct.csv：', '',
              '- LowPass1k/2k/3k/5k/10k/20k.csv：对应六个设计截止频率，系数总和32768。',
              '- Average.csv：均值滤波，系数为相邻两个整数，对称分配量化余量，总和32768。',
              '- Reference.csv：中心相邻两项16384，其他为0，用于与同长度对称滤波器对照；它是两点均值，具有相同群延时。',
              '- Direct.csv：h[0]=32767，其他为0，无滤波群延时，增益32767/32768，供观察输入波形；它不要求系数对称。', '',
              '## 量化后的低通响应', '',
              '表中增益为幅度比；例如0.5表示约−6.02 dB。−3 dB列按DC增益下降到1/√2的第一个频点计算，均为数字滤波理论结果。', '',
              '| 文件 | 首个−3 dB/kHz | 1 kHz增益 | 2 kHz增益 | 5 kHz增益 | 10 kHz增益 | 20 kHz增益 |',
              '| --- | ---: | ---: | ---: | ---: | ---: | ---: |']
    Count = 0
    for Taps, _ in Profiles:
        Folder = Output / f'Taps{Taps}'
        for Cutoff in Cutoffs:
            Name = f'LowPass{Cutoff // 1000}k.csv'
            Values = LowPass(Taps, Cutoff)
            Save(Folder / Name, Values)
            Gain = ' | '.join(f'{Amplitude(Values, Hertz):.5f}' for Hertz in (1000, 2000, 5000, 10000, 20000))
            Lines.append(f'| [Taps{Taps}/{Name}](Taps{Taps}/{Name}) | {First3Db(Values)/1000:.3f} | {Gain} |')
            Count += 1
        Reference = [0] * Taps
        Reference[Taps // 2 - 1:Taps // 2 + 1] = (16384, 16384)
        Save(Folder / 'Average.csv', Average(Taps))
        Save(Folder / 'Reference.csv', Reference)
        Save(Folder / 'Direct.csv', [32767] + [0] * (Taps - 1), Symmetric=False)
        Count += 3
    Lines += ['', '**1 kHz的短滤波器不能当作陡峭的1 kHz低通。** 当前Hamming设计中，82、40、20、10抽头LowPass1k的实际−3 dB点分别约1.660、3.339、6.749、13.936 kHz。要在200 ksample/s下做窄过渡带，需要更多抽头或改变系统采样处理方式。', '',
              '## 现在这个2 kHz GPIO方波怎么选', '',
              '先选Direct.csv检查输入；再选82抽头LowPass3k.csv观察谐波被削弱后的平滑波形。LowPass20k.csv会保留更多方波谐波，形状更接近输入。82抽头Average.csv平滑作用更强，2 kHz波动会明显减小。20抽头可先用LowPass20k.csv，观察较短群延时的效果。', '',
              '如果输入是1 kHz正弦、希望保留它，可先选82抽头LowPass3k.csv；LowPass1k.csv在1 kHz处也有衰减。输入20 kHz正弦时，AD7606自身的模拟滤波也会影响幅度，表中只计算数字FIR。', '',
              '## 上传例子', '',
              '上位机选择软件通道0、20 taps（segments=4），导入Taps20/LowPass20k.csv；40 taps选择segments=7，82 taps选择segments=31。物理CH1对应软件通道0。', '',
              '独立命令行客户端示例；运行时先关闭占用UDP8080的GUI：', '',
              '```bash',
              'python3 tools/application/ControlClient.py --coeff tools/application/demo/coefficients/Taps20/LowPass20k.csv --channel 0 --segments 4',
              'python3 tools/application/ControlClient.py --command "FIR:CLEAR 1" --command "ACQ:START"',
              '```', '',
              '客户端上传后保持停止；如需保留其他通道历史，只清目标通道。GUI可按相同顺序执行STOP→BEGIN→SEGM→COEF→COMMIT→CLEAR→START。', '',
              '生成方法和频响约定参考[SciPy firwin窗函数设计说明](https://docs.scipy.org/doc/scipy/reference/generated/scipy.signal.firwin.html)；本生成器使用Python标准库独立计算，不依赖SciPy。重新生成：`python3 -B tools/application/GenerateCoefficients.py`。', '']
    (Output / 'README.md').write_text('\n'.join(Lines))
    print(f'COEFFICIENTS PASS files={Count} sample_hz={SampleHz} taps=82/40/20/10 output={Output}')


if __name__ == '__main__':
    Parser = argparse.ArgumentParser(description=__doc__)
    Parser.add_argument('--output', type=Path, default=Path(__file__).parent / 'demo/coefficients')
    Generate(Parser.parse_args().output)
