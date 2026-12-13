#!/usr/bin/env bash
# 默认只生成镜像；program动作才连接已有hw_server并写入Flash。
set -euo pipefail
ScriptDir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
RootDir="$(cd -- "$ScriptDir/../../.." && pwd)"
if [[ $# -lt 1 || $# -gt 3 ]]; then
    printf 'Usage: bash RunFlash.sh application|performance [prepare|program] [ServerUrl]\n' >&2
    exit 2
fi
Profile="$1"
Action="${2:-prepare}"
ServerUrl="${3:-localhost:3121}"
case "$Profile" in
    application)
        BitFile="$RootDir/workspace/application/fpga/timing/Application.bit"
        ImageName=Application ;;
    performance)
        BitFile="$RootDir/workspace/performance/fpga/bram/fpga_bram.bit"
        ImageName=Performance ;;
    *) printf 'Unknown profile: %s\n' "$Profile" >&2; exit 2 ;;
esac
case "$Action" in
    prepare|program) ;;
    *) printf 'Unknown action: %s\n' "$Action" >&2; exit 2 ;;
esac
if [[ "$Action" == program ]]; then
    python3 -B "$ScriptDir/CheckServer.py" "$ServerUrl"
fi
Vivado="${VIVADO:-vivado}"
if [[ ! -s "$BitFile" ]]; then
    printf 'Missing bitstream: %s\n' "$BitFile" >&2
    exit 2
fi
WorkDir="$RootDir/workspace/$Profile/flash"
mkdir -p "$WorkDir"
cd -- "$WorkDir"
McsFile="$WorkDir/$ImageName.mcs"
"$Vivado" -mode batch -nojournal -log "$WorkDir/Generate.log" \
    -source "$ScriptDir/GenerateFlash.tcl" -tclargs "$BitFile" "$McsFile"
python3 -B "$RootDir/tools/verify/host/flash/CheckImage.py" "$BitFile" "$McsFile"
if [[ "$Action" == program ]]; then
    "$Vivado" -mode batch -nojournal -log "$WorkDir/Program.log" \
        -source "$ScriptDir/ProgramFlash.tcl" -tclargs "$McsFile" "$ServerUrl"
fi
