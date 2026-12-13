# 外部依赖与授权

## Arm Cortex-M0 DesignStart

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
