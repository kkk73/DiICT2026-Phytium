#!/usr/bin/env python3
"""Summarize full CPU/BRAM SoC synthesis, with FIR/DMA counters on and off."""

import argparse
import json
from pathlib import Path
import re
import runpy
import sys


Root = Path(__file__).resolve().parents[2]
Workspace = Root / "workspace/performance"
Modules = {
    "cpu_core": ("UCpu", "CpuLogicWrapper"),
    "cpu_axi": ("UAhbAxi", "AhbAxiBridge"),
    "cpu_monitor": ("GDebugMonitor.UBusMonitor", "CpuMonitor"),
    "dma": ("UDma", "DmaController"),
    "dma_fir_pipe": ("UFpPipe", "DmaFirPipeline"),
    "dma_memory_pipe": ("UMemPipe", "DmaMemoryPipeline"),
    "dma_csr": ("UCsrBus", "DmaCsrBus"),
    "fir": ("UFir", "FirEndpoint"),
    "fir_core": ("UFfa2", "FirFfa2"),
    "crossbar": ("UCrossbar", "AxiCrossbar"),
    "rom": ("GRom.URom", "AxiRom"),
    "cpu_memory_bus": ("GSplitCpu.ULocal", "CpuMemoryBus"),
    "cpu_local_crossbar": ("ULocalBus", "AxiBus"),
    "cpu_to_data_cdc": ("UPeripheral", "AxiAsyncBridge"),
    "data_to_cpu_cdc": ("UMemory", "AxiAsyncBridge"),
    "sram": ("USram", "AxiSram"),
    "uart": ("UUart", "Uart"),
    "apb_bridge": ("UApbBridge", "AxiApbBridge"),
    "ddr": ("UDdr", "DdrController"),
    "mig": ("UMig", "mig_ddr3"),
    "ddr_clock_converter": ("UAxiCdc", "ddr3_axi_cdc"),
}


def Utilization(File):
    Text = File.read_text()
    Values = {}
    for Key, Label in (("lut", r"Slice LUTs\*?"), ("ff", "Slice Registers"),
                       ("bram_tile", "Block RAM Tile"), ("dsp", "DSPs")):
        Match = re.search(r"^\|\s*" + Label + r"\s*\|\s*([0-9.]+)\s*\|", Text, re.MULTILINE)
        if Match is None:
            raise ValueError(f"Missing {Key} in {File}")
        Values[Key] = float(Match[1]) if "." in Match[1] else int(Match[1])
    return Values


def Hierarchy(File):
    IsBram = "fpga_bram" in File.name
    Selected = {Name: Spec for Name, Spec in Modules.items() if not IsBram or Name not in {"ddr", "mig", "ddr_clock_converter"}}
    if IsBram:
        if "WideDataMemory" in File.read_text():
            Selected["data_memory"] = ("UMemory", "WideDataMemory")
            Selected["data_bus"] = ("UDataBus", "WideMemoryBus")
        else:
            Selected["data_memory"] = ("UMemory", "AxiDataMemory")
            Selected["data_storage"] = ("UStorage", "SramStorage")
    if "FirScalar" in File.read_text():
        Selected["fir_core"] = ("UCore", "FirParallel")
    Rows = []
    for Line in File.read_text().splitlines():
        Raw = Line.split("|")[1:-1]
        Fields = [Field.strip() for Field in Raw]
        if len(Fields) == 10 and Fields[2].isdigit():
            Indent = len(Raw[0]) - len(Raw[0].lstrip())
            Rows.append((Fields[0], Fields[1], Indent, {
                "lut": int(Fields[2]), "ff": int(Fields[6]),
                "bram_tile": int(Fields[7]) + int(Fields[8]) / 2,
                "dsp": int(Fields[9]),
            }))
    Result = {}
    for Name, (Instance, Module) in Selected.items():
        Matches = [Row for Row in Rows if Row[0] == Instance and
                   (Row[1] == Module or Row[1].startswith(Module + "_"))]
        if not Matches:
            raise ValueError(f"Missing module {Name}: {Instance}/{Module} in {File}")
        # Local and data crossbars share an instance name. The shallower one is the data crossbar.
        Result[Name] = min(Matches, key=lambda Row: Row[2])[3]
    for Name, Instance, Module in (("dma_registers", "URegisters", "DmaRegisters"),
                                   ("dma_monitor", "UMonitor", "DmaMonitor")):
        Matches = [Row for Row in Rows if Row[0] == Instance and
                   (Row[1] == Module or Row[1].startswith(Module + "_"))]
        if Matches:
            Result[Name] = min(Matches, key=lambda Row: Row[2])[3]
    return Result


def Timing(File):
    Match = re.search(
        r"WNS\(ns\)\s+TNS\(ns\)[^\n]*\n[^\n]*\n\s*"
        r"(-?[0-9.]+)\s+(-?[0-9.]+)\s+(\d+)", File.read_text())
    if Match is None:
        raise ValueError(f"Missing synthesis timing summary in {File}")
    return {"wns_ns": float(Match[1]), "tns_ns": float(Match[2]),
            "failing_endpoints": int(Match[3]), "routed": False}


def Main():
    Parser = argparse.ArgumentParser()
    Parser.add_argument("--on-run", default="bram_synth_perf")
    Parser.add_argument("--off-run", default="bram_synth_min")
    Arguments = Parser.parse_args()
    Profiles = {}
    for Name, Directory in (("counters_on", Arguments.on_run), ("counters_off", Arguments.off_run)):
        Base = Workspace / "fpga" / Directory
        Profiles[Name] = {
            "run": Directory,
            "total": Utilization(Base / "fpga_bram_utilization_synth.rpt"),
            "modules": Hierarchy(Base / "fpga_bram_hierarchy_synth.rpt"),
            "timing": Timing(Base / "fpga_bram_timing_synth.rpt"),
        }
    SourceFingerprint = runpy.run_path(str(Root / "tools/performance/ReportPerformance.py"))["Fingerprint"]()
    Data = {
        "part": "xc7a100tfgg484-2L", "vivado": "2023.2",
        "top": "FpgaBramTop", "stage": "synthesis", "routed": False,
        "requested_cpu_clock_hz": 72000000,
        "requested_soc_clock_hz": json.loads((Root / "tools/performance/MemoryConfig.json").read_text())["DataClockHz"],
        "split_clock": True,
        "includes_cpu": True, "includes_ddr_mig": False,
        "cpu_debug_monitor_enabled_in_both": True,
        "source_sha256": SourceFingerprint,
        "rom_bytes": 16384, "sram_bytes": 16384,
        "data_bram_bytes": json.loads((Root / "tools/performance/MemoryConfig.json").read_text())["DataBytes"],
        "profiles": Profiles,
        "counters_on_minus_off": {
            Key: Profiles["counters_on"]["total"][Key] - Profiles["counters_off"]["total"][Key]
            for Key in ("lut", "ff", "bram_tile", "dsp")
        },
    }
    Destination = Workspace / "verification/SystemResources.json"
    Destination.parent.mkdir(parents=True, exist_ok=True)
    Destination.write_text(json.dumps(Data, indent=2) + "\n")
    print(json.dumps({Name: Profile["total"] for Name, Profile in Profiles.items()}))
    print(f"SYSTEM RESOURCES PASS: {Destination}")


if __name__ == "__main__":
    try:
        Main()
    except (OSError, ValueError, KeyError) as Error:
        print(f"SYSTEM RESOURCES ERROR: {Error}", file=sys.stderr)
        sys.exit(1)
