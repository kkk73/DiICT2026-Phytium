#!/usr/bin/env python3
"""Validate simulation performance records and emit reproducible JSON evidence."""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

from txn_runner import TxnError, load_case


class PerfError(Exception):
    """A required performance record is missing or inconsistent."""


FIR_RE = re.compile(r"PERF_FIR_CORE cycles=(\d+) accepted=(\d+) produced=(\d+) stalls=(\d+)")
SYSTEM_RE = re.compile(r"PERF_SYSTEM case=([A-Za-z0-9_.-]+) samples=(\d+) cycles=(\d+) \(behavior DDR model\)")
DDR_PAYLOAD_RE = re.compile(
    r"PERF_DDR_PAYLOAD src=0x([0-9a-fA-F]+) dst=0x([0-9a-fA-F]+) "
    r"samples=(\d+) bytes_read=(\d+) bytes_write=(\d+) "
    r"r_beats=(\d+) w_beats=(\d+) ar=(\d+) aw=(\d+)"
)
UART_OBSERVE_RE = re.compile(
    r"PERF_UART_OBSERVE start=(\d+) end=(\d+) cycles=(\d+) "
    r"start_bytes=(\d+) bytes=(\d+) total_bytes=(\d+)"
)
INPUT_CAUSE_RE = re.compile(
    r"PERF_INPUT_CAUSE window=([a-z0-9_]+) start=(\d+) end=(\d+) cycles=(\d+) "
    r"dma_clear=(\d+) fir_core_not_ready=(\d+) other=(\d+) total=(\d+)"
)
BREAKDOWN_FIELDS = (
    "mode", "window", "start", "end", "cycles", "r_beats", "w_beats",
    "ar", "aw", "fir_in", "fir_out", "r_stall", "w_stall",
    "fin_starve", "fin_bp", "fout_starve", "fout_bp", "rfw_overlap",
    "rd_model_gap", "rf_overlap", "fw_overlap",
)
BREAKDOWN_WINDOW = "first_ddr_src_ar_to_last_ddr_dst_b"


def only_record(path: Path, prefix: str, pattern: re.Pattern[str]) -> tuple[str, ...]:
    try:
        lines = path.read_text(encoding="utf-8").splitlines()
    except OSError as exc:
        raise PerfError(f"cannot read {path}: {exc}") from exc
    matches = [line for line in lines if line.startswith(prefix)]
    if len(matches) != 1:
        raise PerfError(f"{path}: expected exactly one {prefix} record, found {len(matches)}")
    parsed = pattern.fullmatch(matches[0])
    if parsed is None:
        raise PerfError(f"{path}: malformed {prefix} record: {matches[0]}")
    return parsed.groups()


def path_records(path: Path, count: int) -> dict[str, int]:
    """Validate the measured payload path and keep UART observation separate."""
    payload_fields = only_record(path, "PERF_DDR_PAYLOAD", DDR_PAYLOAD_RE)
    src, dst = int(payload_fields[0], 16), int(payload_fields[1], 16)
    samples, read_bytes, write_bytes, read_beats, write_beats, ar, aw = map(
        int, payload_fields[2:]
    )
    uart_start, uart_end, uart_cycles, uart_start_bytes, uart_bytes, uart_total_bytes = map(
        int, only_record(path, "PERF_UART_OBSERVE", UART_OBSERVE_RE)
    )
    expected_bytes = count * 2
    expected_beats = count // 2
    if (src, dst) != (0x60001000, 0x60002000):
        raise PerfError(f"{path}: payload path is not DDR_SRC=0x60001000 to DDR_DST=0x60002000")
    if samples != count or read_bytes != expected_bytes or write_bytes != expected_bytes:
        raise PerfError(f"{path}: DDR payload byte/sample count is inconsistent")
    if (read_beats, write_beats) != (expected_beats, expected_beats) or ar <= 0 or aw <= 0:
        raise PerfError(f"{path}: DDR payload beat/request count is inconsistent")
    if (uart_end < uart_start or uart_cycles != uart_end - uart_start + 1 or
            uart_bytes <= 0 or uart_total_bytes != uart_start_bytes + uart_bytes):
        raise PerfError(f"{path}: UART observation window is inconsistent")
    return {
        "src": src,
        "dst": dst,
        "samples": samples,
        "bytes_read": read_bytes,
        "bytes_write": write_bytes,
        "r_beats": read_beats,
        "w_beats": write_beats,
        "ar": ar,
        "aw": aw,
        "uart_start": uart_start,
        "uart_end": uart_end,
        "uart_cycles": uart_cycles,
        "uart_start_bytes": uart_start_bytes,
        "uart_bytes": uart_bytes,
        "uart_total_bytes": uart_total_bytes,
    }


def parse_breakdown(path: Path) -> dict[str, object]:
    """Parse the unique PERF_BREAKDOWN record and validate its local fields."""
    try:
        lines = path.read_text(encoding="utf-8").splitlines()
    except OSError as exc:
        raise PerfError(f"cannot read {path}: {exc}") from exc
    records = [line for line in lines if line.startswith("PERF_BREAKDOWN")]
    if len(records) != 1:
        raise PerfError(f"{path}: expected one PERF_BREAKDOWN record, found {len(records)}")
    tokens = records[0].split()
    if len(tokens) != len(BREAKDOWN_FIELDS) + 1:
        raise PerfError(
            f"{path}: PERF_BREAKDOWN has {len(tokens) - 1} fields, "
            f"expected {len(BREAKDOWN_FIELDS)}"
        )
    fields: dict[str, str] = {}
    for token in tokens[1:]:
        if "=" not in token:
            raise PerfError(f"{path}: malformed PERF_BREAKDOWN token {token!r}")
        key, value = token.split("=", 1)
        if key in fields:
            raise PerfError(f"{path}: duplicate PERF_BREAKDOWN field {key}")
        fields[key] = value
    if set(fields) != set(BREAKDOWN_FIELDS):
        raise PerfError(
            f"{path}: PERF_BREAKDOWN missing/unknown fields "
            f"{set(BREAKDOWN_FIELDS) ^ set(fields)}"
        )
    if fields["mode"] not in ("wait", "zero_extra_wait"):
        raise PerfError(f"{path}: unknown PERF_BREAKDOWN mode {fields['mode']!r}")
    if fields["window"] != BREAKDOWN_WINDOW:
        raise PerfError(f"{path}: wrong PERF_BREAKDOWN timing window")

    values: dict[str, object] = {"mode": fields["mode"], "window": fields["window"]}
    for field in BREAKDOWN_FIELDS[2:]:
        if re.fullmatch(r"\d+", fields[field]) is None:
            raise PerfError(f"{path}: PERF_BREAKDOWN {field} is not an unsigned integer")
        values[field] = int(fields[field])
    if values["cycles"] != values["end"] - values["start"] + 1:
        raise PerfError(f"{path}: breakdown cycle boundaries are inconsistent")
    if values["cycles"] <= 0:
        raise PerfError(f"{path}: zero-cycle window")
    return values


def validate_breakdown(
    path: Path,
    breakdown: dict[str, object],
    case_id: str,
    count: int,
    system_cycles: int,
    payload: dict[str, int],
    expected_mode: str | None = None,
) -> dict[str, int | str]:
    """Cross-check breakdown counters against the transaction and peer records."""
    if expected_mode is not None and breakdown["mode"] != expected_mode:
        raise PerfError(f"{path}: wrong PERF_BREAKDOWN mode")
    actual_case, actual_count, actual_cycles = only_record(path, "PERF_SYSTEM", SYSTEM_RE)
    if (actual_case != case_id or int(actual_count) != count or
            int(actual_cycles) != system_cycles or breakdown["cycles"] != system_cycles):
        raise PerfError(f"{path}: PERF_SYSTEM does not match transaction/breakdown")
    expected_beats = count // 2
    if (breakdown["r_beats"] != expected_beats or
            breakdown["w_beats"] != expected_beats):
        raise PerfError(f"{path}: DDR payload beats do not match packed sample count")
    if (payload["r_beats"] != breakdown["r_beats"] or
            payload["w_beats"] != breakdown["w_beats"]):
        raise PerfError(f"{path}: payload record and breakdown beat counts disagree")
    if payload["ar"] != breakdown["ar"] or payload["aw"] != breakdown["aw"]:
        raise PerfError(f"{path}: payload record and breakdown request counts disagree")
    if breakdown["fir_in"] != count or breakdown["fir_out"] != count:
        raise PerfError(f"{path}: FIR handshake counts do not match sample count")
    cause_fields = only_record(path, "PERF_INPUT_CAUSE", INPUT_CAUSE_RE)
    cause_window = cause_fields[0]
    cause_start, cause_end, cause_cycles, cause_clear, cause_core, cause_other, cause_total = map(
        int, cause_fields[1:]
    )
    if (cause_window != breakdown["window"] or
            (cause_start, cause_end, cause_cycles) !=
            (breakdown["start"], breakdown["end"], breakdown["cycles"])):
        raise PerfError(f"{path}: PERF_INPUT_CAUSE window does not match PERF_BREAKDOWN")
    if cause_clear + cause_core + cause_other != cause_total:
        raise PerfError(f"{path}: PERF_INPUT_CAUSE breakdown does not sum to total")
    if cause_total != breakdown["fin_bp"]:
        raise PerfError(f"{path}: PERF_INPUT_CAUSE total does not match fin_bp")
    return {
        "window": cause_window,
        "start": cause_start,
        "end": cause_end,
        "cycles": cause_cycles,
        "dma_clear": cause_clear,
        "fir_core_not_ready": cause_core,
        "other": cause_other,
        "total": cause_total,
    }


def collect(fir_log: Path, system_log: Path, case_file: Path) -> dict[str, object]:
    try:
        txn = load_case(case_file)
    except TxnError as exc:
        raise PerfError(str(exc)) from exc
    fir_cycles, accepted, produced, stalls = map(int, only_record(fir_log, "PERF_FIR_CORE", FIR_RE))
    case_id, samples_text, system_cycles_text = only_record(system_log, "PERF_SYSTEM", SYSTEM_RE)
    samples, system_cycles = int(samples_text), int(system_cycles_text)
    payload = path_records(system_log, samples)
    breakdown = parse_breakdown(system_log)

    # This is a 64-cycle *steady-state* window, not full FIR frame latency.
    if (fir_cycles, accepted, produced, stalls) != (64, 64, 64, 0):
        raise PerfError(
            "FIR steady-state gate failed: expected 64 cycles, 64 accepted, "
            "64 produced, zero stalls"
        )
    if case_id != txn.case_id or samples != txn.count:
        raise PerfError(
            f"system record {case_id}/{samples} does not match transaction "
            f"{txn.case_id}/{txn.count}"
        )
    if system_cycles <= 0:
        raise PerfError("system cycles must be positive")
    input_cause = validate_breakdown(
        system_log, breakdown, txn.case_id, txn.count, system_cycles, payload
    )

    return {
        "schema": 1,
        "environment": "verilator_behavior_ddr",
        "case_id": txn.case_id,
        "fir_core": {
            "window": "steady_state_ready_and_valid",
            "cycles": fir_cycles,
            "accepted": accepted,
            "produced": produced,
            "stalls": stalls,
            "accepted_per_cycle": accepted / fir_cycles,
            "produced_per_cycle": produced / fir_cycles,
            "gate": "pass",
        },
        "system": {
            "window": "first_DDR_SRC_AR_to_last_DDR_DST_B",
            "samples": samples,
            "cycles": system_cycles,
            "samples_per_cycle": samples / system_cycles,
            "threshold": None,
        },
        "ddr_payload": payload,
        "system_counters": {
            "mode": breakdown["mode"],
            "cycles": breakdown["cycles"],
            "read_beats": breakdown["r_beats"],
            "write_beats": breakdown["w_beats"],
            "fir_inputs": breakdown["fir_in"],
            "fir_outputs": breakdown["fir_out"],
        },
        "input_backpressure": input_cause,
        "uart_observe": {
            "window": "first_post_DDR_UART_start_to_mailbox_pass",
            "start": payload["uart_start"],
            "end": payload["uart_end"],
            "cycles": payload["uart_cycles"],
            "bytes": payload["uart_bytes"],
        },
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--fir-log", type=Path, required=True)
    parser.add_argument("--system-log", type=Path, required=True)
    parser.add_argument("--case", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    try:
        report = collect(args.fir_log, args.system_log, args.case)
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(report, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    except (OSError, PerfError) as exc:
        print(f"PERF_GATE FAIL: {exc}", file=sys.stderr)
        return 1
    print(
        f"PERF_GATE PASS case={report['case_id']} "
        f"core={report['fir_core']['produced_per_cycle']:.6f} "
        f"system={report['system']['samples_per_cycle']:.6f} samples/cycle "
        "(behavior DDR model)"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
