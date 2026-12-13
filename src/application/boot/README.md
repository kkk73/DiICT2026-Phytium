# App程序存储器

SD启动仍使用原先16 KiB程序存储，不额外复制一份应用RAM。物理存储由`ProgramStore`提供：FPGA映射到XPM简单双口BRAM，读端一拍同步返回，写端支持逐字节使能；Verilator模型保持相同读延迟。

`AppProgramMemory`接在App的crossbar程序端口：

- 0x0000～0x0fff存启动向量和代码，禁止AXI写入。
- 0x1000～0x3fff供启动程序装入SD上的应用，也用于CPU取指。
- 支持byte/halfword/word和FIXED/INCR访问；检查对齐、长度和4 KiB地址跨度，错误写不修改存储。
- 地址、数据和响应分别握手，背压时保留响应。系统复位只清控制状态，不清BRAM内容；CPU重启会重新读卡覆盖本次应用。

`SocSystem.SdBootEnable=1`选择此存储器，默认App FPGA构建使用SD启动。设为0仍使用原来的只读`AxiRom`和ROM应用，供历史对照；Performance完全不受该参数影响。

验证入口：`python3 tools/Application.py test --case AppProgramMemory`。测试包括启动区保护、字节写、burst、读写背压、非法访问和复位后保留数据。SD镜像和C启动过程见[Bootloader说明](../../../software/application/boot/README.md)。
