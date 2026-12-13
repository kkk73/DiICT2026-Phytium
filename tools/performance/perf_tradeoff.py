#!/usr/bin/env python3
"""Compare two validated DDR/FIR simulation windows without claiming board speed."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from perf_gate import (
    PerfError,
    SYSTEM_RE,
    only_record,
    parse_breakdown,
    path_records,
    validate_breakdown,
)
from txn_runner import TxnError, load_case


def parse_run(path: Path, case_id: str, count: int, mode: str) -> dict[str, object]:
    values = parse_breakdown(path)
    payload = path_records(path, count)
    # parse_breakdown owns the common record grammar; this parser adds the
    # tradeoff tool's requested mode and transaction/payload relationship.
    _, _, system_cycles_text = only_record(path, "PERF_SYSTEM", SYSTEM_RE)
    input_cause = validate_breakdown(
        path, values, case_id, count, int(system_cycles_text), payload, mode
    )
    values["samples_per_cycle"] = count / values["cycles"]
    values["ddr_payload"] = payload
    values["input_backpressure"] = input_cause
    values["uart_observe"] = {
        "start": payload["uart_start"],
        "end": payload["uart_end"],
        "cycles": payload["uart_cycles"],
        "start_bytes": payload["uart_start_bytes"],
        "bytes": payload["uart_bytes"],
        "total_bytes": payload["uart_total_bytes"],
    }
    return values


def compare(wait_log: Path, zero_log: Path, case_file: Path) -> dict[str, object]:
    try:
        txn = load_case(case_file)
    except TxnError as exc:
        raise PerfError(str(exc)) from exc
    wait = parse_run(wait_log, txn.case_id, txn.count, "wait")
    zero = parse_run(zero_log, txn.case_id, txn.count, "zero_extra_wait")
    return {
        "schema": 1,
        "environment": "verilator_behavior_ddr",
        "case_id": txn.case_id,
        "samples": txn.count,
        "wait": wait,
        "zero_extra_wait": zero,
        "removed_wait_cycles": wait["cycles"] - zero["cycles"],
        "speedup": wait["cycles"] / zero["cycles"],
        "note": "zero_extra_wait allows consecutive RVALID beats within a burst; neither mode models MIG",
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--wait-log", type=Path, required=True)
    parser.add_argument("--zero-log", type=Path, required=True)
    parser.add_argument("--case", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    try:
        result = compare(args.wait_log, args.zero_log, args.case)
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(result, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    except (OSError, PerfError) as exc:
        print(f"TRADEOFF FAIL: {exc}", file=sys.stderr)
        return 1
    print(
        f"TRADEOFF case={result['case_id']} samples={result['samples']} "
        f"wait={result['wait']['cycles']} zero_extra_wait={result['zero_extra_wait']['cycles']} "
        f"speedup={result['speedup']:.3f}x"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
