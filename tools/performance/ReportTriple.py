#!/usr/bin/env python3
"""Compare the selected triple core with its saved prototype and routed SoC."""

import hashlib
import json
from pathlib import Path
import re
import runpy

Root = Path(__file__).resolve().parents[2]
Workspace = Root / "workspace/performance"
CoreTools = runpy.run_path(str(Root / "tools/performance/ReportParallel.py"))
ClockTools = runpy.run_path(str(Root / "tools/performance/ReportClocks.py"))


def Collect():
    Base = Workspace / "parallel/fpga/3-balanced"
    Before = json.loads((Root / "tools/verify/reports/parallel-fir/Parallel.json").read_text())["profiles"]["3-balanced"]
    Current = CoreTools["CoreResources"](Base / "HierarchyRoute.rpt", 3)
    Setup = ClockTools["Summary"](Base / "TimingSetup.rpt")
    Hold = ClockTools["Summary"](Base / "TimingHold.rpt", Setup=False)
    Soc = json.loads((Workspace / "verification/ClockImplementation.json").read_text())
    if Setup["slack_ns"] < 0 or Hold["slack_ns"] < 0 or not Soc["target_met"] or not Soc["current_rtl_matches_build"]:
        raise ValueError("Selected core or SoC timing/source check failed")
    Manifest = json.loads((Root / "tools/PerformanceSources.json").read_text())
    ByName = {Path(Name).name: Name for Name in Manifest["ParallelTiming"]}
    Inputs = {}
    for File in (Base / "rtl_relaxed").glob("*.sv"):
        Name = ByName[File.name]
        Live = Root / Name
        if re.sub(r"`default_nettype[ \t]+none", "`default_nettype wire", Live.read_text()) != File.read_text():
            raise ValueError(f"Standalone core source changed: {Name}")
        Inputs[Name] = hashlib.sha256(Live.read_bytes()).hexdigest()
    return {"selected_lanes": 3, "input_bits": 16, "coefficient_bits": 16,
            "core_samples_per_cycle": 3, "core_latency_cycles": 12,
            "scalar_samples_per_cycle_limit": 1,
            "before_core_routed": Before["core_resources_route"], "after_core_routed": Current,
            "core_delta": {Key: Current[Key]-Before["core_resources_route"][Key] for Key in Current},
            "core_setup": Setup, "core_hold": Hold,
            "soc_routed": Soc["resources_route"], "soc_setup": Soc["setup"], "soc_hold": Soc["hold"],
            "critical_cdc": Soc["critical_cdc"], "gray_groups": Soc["bus_skew_paths"],
            "data_clock_hz": Soc["data_target_hz"], "cpu_clock_hz": Soc["cpu_target_hz"],
            "standalone_sources": Inputs, "board_tested": False,
            "notes": "Core versus saved core uses identical registered fixture. SoC includes scalar adapter, CPU, DMA and counters."}


if __name__ == "__main__":
    Data = Collect()
    File = Workspace / "verification/Triple.json"
    File.parent.mkdir(parents=True, exist_ok=True)
    File.write_text(json.dumps(Data, indent=2)+"\n")
    print(f"TRIPLE REPORT PASS: core={Data['after_core_routed']} delta={Data['core_delta']} SoC={Data['soc_routed']}")
