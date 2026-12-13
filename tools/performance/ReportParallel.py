#!/usr/bin/env python3
"""Collect independently routed FIR cores, not whole-SoC or board results."""

import hashlib
import json
from pathlib import Path
import re
import runpy

Root = Path(__file__).resolve().parents[2]
Workspace = Root / "workspace/performance"
Resources = runpy.run_path(str(Root / "tools/performance/ReportSystemResources.py"))
Clocks = runpy.run_path(str(Root / "tools/performance/ReportClocks.py"))


def CoreResources(File, Lanes):
    Name = "GTwo.UCore" if Lanes == 2 else "GMany.UCore"
    for Line in File.read_text().splitlines():
        Cells = [Cell.strip() for Cell in Line.split("|")[1:-1]]
        if len(Cells) == 10 and Cells[0] == Name:
            return {"lut": int(Cells[2]), "ff": int(Cells[6]),
                    "bram_tile": int(Cells[7])+int(Cells[8])/2, "dsp": int(Cells[9])}
    raise ValueError(f"Missing core hierarchy row: {File}")


def Collect():
    Rows = {}
    Cases = (("2", 2, "Ffa"), ("3", 3, "Ffa3"), ("3-balanced", 3, "Ffa3Balanced"),
             ("4", 4, "Ffa4"), ("4-balanced", 4, "Ffa4Balanced"))
    for Name, Lanes, Case in Cases:
        Base = Workspace / "parallel/fpga" / Name
        Config = json.loads((Base / "BuildConfig.json").read_text())
        if Config != {"Lanes": Lanes, "DspFirst": int("balanced" in Name), "ClockHz": 112500000, "ClockSource": "BUFGCTRL_X0Y0"}:
            raise ValueError(f"Unexpected build configuration: {Name}")
        Route = (Base / "RouteStatus.rpt").read_text()
        if not re.search(r"nets with routing errors[. ]*:\s*0\s*:", Route):
            raise ValueError(f"Unrouted or invalid nets: {Name}")
        Setup = Clocks["Summary"](Base / "TimingSetup.rpt")
        Hold = Clocks["Summary"](Base / "TimingHold.rpt", Setup=False)
        CheckText = (Base / "CheckTiming.rpt").read_text()
        InternalPass = all(re.search(r"checking " + Key + r" \(0\)", CheckText) for Key in
                           ("no_clock", "multiple_clock", "generated_clocks", "unconstrained_internal_endpoints", "loops", "latch_loops"))
        Inputs = {}
        for Copy in sorted((Base / "rtl_relaxed").glob("*.sv")):
            Relative = ("src/performance/fir/" if Copy.name == "FirFfa2.sv" else "src/performance/fir/parallel/") + Copy.name
            Current = Root / Relative
            if re.sub(r"`default_nettype[ \t]+none", "`default_nettype wire", Current.read_text()) != Copy.read_text():
                raise ValueError(f"Source changed since {Name} build: {Relative}")
            Inputs[Relative] = hashlib.sha256(Current.read_bytes()).hexdigest()
        TestText = (Workspace / f"logs/Test-{Case}.log").read_text()
        if Lanes == 2:
            if "PERF_FFA_CORE blocks=96 samples=192 cycles=96 stalls=0" not in TestText:
                raise ValueError("Missing baseline throughput test")
            Latency = 8
        else:
            Match = re.search(rf"PERF_PARALLEL_CORE lanes={Lanes} samples=(\d+) cycles=(\d+) latency=(\d+)", TestText)
            if not Match or int(Match[1]) != Lanes*int(Match[2]) or int(Match[3]) != 12:
                raise ValueError(f"Missing throughput evidence: {Case}")
            Latency = 12
        Core = CoreResources(Base / "HierarchyRoute.rpt", Lanes)
        Rows[Name] = {"lanes": Lanes, "dsp_first": "balanced" in Name,
                      "stage": "independent_core_routed", "fixture": "registered_inputs_and_outputs",
                      "clock_hz": 112500000, "clock_period_ns": 8.889, "clock_source": "BUFGCTRL_X0Y0",
                      "samples_per_cycle": Lanes, "samples_per_second": Lanes*112500000,
                      "pipeline_latency_cycles": Latency, "dsp_per_sample_per_cycle": Core["dsp"]/Lanes,
                      "setup": Setup, "hold": Hold, "internal_timing_passed": bool(InternalPass),
                      "timing_passed": Setup["slack_ns"] >= 0 and Hold["slack_ns"] >= 0 and bool(InternalPass),
                      "core_resources_route": Core,
                      "fixture_resources_route": Resources["Utilization"](Base / "UtilizationRoute.rpt"),
                      "core_resources_synthesis": CoreResources(Base / "HierarchySynth.rpt", Lanes),
                      "sources": Inputs, "test": Case, "whole_soc": False, "board_measured": False}
    Formal = json.loads((Root / "tools/verify/reports/dma-wide/Evidence.json").read_text())
    Changed = [Name for Name, Digest in Formal["sources"].items()
               if (Name.startswith("src/") or Name.startswith("software/performance/")) and
               hashlib.sha256((Root/Name).read_bytes()).hexdigest() != Digest]
    return {"profiles": Rows, "formal_soc_unchanged": not Changed, "changed_since_dma_wide": Changed,
            "note": "Independent core comparisons; inspect current SoC report for the selected core and integration results."}


if __name__ == "__main__":
    Data = Collect()
    File = Workspace / "verification/Parallel.json"
    File.parent.mkdir(parents=True, exist_ok=True)
    File.write_text(json.dumps(Data, indent=2)+"\n")
    for Name, Row in Data["profiles"].items():
        print(f"PARALLEL {Name}: {Row['core_resources_route']}; setup={Row['setup']['slack_ns']} "
              f"hold={Row['hold']['slack_ns']} passed={Row['timing_passed']}")
    if not all(Row["timing_passed"] for Row in Data["profiles"].values()):
        raise SystemExit("PARALLEL timing failed")
    print(f"PARALLEL REPORT PASS: {File}")
