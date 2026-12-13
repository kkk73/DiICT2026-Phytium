# AD7606 并口输入

`AdcReader` 以一整组八通道为单位工作。`AdcConvst` 同时接 AD7606 的 CONVST A/B；BUSY 经两级同步后决定何时读回。片选有效后，连续八次拉低 RD，锁存16-bit数据和 FRSTDATA，最后一次性发布 `Samples[0:7]`、`FrameId` 和 `MValid`。

默认 SoC 时钟72 MHz，间隔360拍，即每路200 ksample/s。CONVST低3拍，RD低3拍、高2拍，RESET高8拍后再等8拍。RD低期间数据稳定后再采样；数据线不做逐位两级同步，避免把同一字的不同位取自不同时间。最终仍需用实际 ADC 的 VDRIVE、电路和线长补齐输入/输出时序。

输出使用 ready/valid。`MValid && !MReady` 时整组数据保持；单组保存空间不能覆盖旧数据。写 Run=0 只停止下次触发，已经开始的转换会读完并交付。

| Error位 | 含义 |
| --- | --- |
| 0 | 下次转换时仍未完成前一组，或新结果发布时旧结果还无法接收 |
| 1 | BUSY未及时拉高，或转换结束超时 |
| 2 | FRSTDATA没有只标识第一路数据 |

错误会阻止后续转换。软件先停机并等待数据排空，再发 `ClearStatus`；有ADC错误时重新发出RESET。已完成组的序号继续递增，不因清错回到零。ADC模块刚复位时数据寄存器不清零，MValid保持0，只有完成的组才可使用。

`TbAdcReader` 检查正常读回、组保持、无法保存新组、BUSY超时和FRSTDATA错误；集成测试使用约4.2µs的转换模型，并检查各组通过完整FIR/网络后的结果。

时序参考：[AD7606 Rev.G 数据手册，表3及并口读时序](https://www.analog.com/media/en/technical-documentation/data-sheets/AD7606_7606-6_7606-4.pdf)。200 ksample/s采用无过采样模式；OS、PAR/SER、STBY、RANGE和参考选择由实际ADC板接线确认。
