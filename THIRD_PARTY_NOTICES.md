# 外部依赖与授权

## 许可范围 / License scope

除文件另有声明外，本仓库自研 RTL、测试代码、固件及脚本采用 [Apache License 2.0](LICENSE)。[技术报告](DiICT2026_FIR_ASIC_Report_v2.pdf)及其图 3、16、17（`assets/`）保留各自原有权利，不纳入代码许可。第三方材料适用各自的许可条款。

Unless otherwise noted, original RTL, tests, firmware and scripts are licensed under the [Apache License 2.0](LICENSE). The technical report and its figures 3, 16 and 17 in `assets/` are outside the code license. Their respective rights holders retain their rights. Third-party materials remain subject to their own terms.

## Arm Cortex-M0 DesignStart

The CPU RTL is not distributed here. Obtain the appropriate license and provide the matching file locally at the path below. Run `make check-m0` to check for its presence. Keep licensed files out of Git using the local exclusion rules below.

本仓库不提供 Arm 处理器源码。运行含 CPU 的仿真和 FPGA 整机构建时，请自行取得适用授权，在本地放置匹配版本的 RTL。

```text
src/core/m0_designstart/core/cortexm0ds/cortexm0ds_logic.v
```

运行 `make check-m0` 可检查文件是否存在。请将授权文件留在本地。新克隆的仓库可先执行以下命令，避免误提交外部 IP 和临时构建文件。

```sh
printf '\n/src/core/m0_designstart/\n/workspace/\n__pycache__/\n' >> "$(git rev-parse --git-path info/exclude)"
```

## 开发工具

Vivado 和 Vitis 由使用者自行安装。FPGA 构建时在本地生成相应 IP。仓库不提供厂商安装包、工艺库、SRAM 宏或网表。
