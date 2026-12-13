# 性能版可配置阶数FIR

正式核为FirParallel(Lanes=3,DspFirst=1)，支持1～82抽头，即0～81阶。输入和系数均为有符号16 bit，系数对称，最多41个独立系数；三路连续计算3 samples/cycle，无输出等待时12拍。FirScalar接现有标量流，接口上限1 sample/cycle。

| 模块 | 职责 |
| --- | --- |
| parallel/FirParallel | 样本窗口、可配置对称中心、折叠乘加树、预览、有效lane和量化 |
| parallel/FirCoefficientStore | 双bank系数LUTRAM、Written标记和同步读取 |
| FirScalar | 三点打包、部分组预览、已输出前缀和输出FIFO |
| FirEndpoint | AXI寄存器、CPU/DMA仲裁、IRQ和长度配置 |
| FirPerfCounter | 标量握手、活动、等待和饱和事件，可编译移除 |

每路将相对当前长度对称的样本相加后乘系数，奇数长度的中心样本只计算一次。最大长度每路41个乘法项，三路123项；内部40-bit求和，最终统一移位、半值远离零舍入和16-bit饱和。旧FirDotPipe与FirFfa2用于参考，不参与当前三路SoC计算。

AXI基址0x40020000。0x030只读并行路数3，0x034只读延迟12；0x038读写暂存抽头数，0x03c只读最大抽头数82，0x040只读活动抽头数。复位默认81以兼容原程序；新配置允许1～82。短滤波器从h[0]开始，群延时随所选长度变化，不在固定82点窗口中补前导延迟。

空闲时写长度和非活动bank系数，再提交。长度写入后暂停新输入，提交排空旧计算并装入41项系数，最后切换bank和epoch。长度配置在提交时清历史；只更新系数则保留历史。部分更新保留非活动bank其他已写系数，首次提交前输出零，热复位用Written屏蔽旧RAM。

不足三点时Preview计算结果但不推进历史，Keep排除补零与已输出前缀；补满后只推进一次历史。末尾、源暂停和DMA错误均排出真实样本，输出FIFO保存数据、Keep、饱和位与epoch，等待期间保持。

当前源码、bit、固件及验证结果见[82抽头版本](../../../tools/verify/reports/fir-order82/README.md)。旧三路分相实现及109 DSP数据保存在FirTriple.md，描述当时固定81抽头配置。
