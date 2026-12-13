#!/usr/bin/env python3
"""Check project sources and manage temporary build outputs."""

import argparse
import json
from pathlib import Path
import shutil
import subprocess
import sys


Root = Path(__file__).resolve().parents[1]


def CheckStructure():
    Directories = (
        "src/common", "src/core", "src/soc", "src/performance", "src/application",
        "software/performance", "software/application", "tools/fpga",
        "tools/verify/unit", "tools/verify/integration", "tools/verify/system",
    )
    Files = (
        "Makefile", "README.md", "THIRD_PARTY_NOTICES.md",
        "tools/PerformanceSources.json", "tools/ApplicationSources.json",
    )
    Missing = [Name for Name in Directories if not (Root / Name).is_dir()]
    Missing += [Name for Name in Files if not (Root / Name).is_file()]
    if Missing:
        raise ValueError("Missing project paths: " + ", ".join(Missing))
    print("STRUCTURE PASS: application and performance sources present")


def Configure(Arguments):
    # Vivado is optional for front simulation. No hardware server is started.
    Commands = {
        "Python": ([sys.executable, "--version"], True),
        "Make": (["make", "--version"], True),
        "Cxx": (["g++", "--version"], True),
        "Verilator": (["verilator", "--version"], True),
        "ArmGcc": ([Arguments.cross_compile + "gcc", "--version"], True),
        "ArmObjcopy": ([Arguments.cross_compile + "objcopy", "--version"], True),
        "Vivado": ([Arguments.vivado, "-version"], False),
    }
    Tools = {}
    Missing = []
    for Name, (Command, Required) in Commands.items():
        Executable = shutil.which(Command[0])
        Record = {"path": Executable, "required": Required, "available": False}
        if Executable:
            try:
                Result = subprocess.run(
                    [Executable, *Command[1:]], capture_output=True, text=True,
                    timeout=30, check=False,
                )
                Lines = (Result.stdout + Result.stderr).strip().splitlines()
                Record.update(available=Result.returncode == 0,
                              version=Lines[0] if Lines else "", exit_code=Result.returncode)
            except subprocess.TimeoutExpired:
                Record["error"] = "version query timed out"
        if Required and not Record["available"]:
            Missing.append(Name)
        Tools[Name] = Record
        print(f"{Name}: {Record.get('version') or Executable or 'not found'}")
    Destination = Root / "workspace" / "configure" / "Tools.json"
    Destination.parent.mkdir(parents=True, exist_ok=True)
    Destination.write_text(json.dumps(Tools, indent=2) + "\n")
    if Missing:
        raise ValueError("Required build tools unavailable: " + ", ".join(Missing))
    print(f"CONFIGURE PASS: {Destination.relative_to(Root)}")


def Clean(DryRun):
    # Only explicit output roots are eligible; source and submit are excluded.
    Directory = Root / "workspace"
    if Directory.is_symlink() or Directory.resolve() != Directory:
        raise ValueError(f"Refuse redirected output directory: {Directory}")
    Targets = []
    if Directory.is_dir():
        Targets = [File for File in Directory.iterdir() if File.name != "README.md"]
    for File in Targets:
        if File.parent.resolve() != File.parent:
            raise ValueError(f"Refuse redirected output parent: {File.parent}")
    Removed = 0
    Allocated = 0
    for File in Targets:
        if not File.exists() and not File.is_symlink():
            continue
        Entries = File.rglob("*") if File.is_dir() and not File.is_symlink() else [File]
        Allocated += sum(Entry.lstat().st_blocks * 512 for Entry in Entries)
        print(f"{'Would remove' if DryRun else 'Remove'} {File.relative_to(Root)}")
        if not DryRun:
            if File.is_dir() and not File.is_symlink():
                shutil.rmtree(File)
            else:
                File.unlink()
        Removed += 1
    print(f"CLEAN {'PREVIEW' if DryRun else 'PASS'}: {Removed} output entries, "
          f"{Allocated / (1024 ** 3):.3f} GiB {'selected' if DryRun else 'removed'}")


def Main():
    Parser = argparse.ArgumentParser(description=__doc__)
    Parser.add_argument("action", choices=("check", "configure", "clean"))
    Parser.add_argument("--dry-run", action="store_true")
    Parser.add_argument("--cross-compile", default="arm-none-eabi-")
    Parser.add_argument("--vivado", default="vivado")
    Arguments = Parser.parse_args()
    try:
        if Arguments.action == "check":
            CheckStructure()
        elif Arguments.action == "clean":
            Clean(Arguments.dry_run)
        else:
            Configure(Arguments)
    except (OSError, ValueError, KeyError) as Error:
        print(f"PROJECT ERROR: {Error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(Main())
