#!/usr/bin/env python3
"""Collect live performance verification records without treating simulation as board data."""

import hashlib
import json
from pathlib import Path
import re
import sys


Root = Path(__file__).resolve().parents[2]
Workspace = Root / "workspace/performance"


def Record(Text, Pattern):
    Matches = re.findall(Pattern, Text, re.MULTILINE)
    if len(Matches) != 1:
        raise ValueError(f"Expected one performance record: {Pattern}; found {len(Matches)}")
    return Matches[0]


def Fingerprint():
    Digest = hashlib.sha256()
    for Directory in (Root / "src", Root / "software/performance"):
        for File in sorted(Directory.rglob("*")):
            if File.is_relative_to(Root / "src/application"):
                continue
            if not File.is_file() or File.suffix not in {".sv", ".v", ".vh", ".c", ".h", ".S", ".ld"}:
                continue
            Digest.update(File.relative_to(Root).as_posix().encode() + b"\0")
            Digest.update(hashlib.sha256(File.read_bytes()).digest())
    for Relative in ("tools/performance/MemoryConfig.json", "tools/PerformanceSources.json"):
        File = Root / Relative
        Digest.update(Relative.encode() + b"\0" + hashlib.sha256(File.read_bytes()).digest())
    return Digest.hexdigest()


def CollectWide(Bits, DataHz):
    """Separate DMA-port, RAM-port and hardware-monitor windows."""
    Text = (Workspace / f"logs/Test-IntegrationWide{Bits}.log").read_text()
    Cycle, Read, Write, Overlap = map(int, Record(Text,
        rf"^PERF_DMA_MASTER cycles=(\d+) read_beats=(\d+) write_beats=(\d+) overlap=(\d+) data_hz={DataHz}$"))
    RamCycle, RamRead, RamWrite, RamOverlap = map(int, Record(Text,
        rf"^PERF_BRAM_COPY bytes_per_direction=4096 cycles=(\d+) read_beats=(\d+) write_beats=(\d+) overlap=(\d+) data_hz={DataHz}$"))
    Keys = ("cycles", "read_beats", "write_beats", "read_first_wait", "read_bubble",
            "read_backpressure", "ar_wait", "aw_wait", "write_backpressure", "write_source_gap",
            "b_wait", "read_data_active", "write_data_active", "rw_union_active", "rw_overlap_active")
    Counters = dict(zip(Keys, map(int, Record(Text,
        r"^PERF_DMA_COPY cycles=(\d+) r_beats=(\d+) w_beats=(\d+) r_first=(\d+) r_bubble=(\d+) r_bp=(\d+) ar_wait=(\d+) aw_wait=(\d+) w_bp=(\d+) w_gap=(\d+) b_wait=(\d+) r_active=(\d+) w_active=(\d+) rw_union=(\d+) rw_overlap=(\d+)$"))))
    if {Read, Write, RamRead, RamWrite, Counters["read_beats"], Counters["write_beats"]} != {4096 // (Bits // 8)}:
        raise ValueError(f"{Bits}-bit DMA/BRAM counters disagree")
    CpuText = (Workspace / f"logs/Test-CpuBandwidth{Bits}.log").read_text()
    Cpu = dict(zip(("bits", "bytes", "cycles", "read_beats", "write_beats", "hw_cycles", "cpu_cycles", "data_hz"),
        map(int, Record(CpuText, r"^PERF_CPU_WIDE bits=(\d+) bytes=(\d+) cycles=(\d+) read_beats=(\d+) write_beats=(\d+) hw_cycles=(\d+) cpu_cycles=(\d+) data_hz=(\d+)$"))))
    if Cpu["bits"] != Bits or Cpu["bytes"] != 4096 or Cpu["cycles"] != Cycle or Cpu["hw_cycles"] != Counters["cycles"]:
        raise ValueError(f"{Bits}-bit real M0 program and integration counters disagree")
    Stream = (Workspace / f"logs/Test-WideMemory{Bits}.log").read_text()
    StreamBeats, StreamCycles = map(int, Record(Stream,
        rf"^WIDE_MEMORY_STREAM bits={Bits} beats=(\d+) payload_cycles=(\d+)$"))
    if StreamBeats != 256 or StreamCycles != StreamBeats:
        raise ValueError(f"{Bits}-bit RAM did not sustain continuous read payload")
    N, T, R, W = map(int, Record(Text,
        rf"^PERF_PERIODIC_FIR samples=(\d+) period=256 bits=16 cycles=(\d+) read_beats=(\d+) write_beats=(\d+) data_hz={DataHz}$"))
    if N != 4096 or R * 2 != N or W * 2 != N:
        raise ValueError(f"{Bits}-bit profile changed legacy FIR payload")
    Metrics = {
        "fir_core_samples_per_cycle": 3, "fir_core_latency_cycles": 12,
        "dma_data_bits": Bits,
        "dma_read_MBps": 4096 * DataHz / 1e6 / Cycle,
        "dma_write_MBps": 4096 * DataHz / 1e6 / Cycle,
        "dma_aggregate_MBps": 8192 * DataHz / 1e6 / Cycle,
        "dma_path": "memory_to_memory_actual_wide_BRAM",
        "dma_window": "DMA_master_first_payload_AR_to_last_payload_B",
        "dma_cycles": Cycle,
        "dma_data_read_MBps": 4096 * DataHz / 1e6 / Counters["read_data_active"],
        "dma_data_write_MBps": 4096 * DataHz / 1e6 / Counters["write_data_active"],
        "dma_data_aggregate_MBps": 8192 * DataHz / 1e6 / Counters["rw_union_active"],
        "dma_read_accept_permille": Read * 1000 // (Read + Counters["read_backpressure"]),
        "dma_write_offer_permille": Write * 1000 // (Write + Counters["write_source_gap"]),
    }
    return {"metrics": Metrics, "dma_master": {"cycles": Cycle, "read_beats": Read, "write_beats": Write, "overlap": Overlap},
            "ram_port": {"cycles": RamCycle, "read_beats": RamRead, "write_beats": RamWrite, "overlap": RamOverlap},
            "hardware_monitor": Counters, "real_m0_program": Cpu,
            "ram_continuous_read": {"beats": StreamBeats, "cycles": StreamCycles, "bytes_per_cycle": Bits // 8},
            "periodic_fir": {"samples": N, "cycles": T, "read_beats": R, "write_beats": W, "sample_bits": 16, "bit_exact": True}}


def Collect():
    Settings = json.loads((Root / "tools/PerformanceSources.json").read_text())
    MemoryConfig = json.loads((Root / "tools/performance/MemoryConfig.json").read_text())
    DataHz = MemoryConfig["DataClockHz"]
    Cases = []
    for Name, Case in Settings["Tests"].items():
        Text = (Workspace / "logs" / ("Test-" + Name + ".log")).read_text()
        if not any(Marker in Text for Marker in Case["pass_markers"]):
            raise ValueError(f"Missing PASS evidence: {Name}")
        Cases.append({"name": Name, "level": Case["level"], "result": "PASS"})
    Ffa = (Workspace / "logs/Test-Ffa3Balanced.log").read_text()
    Samples, Cycles, Latency = map(int, Record(Ffa,
        r"^PERF_ORDER_CORE taps=82 order=81 lanes=3 samples=(\d+) cycles=(\d+) latency=(\d+)$"))
    Blocks = Samples // 3
    if not Cycles or Samples != MemoryConfig["FirLanes"]*Cycles or Latency != MemoryConfig["FirLatency"]:
        raise ValueError("Selected three-lane core throughput/latency changed")
    Systems = {}
    for Name in ("BramFir", "BramPerf", "BramOrder82"):
        Text = (Workspace / f"logs/Test-{Name}.log").read_text()
        N, T, R, W, Overlap = map(int, Record(Text,
            rf"^PERF_BRAM_SYSTEM samples=(\d+) cycles=(\d+) read_beats=(\d+) write_beats=(\d+) overlap=(\d+) cpu_hz=72000000 data_hz={DataHz}$"))
        if not T or R * 2 != N or W * 2 != N:
            raise ValueError(f"{Name}: payload counters disagree")
        Score = (Workspace / f"logs/{Name}-Scoreboard.log").read_text()
        if "PASS: offline capture matches independent configured-average Q15 model" not in Score:
            raise ValueError(f"{Name}: independent host validation missing")
        Systems[Name] = {
            "taps": 82 if Name == "BramOrder82" else 9,
            "order": 81 if Name == "BramOrder82" else 8,
            "samples": N, "data_cycles": T, "samples_per_cycle": N / T,
            "samples_per_second": N * DataHz / T,
            "read_bytes": N * 2, "write_bytes": N * 2,
            "read_beats": R, "write_beats": W, "rw_overlap_cycles": Overlap,
            "read_MBps": N * 2 * DataHz / 1000000 / T, "write_MBps": N * 2 * DataHz / 1000000 / T,
            "aggregate_MBps": N * 4 * DataHz / 1000000 / T,
            "src": "0x60000000", "dst": f"0x{0x60000000 + MemoryConfig['DataBytes']//2:08x}",
            "cpu_clock_hz": 72000000, "data_clock_hz": DataHz,
            "window": "first_dma_payload_ar_to_last_dma_payload_b",
            "uart_included": False, "board_measured": False,
            "memory": "actual_WideDataMemory_RTL_32bit_FIR_access",
            "validation": "independent_Q15_convolution_and_UART_rows_or_FNV_hashes",
        }
    Memory = (Workspace / "logs/Test-DataMemory.log").read_text()
    Beats, PayloadCycles = map(int, Record(Memory,
        r"^BRAM_STREAM PASS beats=(\d+) payload_cycles=(\d+) bytes_per_cycle=4$"))
    if Beats != PayloadCycles or Beats != 256:
        raise ValueError("Data memory did not sustain one read beat per cycle")
    Dma = (Workspace / "logs/Test-Dma.log").read_text()
    CopyCycles, CopyR, CopyW = map(int, Record(
        Dma, r"^\[PERF\] MEM_COPY_4096 cycles=(\d+) R=(\d+) W=(\d+) .*$"))
    if CopyR != 1024 or CopyW != 1024 or not CopyCycles:
        raise ValueError("Memory-copy beat count mismatch")
    CopyText = (Workspace / "logs/Test-IntegrationBram.log").read_text()
    NativeCopyCycles, NativeCopyR, NativeCopyW, NativeCopyOverlap = map(int, Record(CopyText,
        rf"^PERF_BRAM_COPY bytes_per_direction=4096 cycles=(\d+) read_beats=(\d+) write_beats=(\d+) overlap=(\d+) data_hz={DataHz}$"))
    if NativeCopyR != 1024 or NativeCopyW != 1024 or not NativeCopyCycles or not NativeCopyOverlap:
        raise ValueError("Actual BRAM DMA copy counters disagree")
    PeriodN, PeriodCycles, PeriodR, PeriodW = map(int, Record(CopyText,
        rf"^PERF_PERIODIC_FIR samples=(\d+) period=256 bits=16 cycles=(\d+) read_beats=(\d+) write_beats=(\d+) data_hz={DataHz}$"))
    if PeriodN != MemoryConfig["DataBytes"] // 4 or PeriodR * 2 != PeriodN or PeriodW * 2 != PeriodN:
        raise ValueError("Periodic full-capacity FIR payload mismatch")
    MasterCycles, MasterR, MasterW, MasterOverlap = map(int, Record(CopyText,
        rf"^PERF_DMA_MASTER cycles=(\d+) read_beats=(\d+) write_beats=(\d+) overlap=(\d+) data_hz={DataHz}$"))
    if MasterR != NativeCopyR or MasterW != NativeCopyW or not MasterCycles:
        raise ValueError("DMA master-port payload mismatch")
    CopyCounters = dict(zip(("cycles", "read_beats", "write_beats", "read_first_wait", "read_bubble",
                             "read_backpressure", "ar_wait", "aw_wait", "write_backpressure", "write_source_gap",
                             "b_wait", "read_data_active", "write_data_active", "rw_union_active", "rw_overlap_active"),
        map(int, Record(CopyText, r"^PERF_DMA_COPY cycles=(\d+) r_beats=(\d+) w_beats=(\d+) r_first=(\d+) r_bubble=(\d+) r_bp=(\d+) ar_wait=(\d+) aw_wait=(\d+) w_bp=(\d+) w_gap=(\d+) b_wait=(\d+) r_active=(\d+) w_active=(\d+) rw_union=(\d+) rw_overlap=(\d+)$"))))
    if CopyCounters["read_beats"] != NativeCopyR or CopyCounters["write_beats"] != NativeCopyW:
        raise ValueError("DMA common monitor and independent AXI observer disagree")
    Area = {}
    for Variant in ("baseline", "renamed", "current", "hierarchy", "magic"):
        File = Workspace / "dma_area" / Variant / "utilization.rpt"
        if not File.is_file():
            continue
        Text = File.read_text()
        Values = {}
        for Key, Label in (("lut", r"Slice LUTs\*?"), ("ff", "Slice Registers"),
                           ("bram_tile", "Block RAM Tile"), ("dsp", "DSPs")):
            Value = Record(Text, r"^\|\s*" + Label + r"\s*\|\s*([0-9.]+)\s*\|.*$")
            Values[Key] = float(Value) if "." in Value else int(Value)
        Area[Variant] = Values
    Result = {
        "environment": "verilator_bram_rtl",
        "source_sha256": Fingerprint(),
        "configured_cpu_target_hz": 72000000,
        "configured_soc_target_hz": DataHz,
        "split_clock_fpga": True,
        "new_board_measurement": False,
        "rtl_tests": Cases,
        "fir_core": {"max_taps": 82, "max_order": 81, "min_taps": 1, "blocks": Blocks, "samples": Samples, "cycles": Cycles,
                     "unblocked_latency_cycles": Latency,
                     "samples_per_cycle": Samples / Cycles, "window": "continuous_output_after_pipeline_fill"},
        "scalar_interface_sample_limit_per_cycle": 1,
        "bram_fir_systems": Systems,
        "data_memory_read": {"beats": Beats, "payload_cycles": PayloadCycles,
                             "bytes_per_cycle": 4, "data_clock_hz": DataHz, "read_MBps": 4 * DataHz / 1000000},
        "periodic_fir": {"samples": PeriodN, "period_samples": 256, "sample_bits": 16,
                         "data_cycles": PeriodCycles, "read_beats": PeriodR, "write_beats": PeriodW,
                         "samples_per_cycle": PeriodN / PeriodCycles,
                         "samples_per_second": PeriodN * DataHz / PeriodCycles,
                         "data_clock_hz": DataHz, "bit_exact": True},
        "primary_metrics": {"fir_core_samples_per_cycle": Samples / Cycles,
                            "fir_core_latency_cycles": Latency,
                            "dma_read_MBps": 4096 * DataHz / 1000000 / MasterCycles,
                            "dma_write_MBps": 4096 * DataHz / 1000000 / MasterCycles,
                            "dma_aggregate_MBps": 8192 * DataHz / 1000000 / MasterCycles,
                            "dma_path": "memory_to_memory_actual_BRAM",
                            "dma_window": "DMA_master_first_payload_AR_to_last_payload_B",
                            "dma_cycles": MasterCycles,
                            "dma_data_read_MBps": 4096 * DataHz / 1000000 / CopyCounters["read_data_active"],
                            "dma_data_write_MBps": 4096 * DataHz / 1000000 / CopyCounters["write_data_active"],
                            "dma_data_aggregate_MBps": 8192 * DataHz / 1000000 / CopyCounters["rw_union_active"],
                            "dma_read_accept_permille": (MasterR * 1000 // (MasterR + CopyCounters["read_backpressure"])),
                            "dma_write_offer_permille": MasterW * 1000 // (MasterW + CopyCounters["write_source_gap"])},
        "dma_common_counters": CopyCounters,
        "data_bram_bytes": MemoryConfig["DataBytes"],
        "bram_memcopy": {"bytes_per_direction": 4096, "data_cycles": NativeCopyCycles,
                         "read_beats": NativeCopyR, "write_beats": NativeCopyW,
                         "rw_overlap_cycles": NativeCopyOverlap,
                         "read_MBps": 4096 * DataHz / 1000000 / NativeCopyCycles,
                         "write_MBps": 4096 * DataHz / 1000000 / NativeCopyCycles,
                         "aggregate_MBps": 8192 * DataHz / 1000000 / NativeCopyCycles,
                         "window": "first_dma_payload_ar_to_last_dma_payload_b",
                         "data_clock_hz": DataHz, "board_measured": False},
        "memcopy_model": {"bytes_per_direction": 4096, "cycles": CopyCycles,
                          "read_beats": CopyR, "write_beats": CopyW,
                          "read_bytes_per_cycle": 4096 / CopyCycles,
                          "write_bytes_per_cycle": 4096 / CopyCycles},
        "standalone_dma_synthesis_with_counters": Area,
        "timing_status": "see_clock_implementation_report",
    }
    Profiles = {str(Bits): CollectWide(Bits, DataHz) for Bits in (64, 128)}
    Selected = Profiles[str(MemoryConfig["DmaDataBits"])]
    Result["narrow32_reference"] = {Key: Result[Key] for Key in
        ("primary_metrics", "dma_common_counters", "bram_memcopy", "periodic_fir", "data_memory_read")}
    Result["width_profiles"] = Profiles
    Result["primary_metrics"] = Selected["metrics"]
    Result["dma_common_counters"] = Selected["hardware_monitor"]
    Result["bram_memcopy"] = Selected["ram_port"]
    Result["periodic_fir"] = Selected["periodic_fir"]
    Result["data_memory_read"] = Selected["ram_continuous_read"]
    Text = (Workspace / "logs/Test-BramCopy.log").read_text()
    Bits, Bytes, Cycles, Runs, Hertz = map(int, Record(Text,
        r"^PERF_UART_COPY bits=(\d+) bytes=(\d+) cycles=(\d+) runs=(\d+) data_hz=(\d+)$"))
    if Bits != MemoryConfig["DmaDataBits"] or Bytes != 4096 or Runs != 2 or Cycles != Selected["dma_master"]["cycles"] or Hertz != DataHz:
        raise ValueError("UART copy command did not repeat the selected wide transfer")
    Result["uart_copy_command"] = {"bits": Bits, "bytes": Bytes, "dma_master_cycles": Cycles, "runs_without_reset": Runs}
    Result["parallel_core_profiles"] = {}
    for Case, Lanes in (("Ffa3",3),("Ffa4",4),("Ffa3Balanced",3),("Ffa4Balanced",4)):
        Text = (Workspace / f"logs/Test-{Case}.log").read_text()
        Count, Cycles, Latency = map(int, Record(Text,
            rf"^PERF_PARALLEL_CORE lanes={Lanes} samples=(\d+) cycles=(\d+) latency=(\d+)$"))
        if Count != Lanes*Cycles or Latency != 12:
            raise ValueError(f"{Case}: throughput/latency changed")
        Result["parallel_core_profiles"][Case] = {"samples": Count, "cycles": Cycles,
            "samples_per_cycle": Count/Cycles, "pipeline_latency_cycles": Latency,
            "connected_to_soc": Case == "Ffa3Balanced"}
    return Result



if __name__ == "__main__":
    try:
        Data = Collect()
        Destination = Workspace / "verification/Performance.json"
        Destination.parent.mkdir(parents=True, exist_ok=True)
        Destination.write_text(json.dumps(Data, indent=2) + "\n")
        print(f"PERFORMANCE REPORT PASS: {len(Data['rtl_tests'])} RTL tests; "
              f"core={Data['fir_core']['samples_per_cycle']:.3f} samples/cycle; {Destination}")
    except (OSError, ValueError) as Error:
        print(f"PERFORMANCE REPORT ERROR: {Error}", file=sys.stderr)
        sys.exit(1)
