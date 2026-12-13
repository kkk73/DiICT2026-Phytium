#!/usr/bin/env bash
# 直接启动XSDB后端，避开WSL交互终端中可能崩溃的厂商rlwrap。
# 不修改Xilinx安装，不启动hw_server或cs_server。
# 用法：RunXsdb.sh [TclFile [TclArguments...]]
# 不传参数时运行同目录ProgramApplication.tcl。
set -euo pipefail

ScriptDir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
VitisBin="${DIICT_VITIS_BIN:-/opt/Xilinx/Vitis/2023.2/bin}"
Loader="$VitisBin/loader"
if [[ ! -x "$Loader" ]]; then
    printf 'XSDB loader not found: %s\nSet DIICT_VITIS_BIN to the Vitis bin directory.\n' "$Loader" >&2
    exit 2
fi
if [[ $# -eq 0 ]]; then
    set -- "$ScriptDir/ProgramApplication.tcl"
fi
export RDI_NO_JRE=yes
exec "$Loader" -exec rdi_xsdb "$@"
