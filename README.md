# DiICT2026 · 多通道 FIR SoC

本版本保留两套独立设计。功能版通过 AD7606 采集八路信号，经分段 FIR 处理后通过 UDP 发送。性能版采用三路并行对称 FIR 和 128 位 BRAM 复制通路。

- `make check` 检查两套源码和测试清单。
- `make test` 运行功能版无 CPU 测试和主机测试。
- `make performance-modules` 运行性能版模块测试。
- `make ci` 运行两套完整验证，需按[外部依赖说明](THIRD_PARTY_NOTICES.md)准备处理器 RTL。

工具包括 Python 3.11+、GNU Make、Verilator、g++、Arm GNU Toolchain。FPGA 构建使用 Vivado 2023.2。
