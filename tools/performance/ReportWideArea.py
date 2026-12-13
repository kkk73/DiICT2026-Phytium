#!/usr/bin/env python3
"""Read both live width synthesis runs; routing is reported separately."""

import json
from pathlib import Path
import runpy
import xml.etree.ElementTree as Xml

Root = Path(__file__).resolve().parents[2]
Workspace = Root / "workspace/performance"
Resources = runpy.run_path(str(Root / "tools/performance/ReportSystemResources.py"))


def Collect():
    Profiles = {}
    for Bits in (64, 128):
        Base = Workspace / f"fpga/wide{Bits}_synth"
        Project = next(Base.glob("*.xpr"))
        Parameters = {Node.attrib["Name"]: Node.attrib["Val"] for Node in Xml.parse(Project).iter("Generic")}
        if int(Parameters["WideDataBits"]) != Bits or Parameters["EnablePerfCounters"] != "1":
            raise ValueError(f"Unexpected synthesis parameters: {Base}")
        Profiles[str(Bits)] = {
            "stage": "synthesis", "includes_cpu": True, "board_measured": False,
            "parameters": Parameters,
            "resources": Resources["Utilization"](Base / "fpga_bram_utilization_synth.rpt"),
            "modules": Resources["Hierarchy"](Base / "fpga_bram_hierarchy_synth.rpt"),
        }
    Delta = {Key: Profiles["128"]["resources"][Key] - Profiles["64"]["resources"][Key]
             for Key in Profiles["128"]["resources"]}
    return {"width_profiles": Profiles, "delta_128_minus_64": Delta,
            "selected_bits": json.loads((Root / "tools/performance/MemoryConfig.json").read_text())["DmaDataBits"],
            "note": "Both width runs are synthesis only; selected 128-bit routing is in ClockImplementation.json."}


if __name__ == "__main__":
    Data = Collect()
    File = Workspace / "verification/WideArea.json"
    File.parent.mkdir(parents=True, exist_ok=True)
    File.write_text(json.dumps(Data, indent=2) + "\n")
    print(f"WIDE AREA: 128-minus-64 {Data['delta_128_minus_64']}; {File}")
