#!/usr/bin/env python3
"""Build and verify the application design."""

import json
import os
from pathlib import Path
import subprocess
import sys
import runpy


Root = Path(__file__).resolve().parents[1]
Workspace = Root / "workspace/application"
Manifest = Root / "tools/ApplicationSources.json"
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


def Lint():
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
    Rules = runpy.run_path(str(Root / "tools/VerilogNames.py"))
    Mapping = json.loads((Root / "tools/ExternalNames.json").read_text())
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


def Test(Case):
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
    Text = Run(Arguments, "Test-" + Case)
    if not any(Marker in Text for Marker in Settings["pass_markers"]):
        raise RuntimeError(f"{Case}: missing required PASS marker")
