#!/usr/bin/env python3
"""Use the same BRAM capacity in firmware, FPGA scripts and verification."""

import argparse
import json
from pathlib import Path


Root = Path(__file__).resolve().parents[2]


def ReadConfig():
    Data = json.loads((Root / "tools/performance/MemoryConfig.json").read_text())
    Size = Data["DataBytes"]
    Base = int(Data["BaseAddr"], 0)
    if Size < 4096 or Size > 262144 or Size & (Size - 1) or Base != 0x60000000:
        raise ValueError("BRAM must use 4..256 KiB, a power-of-two size and base 0x60000000")
    if Data["CpuClockHz"] != 72000000 or not 50000000 <= Data["DataClockHz"] <= 150000000 or Data["DataClockHz"] % 500000:
        raise ValueError("CPU remains 72 MHz; data clock must use 0.5 MHz steps from 50 to 150")
    if Data.get("DmaDataBits") not in (64,128):
        raise ValueError("DmaDataBits must be 64 or 128")
    if Data.get("FirLanes") != 3 or Data.get("FirLatency") != 12:
        raise ValueError("Current performance SoC uses the three-lane, twelve-cycle FIR core")
    return Base, Size


def Main():
    Parser = argparse.ArgumentParser()
    Parser.add_argument("--output", type=Path, required=True)
    Arguments = Parser.parse_args()
    Base, Size = ReadConfig()
    Settings = json.loads((Root / "tools/performance/MemoryConfig.json").read_text())
    CpuHz, DataHz = Settings["CpuClockHz"], Settings["DataClockHz"]
    BaudDiv = (DataHz + 8 * 115200) // (16 * 115200) - 1
    Arguments.output.parent.mkdir(parents=True, exist_ok=True)
    Arguments.output.write_text(
        "#ifndef BOARD_MEMORY_H\n#define BOARD_MEMORY_H\n\n"
        f"#define BOARD_MEMORY_BASE UINT32_C(0x{Base:08x})\n"
        f"#define BOARD_INPUT_ADDR UINT32_C(0x{Base:08x})\n"
        f"#define BOARD_OUTPUT_ADDR UINT32_C(0x{Base + Size // 2:08x})\n"
        f"#define BOARD_DATA_BYTES {Size}u\n"
        f"#define BOARD_MAX_SAMPLES {Size // 4}u\n"
        f"#define SOC_CLOCK_HZ {DataHz}u\n"
        f"#define SOC_CLOCK_MHZ {DataHz // 1000000}u\n"
        f"#define CPU_CLOCK_MHZ {CpuHz // 1000000}u\n"
        f"#define BOARD_BAUD_DIV {BaudDiv}u\n\n#endif\n")
    print(f"BRAM CONFIG bytes={Size} max_samples={Size // 4} output=0x{Base + Size // 2:08x}")


if __name__ == "__main__":
    Main()
