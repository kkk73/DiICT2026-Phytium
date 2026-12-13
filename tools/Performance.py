#!/usr/bin/env python3
"""Build and verify the independent finals performance design."""

import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import runpy


Root = Path(__file__).resolve().parents[1]
Workspace = Root / "workspace/performance"
Manifest = Root / "tools/PerformanceSources.json"
CpuWarnings = (
    "COMBDLY", "IMPLICIT", "LATCH", "TIMESCALEMOD", "UNOPTFLAT",
    "WIDTHEXPAND", "WIDTHTRUNC", "EOFNEWLINE", "UNUSEDSIGNAL",
    "UNUSEDPARAM", "DECLFILENAME", "SYNCASYNCNET",
)


def Run(Command, Name, ShowOutput=True, WorkingDirectory=Root):
    Log = Workspace / "logs" / (Name + ".log")
    Log.parent.mkdir(parents=True, exist_ok=True)
    print(f"RUN {Name}", flush=True)
    with Log.open("w") as Output:
        Result = subprocess.run(
            Command, cwd=WorkingDirectory, stdout=Output, stderr=subprocess.STDOUT,
            env={**os.environ, "CCACHE_DISABLE": "1", "PYTHONDONTWRITEBYTECODE": "1"},
            check=False,
        )
    Text = Log.read_text(errors="replace")
    if Result.returncode:
        print("\n".join(Text.splitlines()[-80:]), file=sys.stderr)
        raise RuntimeError(f"{Name} failed ({Result.returncode}); {Log}")
    if ShowOutput:
        print(Text.strip(), flush=True)
    print(f"PASS {Name}", flush=True)
    return Text


def Sources(Group):
    Data = json.loads(Manifest.read_text())
    for File in Data[Group]:
        if "m0_designstart/" in File and not (Root / File).is_file():
            raise ValueError(f"Missing licensed Cortex-M0 RTL: {File}. See THIRD_PARTY_NOTICES.md")
    return [str(Root / File) for File in Data[Group]]


def Firmware(CrossCompile):
    Run(["make", "--no-print-directory", "-C", str(Root / "software/performance"),
         f"CROSS_COMPILE={CrossCompile}", "all"], "Firmware", ShowOutput=False)


def Lint(CheckCpuCdc=True):
    Data = json.loads(Manifest.read_text())
    for Top, Group in Data["Lint"].items():
        Run(["verilator", "--lint-only", "-Wall", "--language", "1800-2012",
             *(["--Wno-SYNCASYNCNET"] if Top == "AxiAsyncBridge" else []),
             "--top-module", Top, *Sources(Group)], "Lint-" + Top, ShowOutput=False)
    for Top in ("CpuSystem",):
        Run(["verilator", "--lint-only", "-Wall", "--language", "1800-2012",
             *["--Wno-" + Warning for Warning in CpuWarnings],
             "-I" + str(Root / "src/core/m0_designstart/core/cortexm0ds"),
             "--top-module", Top, *Sources("Cpu")], "Lint-" + Top, ShowOutput=False)

    if CheckCpuCdc:
        Run(["verilator", "--lint-only", "-Wall", "--language", "1800-2012",
             *["--Wno-" + Warning for Warning in CpuWarnings], "-GSplitClock=1",
             "-I" + str(Root / "src/core/m0_designstart/core/cortexm0ds"),
             "--top-module", "CpuSystem", *Sources("Cpu")], "Lint-CpuSystemCdc", ShowOutput=False)


def LintCountersOff():
    for Top, Group, Omitted in (
        ("FirScalar", "Fir", {"FirEndpoint.sv", "FirPerfCounter.sv"}),
        ("DmaController", "Dma", {"DmaPerfCounter.sv"}),
    ):
        Files = [File for File in Sources(Group) if Path(File).name not in Omitted]
        Run(["verilator", "--lint-only", "-Wall", "--language", "1800-2012",
             "-GEnablePerfCounters=0", "--top-module", Top, *Files],
            "Lint-CountersOff-" + Top, ShowOutput=False)
    Files = [File for File in Sources("Cpu") if Path(File).name != "CpuMonitor.sv"]
    Run(["verilator", "--lint-only", "-Wall", "--language", "1800-2012",
         *["--Wno-" + Warning for Warning in CpuWarnings],
         "-GEnableDebugMonitor=0", "--top-module", "CpuSystem",
         "-I" + str(Root / "src/core/m0_designstart/core/cortexm0ds"), *Files],
        "Lint-CpuMonitorOff", ShowOutput=False)

    Files = [File for File in Sources("Cpu") if Path(File).name not in
             {"CpuMonitor.sv", "FirPerfCounter.sv", "DmaPerfCounter.sv"}]
    Run(["verilator", "--lint-only", "-Wall", "--language", "1800-2012",
         *["--Wno-" + Warning for Warning in CpuWarnings],
         "-GSplitClock=1", "-GEnablePerfCounters=0", "-GEnableDebugMonitor=0",
         "--top-module", "CpuSystem",
         "-I" + str(Root / "src/core/m0_designstart/core/cortexm0ds"), *Files],
        "Lint-CdcCountersOff", ShowOutput=False)

    # 宽口计数器关闭时仍要展开执行器，不能只检查默认32位分支。
    Files = [File for File in Sources("Dma") if Path(File).name != "DmaPerfCounter.sv"]
    for Bits in (64, 128):
        Run(["verilator", "--lint-only", "-Wall", "--language", "1800-2012",
             "-GEnablePerfCounters=0", f"-GWideDataBits={Bits}",
             "--top-module", "DmaController", *Files],
            f"Lint-Wide{Bits}CountersOff", ShowOutput=False)


def Check():
    Data = json.loads(Manifest.read_text())
    for Group, Files in Data.items():
        if not isinstance(Files, list):
            continue
        for Relative in Files:
            File = Root / Relative
            if Relative == "src/core/m0_designstart/core/cortexm0ds/cortexm0ds_logic.v" and not File.exists():
                continue
            if not File.is_file() or not File.resolve().is_relative_to(Root / "src"):
                raise ValueError(f"Invalid source in {Group}: {Relative}")
    for Name, Case in Data["Tests"].items():
        File = Root / Case["source"]
        if not File.is_file() or not File.resolve().is_relative_to(Root / "tools/verify"):
            raise ValueError(f"Invalid test source: {Name}")
    if Manifest.name == "PerformanceSources.json":
        Memory = json.loads((Root / "tools/performance/MemoryConfig.json").read_text())
        for Name in ("BramFir", "BramPerf", "IntegrationBram", "BramRepeat"):
            for Key in ("DataBytes", "DataClockHz"):
                if Data["Tests"][Name]["parameters"][Key] != Memory[Key]:
                    raise ValueError(f"{Name}: {Key} differs from MemoryConfig.json")
        for Name in ("BramFir", "BramPerf", "BramRepeat", "BramCopy"):
            if Data["Tests"][Name]["parameters"]["WideDataBits"] != Memory["DmaDataBits"]:
                raise ValueError(f"{Name}: WideDataBits differs from MemoryConfig.json")
    Rules = runpy.run_path(str(Root / "tools/VerilogNames.py"))
    Mapping = json.loads((Root / "tools/PerformanceMigration.json").read_text())
    Exceptions = set(Mapping["external_names"]) | Rules["Keywords"] | {"len", "push_back", "pop_front", "size", "delete", "substr", "getc"}
    Files = list((Root / "src").rglob("*.sv")) + [Root / Case["source"] for Case in Data["Tests"].values()]
    for File in Files:
        if "m0_designstart" in File.parts:
            continue
        for Match in Rules["Lexer"].finditer(File.read_text()):
            Word = Match[0]
            if Rules["Identifiers"].fullmatch(Word) and Word not in Exceptions and not Word.startswith("DIICT_"):
                if not Word[0].isupper() or "_" in Word:
                    raise ValueError(f"Non-PascalCase identifier {Word} in {File.relative_to(Root)}")
    print(f"{Manifest.stem.removesuffix('Sources').upper()} SOURCE CHECK PASS: {len(Data['Tests'])} test cases; "
          "new project sources and self-owned PascalCase names checked")


def HostTests():
    Run([sys.executable, "-m", "unittest", "discover", "-s",
         str(Root / "tools/verify/host/performance"), "-p", "test_*.py", "-v"], "HostTests")


def FpgaScriptCheck(Vivado):
    Script = str(Root / "tools/fpga/performance/CheckScripts.tcl")
    Tcl = shutil.which("tclsh")
    if Tcl:
        Run([Tcl, Script], "FpgaScriptCheck")
    else:
        Launch = Workspace / "launch" / "fpga-check"
        Launch.mkdir(parents=True, exist_ok=True)
        Run([Vivado, "-mode", "batch", "-nojournal", "-source", Script],
            "FpgaScriptCheck", WorkingDirectory=Launch)


def Test(Case, TxnFile=None):
    Data = json.loads(Manifest.read_text())
    Settings = {**Data.get("ReferenceTests", {}), **Data["Tests"]}[Case]
    Top = Settings["top"]
    ObjectDir = Workspace / "simulation" / Case
    ObjectDir.mkdir(parents=True, exist_ok=True)
    Command = ["verilator", "--binary", "--timing", "--assert", "-Wall", "--language", "1800-2012",
               "--Wno-TIMESCALEMOD", "--Wno-PROCASSINIT",
               "-j", str(int(os.environ.get("BUILD_JOBS", "4"))),
               "--Mdir", str(ObjectDir), "--top-module", Top]
    Command += ["--Wno-" + Warning for Warning in Settings.get("warnings", [])]
    if Settings["level"] == "system":
        Command += ["--Wno-" + Warning for Warning in CpuWarnings]
        Command += ["-I" + str(Root / "src/core/m0_designstart/core/cortexm0ds")]
    for Name, Value in Settings.get("parameters", {}).items():
        Command.append(f'-G{Name}="{Root / Value}"' if isinstance(Value, str) else f"-G{Name}={Value}")
    Command += Sources(Settings["group"]) + [str(Root / Settings["source"])]
    Run(Command, "Compile-" + Case, ShowOutput=False)
    Arguments = [str(ObjectDir / ("V" + Top))]
    Arguments += [Value.replace("{ROOT}", str(Root)) for Value in Settings.get("arguments", [])]
    EffectiveTxn = Path(TxnFile).resolve() if TxnFile else Root / "tools/verify/transactions/square_avg9_smoke.txn"
    if Case.startswith("DdrFir"):
        Arguments = [Value for Value in Arguments if not Value.startswith("+TXN_FILE=")]
        Arguments.append("+TXN_FILE=" + str(EffectiveTxn))
    Text = Run(Arguments, "Test-" + Case)
    if not any(Marker in Text for Marker in Settings["pass_markers"]):
        raise RuntimeError(f"{Case}: missing required PASS marker")
    if Case.startswith("DdrFir"):
        Run([sys.executable, str(Root / "tools/performance/txn_runner.py"),
             "--case", str(EffectiveTxn),
             "--capture", str(Workspace / "verification/sim_uart_capture.log")], "DdrFir-Scoreboard")
    if "transaction" in Settings:
        Run([sys.executable, str(Root / "tools/performance/txn_runner.py"),
             "--case", str(Root / Settings["transaction"]),
             "--capture", str(Workspace / "verification" / (Case + "Uart.txt"))], Case + "-Scoreboard")


def Main():
    Parser = argparse.ArgumentParser(description=__doc__)
    Parser.add_argument("action", choices=("check", "lint", "counters-off", "test", "firmware", "host", "fpga-check"))
    Parser.add_argument("--case")
    Parser.add_argument("--level", choices=("unit", "integration", "system"))
    Parser.add_argument("--txn-file")
    Parser.add_argument("--cross-compile", default="arm-none-eabi-")
    Parser.add_argument("--vivado", default="vivado")
    Arguments = Parser.parse_args()
    try:
        if Arguments.action == "firmware":
            Firmware(Arguments.cross_compile)
        elif Arguments.action == "lint":
            Lint()
        elif Arguments.action == "counters-off":
            LintCountersOff()
        elif Arguments.action == "check":
            Check()
        elif Arguments.action == "host":
            HostTests()
        elif Arguments.action == "fpga-check":
            FpgaScriptCheck(Arguments.vivado)
        else:
            if Arguments.case:
                Cases = [Arguments.case]
            elif Arguments.level:
                Data = json.loads(Manifest.read_text())
                Cases = [Name for Name, Case in Data["Tests"].items() if Case["level"] == Arguments.level]
            else:
                Parser.error("test requires --case or --level")
            for Case in Cases:
                Test(Case, Arguments.txn_file)
    except (OSError, ValueError, KeyError, RuntimeError) as Error:
        print(f"PERFORMANCE ERROR: {Error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(Main())
