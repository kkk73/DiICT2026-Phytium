#!/usr/bin/env python3
"""Collect clock implementation evidence; failing timing remains a failing result."""

import argparse
import hashlib
import json
from pathlib import Path
import re
import runpy
import xml.etree.ElementTree as Xml


Root = Path(__file__).resolve().parents[2]
Workspace = Root / "workspace/performance"
Resources = runpy.run_path(str(Root / "tools/performance/ReportSystemResources.py"))


def Summary(File, Setup=True):
    Label = "WNS" if Setup else "WHS"
    Total = "TNS" if Setup else "THS"
    Match = re.search(
        rf"{Label}\(ns\)\s+{Total}\(ns\)[^\n]*\n[^\n]*\n\s*"
        r"(-?[0-9.]+)\s+(-?[0-9.]+)\s+(\d+)", File.read_text())
    if not Match:
        raise ValueError(f"Missing {Label} summary: {File}")
    return {"slack_ns": float(Match[1]), "total_slack_ns": float(Match[2]),
            "failing_endpoints": int(Match[3])}


def BuildSources(Base):
    Manifest = json.loads((Root / "tools/PerformanceSources.json").read_text())
    Files = [Root / Name for Name in Manifest["Cpu"]]
    Files += list((Root / "src/performance/fpga").glob("*.sv"))
    ByName = {File.name: File for File in Files}
    Digest = hashlib.sha256()
    Changed = []
    for Copy in sorted((Base / "rtl_relaxed").iterdir()):
        Text = Copy.read_text()
        Digest.update(Copy.name.encode() + b"\0" + hashlib.sha256(Copy.read_bytes()).digest())
        Current = ByName.get(Copy.name)
        if Current is None or re.sub(r"`default_nettype[ \t]+none", "`default_nettype wire", Current.read_text()) != Text:
            Changed.append(Copy.name)
    return {"build_rtl_sha256": Digest.hexdigest(), "current_rtl_matches_build": not Changed,
            "changed_rtl_files": Changed}


def Collect(Run, MinRun=None):
    Base = Workspace / "fpga" / Run
    Prefix = "fpga_bram" if (Base / "fpga_bram_timing.rpt").exists() else "fpga_ddr"
    IsBram = Prefix == "fpga_bram"
    Project = next(Base.glob("*.xpr"))
    Generics = {Node.attrib["Name"]: Node.attrib["Val"] for Node in Xml.parse(Project).iter("Generic")}
    Firmware = Path(Generics["ProgramHex"])
    Timing = Base / f"{Prefix}_timing.rpt"
    Hold = Base / f"{Prefix}_timing_hold.rpt"
    Cdc = (Base / f"{Prefix}_cdc.rpt").read_text()
    CdcCounts = {Code: {"severity": Severity, "count": int(Count)}
                 for Code, Severity, Count in re.findall(
                     r"^(CDC-\d+)\s+(Info|Warning|Critical)\s+(\d+)\s", Cdc, re.MULTILINE)}
    Critical = sum(Row["count"] for Row in CdcCounts.values() if Row["severity"] == "Critical")
    Text = Timing.read_text()
    Domains = {}
    for Label, Clock in (("cpu", "clk_out1_soc_clk_wiz"), ("data", "clk_out2_soc_clk_wiz")):
        Match = re.search(r"^\s+" + Clock + r"\s+(-?[0-9.]+)\s+(-?[0-9.]+)\s+(\d+)\s", Text, re.MULTILINE)
        if not Match:
            raise ValueError(f"Missing {Label} clock setup summary")
        Domains[Label] = {"setup_ns": float(Match[1]), "tns_ns": float(Match[2]),
                          "failing_endpoints": int(Match[3])}
    Skew = [float(Value) for Value in re.findall(
        r"^Slack \((?:MET|VIOLATED)\)\s*:\s*(-?[0-9.]+)ns",
        (Base / f"{Prefix}_bus_skew.rpt").read_text(), re.MULTILINE)]
    Checks = (Base / f"{Prefix}_check_timing.rpt").read_text()
    InternalNames = ("no_clock", "multiple_clock", "generated_clocks",
                     "unconstrained_internal_endpoints", "loops", "latch_loops")
    InternalPassed = all(re.search(r"checking " + Name + r" \(0\)", Checks) for Name in InternalNames)
    Setup = Summary(Timing)
    Minimum = Summary(Hold, Setup=False)
    Data = {
        "part": "xc7a100tfgg484-2L", "vivado": "2023.2", "top": "FpgaBramTop" if IsBram else "FpgaDdrTop",
        "run": Run, "stage": "routed", "cpu_target_hz": 72000000,
        "data_target_hz": json.loads((Root / "tools/performance/MemoryConfig.json").read_text())["DataClockHz"], "ddr_phy_changed": False,
        "includes_cpu": True, "includes_mig": not IsBram, "counters_enabled": Generics["EnablePerfCounters"] == "1",
        "rom_bytes": 16384, "sram_bytes": 16384,
        "data_bram_bytes": int(Generics["DataBytes"]) if IsBram else 0,
        "dma_data_bits": int(Generics.get("WideDataBits",32)),
        "build_parameters": Generics,
        "firmware_sha256": hashlib.sha256(Firmware.read_bytes()).hexdigest(),
        "current_source_sha256": runpy.run_path(str(Root / "tools/performance/ReportPerformance.py"))["Fingerprint"](),
        **BuildSources(Base),
        "setup": Setup, "hold": Minimum, "domains": Domains,
        "cdc": CdcCounts, "critical_cdc": Critical,
        "bus_skew_paths": len(Skew), "minimum_bus_skew_slack_ns": min(Skew) if Skew else None,
        "internal_clock_checks_passed": bool(InternalPassed),
        "target_met": Setup["slack_ns"] >= 0 and Minimum["slack_ns"] >= 0 and
                      Critical == 0 and bool(Skew) and min(Skew) >= 0 and bool(InternalPassed),
        "resources_synthesis": Resources["Utilization"](Base / f"{Prefix}_utilization_synth.rpt"),
        "resources_route": Resources["Utilization"](Base / f"{Prefix}_utilization.rpt"),
        "modules_synthesis": Resources["Hierarchy"](Base / f"{Prefix}_hierarchy_synth.rpt"),
        "board_tested": False, "bit_generated": (Base / f"{Prefix}.bit").is_file(),
    }
    if MinRun:
        MinBase = Workspace / "fpga" / MinRun
        Data["counters_off_synthesis"] = Resources["Utilization"](MinBase / f"{Prefix}_utilization_synth.rpt")
        Data["counters_off_build"] = BuildSources(MinBase)
    return Data


def Main():
    Parser = argparse.ArgumentParser()
    Parser.add_argument("--run", default="clock_bram")
    Parser.add_argument("--min-run")
    Arguments = Parser.parse_args()
    Data = Collect(Arguments.run, Arguments.min_run)
    Destination = Workspace / "verification/ClockImplementation.json"
    Destination.parent.mkdir(parents=True, exist_ok=True)
    Destination.write_text(json.dumps(Data, indent=2) + "\n")
    print(f"CLOCK REPORT target_met={Data['target_met']} setup_ns={Data['setup']['slack_ns']} "
          f"hold_ns={Data['hold']['slack_ns']} critical_cdc={Data['critical_cdc']}: {Destination}")


if __name__ == "__main__":
    Main()
