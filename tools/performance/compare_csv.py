#!/usr/bin/env python3
"""Compare numeric samples from two CSV files or UART capture logs.

The parser intentionally ignores non-data log lines, while treating a row whose
first field is an integer as an indexed data row.  See tools/verify/csv/README.md for
the accepted formats and the metric definitions.
"""

from __future__ import annotations

import argparse
import csv
import json
import math
import re
import sys
from dataclasses import dataclass
from decimal import Decimal, InvalidOperation
from pathlib import Path
from typing import Iterable


class CompareError(Exception):
    """An input, alignment, or comparison configuration error."""


@dataclass(frozen=True)
class Series:
    path: Path
    values: dict[int, Decimal]
    indexed: bool
    inputs: dict[int, Decimal] | None = None


@dataclass(frozen=True)
class CommandConfig:
    path: Path
    amplitude: int
    half_period: int
    count: int
    quiet: bool
    lines: tuple[str, str, str]
    taps: int = 9


@dataclass(frozen=True)
class Metrics:
    samples: int
    exact_matches: int
    max_abs_error: float
    mae: float
    rmse: float
    snr_db: float


def _number(text: str, *, what: str, path: Path, line_number: int) -> Decimal:
    try:
        value = Decimal(text.strip())
    except (InvalidOperation, ValueError) as exc:
        raise CompareError(
            f"{path}:{line_number}: {what} must be numeric, got {text!r}"
        ) from exc
    if not value.is_finite():
        raise CompareError(
            f"{path}:{line_number}: {what} must be finite, got {text!r}"
        )
    return value


def _try_number(text: str) -> Decimal | None:
    try:
        value = Decimal(text.strip())
    except (InvalidOperation, ValueError):
        return None
    return value if value.is_finite() else None


def _resolve_column(
    column: str | None,
    headers: dict[str, int],
    row: list[str],
    *,
    default: int | None = None,
) -> int | None:
    if column is None:
        return default
    try:
        index = int(column, 10)
    except ValueError:
        index = headers.get(column.strip().lower(), -1)
    if index < 0 or index >= len(row):
        available = ", ".join(f"{name}={value}" for name, value in sorted(headers.items()))
        suffix = f"; headers: {available}" if available else ""
        raise CompareError(
            f"column {column!r} is not present in a row with {len(row)} fields{suffix}"
        )
    return index


def _value_index(row: list[str], headers: dict[str, int], column: str | None) -> int:
    selected = _resolve_column(column, headers, row)
    if selected is not None:
        return selected
    output = headers.get("output")
    if output is not None and output < len(row):
        return output
    # The default is the last numeric field other than the index field.  This
    # handles index,input,output as well as index,value without naming columns.
    for index in range(len(row) - 1, -1, -1):
        if index != 0 and _try_number(row[index]) is not None:
            return index
    raise CompareError("indexed row has no numeric value column")


def _read_rows(path: Path) -> list[tuple[int, list[str]]]:
    try:
        text = path.read_text(encoding="utf-8")
    except (OSError, UnicodeError) as exc:
        raise CompareError(f"cannot read {path}: {exc}") from exc
    rows: list[tuple[int, list[str]]] = []
    for line_number, raw_line in enumerate(text.splitlines(), 1):
        if not raw_line.strip():
            continue
        try:
            row = [field.strip() for field in next(csv.reader([raw_line]))]
        except csv.Error as exc:
            raise CompareError(f"{path}:{line_number}: invalid CSV row: {exc}") from exc
        if row and any(row):
            rows.append((line_number, row))
    return rows


def parse_series(path: Path, column: str | None = None) -> Series:
    """Parse an indexed CSV/log or a single-column value stream."""
    values: dict[int, Decimal] = {}
    headers: dict[str, int] = {}
    mode: str | None = None
    implicit_index = 0
    for line_number, row in _read_rows(path):

        lowered = [field.lower() for field in row]
        if "index" in lowered:
            headers = {name: index for index, name in enumerate(lowered)}
            continue

        # A one-field numeric row is an implicit index/value stream.  Any
        # nonnumeric one-field row is treated as a log marker.
        if len(row) == 1:
            value = _try_number(row[0])
            if value is None:
                continue
            if mode == "indexed":
                raise CompareError(
                    f"{path}:{line_number}: mixes indexed rows with single-column values"
                )
            mode = "implicit"
            if implicit_index in values:
                raise CompareError(f"{path}:{line_number}: duplicate index {implicit_index}")
            values[implicit_index] = value
            implicit_index += 1
            continue

        # A first integer identifies a data row.  Other comma-separated
        # lines (BEGIN/END/status text) are ignored as log lines.
        try:
            sample_index = int(row[0], 10)
        except ValueError:
            continue
        if mode == "implicit":
            raise CompareError(
                f"{path}:{line_number}: mixes single-column values with indexed rows"
            )
        mode = "indexed"
        selected = _value_index(row, headers, column)
        value = _number(row[selected], what=f"value column {selected}", path=path, line_number=line_number)
        if sample_index in values:
            raise CompareError(f"{path}:{line_number}: duplicate index {sample_index}")
        values[sample_index] = value

    if not values:
        raise CompareError(f"{path}: no numeric samples found")
    return Series(path, values, mode == "indexed")


def parse_dut_series(
    path: Path, output_column: str | None = None, input_column: str | None = None
) -> Series:
    """Parse the pointwise DUT stream and retain both input and output columns."""
    values: dict[int, Decimal] = {}
    inputs: dict[int, Decimal] = {}
    headers: dict[str, int] = {}
    for line_number, row in _read_rows(path):
        lowered = [field.lower() for field in row]
        if "index" in lowered:
            headers = {name: index for index, name in enumerate(lowered)}
            continue
        if len(row) < 2:
            continue
        try:
            sample_index = int(row[0], 10)
        except ValueError:
            continue
        input_index = _resolve_column(input_column, headers, row)
        if input_index is None:
            input_index = headers.get("input")
        if input_index is None:
            if len(row) < 3:
                raise CompareError(
                    f"{path}:{line_number}: DUT CSV must contain index,input,output; "
                    "input column is missing"
                )
            input_index = 1
        output_index = _value_index(row, headers, output_column)
        if sample_index in values:
            raise CompareError(f"{path}:{line_number}: duplicate index {sample_index}")
        inputs[sample_index] = _number(
            row[input_index], what=f"input column {input_index}", path=path, line_number=line_number
        )
        values[sample_index] = _number(
            row[output_index], what=f"output column {output_index}", path=path, line_number=line_number
        )
    if not values:
        raise CompareError(f"{path}: no pointwise index,input,output samples found")
    return Series(path, values, True, inputs)


def load_commands(path: Path) -> CommandConfig:
    try:
        raw_lines = path.read_text(encoding="ascii").splitlines()
    except (OSError, UnicodeError) as exc:
        raise CompareError(f"cannot read command file {path}: {exc}") from exc
    lines = tuple(line.strip() for line in raw_lines if line.strip() and not line.lstrip().startswith("#"))
    if len(lines) != 3:
        raise CompareError(
            f"{path}: expected exactly three commands: square, filter, start; got {len(lines)}"
        )
    square = lines[0].split()
    if len(square) != 4 or square[0] != "square" or any(not re.fullmatch(r"[0-9]+", x) for x in square[1:]):
        raise CompareError(f"{path}: invalid square command {lines[0]!r}")
    amplitude, half_period, count = (int(value, 10) for value in square[1:])
    if not 1 <= amplitude <= 32767:
        raise CompareError(f"{path}: amplitude={amplitude} outside range 1..32767")
    if not 1 <= half_period <= 128:
        raise CompareError(f"{path}: half_period={half_period} outside range 1..128")
    if not 2 <= count <= 65536 or count % 2:
        raise CompareError(f"{path}: count={count} must be even and in range 2..65536")
    filter_fields = lines[1].split()
    if filter_fields == ["filter", "avg9"]:
        taps = 9
    elif len(filter_fields) == 3 and filter_fields[:2] == ["filter", "avg"] and re.fullmatch(r"[0-9]+", filter_fields[2]):
        taps = int(filter_fields[2])
        if not 1 <= taps <= 82:
            raise CompareError(f"{path}: filter taps outside 1..82")
    else:
        raise CompareError(f"{path}: unsupported filter command {lines[1]!r}")
    start = lines[2].split()
    if start == ["start"]:
        quiet = False
    elif start == ["start", "quiet"]:
        quiet = True
    else:
        raise CompareError(f"{path}: unsupported start command {lines[2]!r}")
    return CommandConfig(path, amplitude, half_period, count, quiet, lines, taps)  # type: ignore[arg-type]


def command_golden(config: CommandConfig) -> tuple[Series, dict[int, Decimal]]:
    try:
        from txn_runner import Transaction, avg9_q15, square_sample
    except ImportError as exc:
        raise CompareError(f"cannot load independent txn_runner model: {exc}") from exc
    transaction = Transaction("csv_compare", config.amplitude, config.half_period, config.count, config.quiet, config.taps)
    inputs = {index: Decimal(square_sample(transaction, index)) for index in range(config.count)}
    outputs = {index: Decimal(avg9_q15(transaction, index)) for index in range(config.count)}
    return Series(config.path, outputs, True, inputs), inputs


def write_golden(path: Path, values: dict[int, Decimal], field_name: str) -> None:
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        with path.open("w", encoding="utf-8", newline="") as handle:
            writer = csv.writer(handle, lineterminator="\n")
            writer.writerow(["index", field_name])
            for index in sorted(values):
                writer.writerow([index, values[index]])
    except OSError as exc:
        raise CompareError(f"cannot write golden CSV {path}: {exc}") from exc


def _float(value: Decimal) -> float:
    try:
        return float(value)
    except (OverflowError, ValueError):
        return math.inf if value > 0 else -math.inf


def calculate_metrics(reference: Series, dut: Series) -> Metrics:
    reference_indices = set(reference.values)
    dut_indices = set(dut.values)
    if reference_indices != dut_indices:
        missing = sorted(reference_indices - dut_indices)
        extra = sorted(dut_indices - reference_indices)
        details: list[str] = []
        if missing:
            details.append(f"missing in DUT: {missing[:8]}")
        if extra:
            details.append(f"extra in DUT: {extra[:8]}")
        raise CompareError(
            "index sets differ (strict alignment; no truncation): " + "; ".join(details)
        )

    exact_matches = 0
    errors: list[float] = []
    reference_power = 0.0
    error_power = 0.0
    for index in sorted(reference_indices):
        ref = reference.values[index]
        dut_value = dut.values[index]
        if ref == dut_value:
            exact_matches += 1
        error = abs(_float(dut_value - ref))
        ref_float = _float(ref)
        errors.append(error)
        reference_power += ref_float * ref_float
        error_power += error * error

    count = len(errors)
    max_abs = max(errors)
    mae = sum(errors) / count
    rmse = math.sqrt(error_power / count)
    if error_power == 0.0:
        snr_db = math.inf
    elif reference_power == 0.0:
        snr_db = -math.inf
    else:
        snr_db = 10.0 * math.log10(reference_power / error_power)
    return Metrics(count, exact_matches, max_abs, mae, rmse, snr_db)


def _threshold(value: str, name: str) -> float:
    try:
        parsed = float(value)
    except ValueError as exc:
        raise CompareError(f"{name} threshold must be numeric, got {value!r}") from exc
    if not math.isfinite(parsed) or parsed < 0:
        raise CompareError(f"{name} threshold must be finite and nonnegative")
    return parsed


def _metric_text(value: float) -> str:
    if math.isinf(value):
        return "inf" if value > 0 else "-inf"
    return f"{value:.12g}"


def _json_metric(value: float) -> float | str:
    return value if math.isfinite(value) else _metric_text(value)


def _write_report(
    path: Path,
    reference: Series,
    dut: Series,
    metrics: Metrics,
    status: str,
    thresholds: dict[str, float | None],
    metadata: dict[str, object] | None = None,
) -> None:
    report = {
        "reference": str(reference.path),
        "dut": str(dut.path),
        "samples": metrics.samples,
        "exact_matches": metrics.exact_matches,
        "exact_ratio": metrics.exact_matches / metrics.samples,
        "max_abs_error": _json_metric(metrics.max_abs_error),
        "mae": _json_metric(metrics.mae),
        "rmse": _json_metric(metrics.rmse),
        "snr_db": _json_metric(metrics.snr_db),
        "thresholds": thresholds,
        "status": status,
    }
    if metadata:
        report.update(metadata)
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(report, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    except OSError as exc:
        raise CompareError(f"cannot write report {path}: {exc}") from exc


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--ref", type=Path, help="reference CSV or UART log (generic mode)")
    source.add_argument("--commands", type=Path, help="three-line UART command file (golden-model mode)")
    parser.add_argument("--dut", required=True, type=Path, help="DUT CSV or UART log")
    parser.add_argument("--ref-column", help="reference value column (zero-based number or header name)")
    parser.add_argument("--dut-column", help="DUT value column (zero-based number or header name)")
    parser.add_argument("--dut-input-column", help="DUT input column (zero-based number or header name)")
    parser.add_argument("--golden-input", type=Path, help="write generated input samples here")
    parser.add_argument("--golden-output", type=Path, help="write generated output samples here")
    parser.add_argument("--max-abs", default="0", help="maximum allowed absolute error (default: 0)")
    parser.add_argument("--mae", default="0", help="maximum allowed mean absolute error (default: 0)")
    parser.add_argument("--rmse", default="0", help="maximum allowed RMSE (default: 0)")
    parser.add_argument("--min-snr-db", type=float, help="minimum allowed SNR in dB")
    parser.add_argument("--report", type=Path, help="write a JSON report to this path")
    return parser


def run(argv: Iterable[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    try:
        thresholds = {
            "max_abs": _threshold(args.max_abs, "max-abs"),
            "mae": _threshold(args.mae, "mae"),
            "rmse": _threshold(args.rmse, "rmse"),
            "min_snr_db": args.min_snr_db,
        }
        if args.min_snr_db is not None and math.isnan(args.min_snr_db):
            raise CompareError("min-snr-db threshold must not be NaN")
        metadata: dict[str, object] = {"mode": "generic"}
        if args.commands is not None:
            config = load_commands(args.commands)
            if config.quiet:
                quiet_note = "start quiet does not emit pointwise CSV; a non-quiet DUT CSV is required"
            else:
                quiet_note = ""
            reference, golden_inputs = command_golden(config)
            if args.golden_input:
                write_golden(args.golden_input, golden_inputs, "input")
            if args.golden_output:
                write_golden(args.golden_output, reference.values, "output")
            try:
                dut = parse_dut_series(args.dut, args.dut_column, args.dut_input_column)
            except CompareError as exc:
                if config.quiet and "no pointwise" in str(exc):
                    raise CompareError(quiet_note) from exc
                raise
            expected_indices = set(range(config.count))
            actual_indices = set(dut.values)
            if expected_indices != actual_indices:
                missing = sorted(expected_indices - actual_indices)
                extra = sorted(actual_indices - expected_indices)
                details: list[str] = []
                if missing:
                    details.append(f"missing in DUT: {missing[:8]}")
                if extra:
                    details.append(f"extra in DUT: {extra[:8]}")
                raise CompareError(
                    f"command count={config.count}, DUT samples={len(actual_indices)}; "
                    + "; ".join(details)
                )
            if dut.inputs != reference.inputs:
                mismatches = [
                    index for index in sorted(expected_indices)
                    if dut.inputs is None
                    or reference.inputs is None
                    or dut.inputs.get(index) != reference.inputs.get(index)
                ]
                raise CompareError(
                    f"DUT input does not match square command at index {mismatches[:8]} "
                    f"({len(mismatches)} mismatches)"
                )
            metadata.update({
                "mode": "command",
                "commands_file": str(config.path),
                "commands": list(config.lines),
                "model": "tools/performance/txn_runner.py: square_sample + avg9_q15",
                "command_parameters": {
                    "amplitude": config.amplitude,
                    "half_period": config.half_period,
                    "count": config.count,
                    "quiet": config.quiet,
                    "filter": f"avg{config.taps}",
                },
            })
        else:
            reference = parse_series(args.ref, args.ref_column)
            dut = parse_series(args.dut, args.dut_column)
        metrics = calculate_metrics(reference, dut)
        passed = (
            metrics.max_abs_error <= thresholds["max_abs"]
            and metrics.mae <= thresholds["mae"]
            and metrics.rmse <= thresholds["rmse"]
            and (
                thresholds["min_snr_db"] is None
                or metrics.snr_db >= thresholds["min_snr_db"]
            )
        )
        status = "PASS" if passed else "FAIL"
        print(f"CSV_COMPARE {status}")
        print(
            f"samples={metrics.samples} exact_matches={metrics.exact_matches} "
            f"exact_ratio={metrics.exact_matches / metrics.samples:.6f}"
        )
        print(
            f"max_abs_error={_metric_text(metrics.max_abs_error)} "
            f"mae={_metric_text(metrics.mae)} rmse={_metric_text(metrics.rmse)} "
            f"snr_db={_metric_text(metrics.snr_db)}"
        )
        if not passed:
            print(
                "thresholds="
                f"max_abs:{thresholds['max_abs']} mae:{thresholds['mae']} "
                f"rmse:{thresholds['rmse']} min_snr_db:{thresholds['min_snr_db']}"
            )
        if args.report:
            _write_report(args.report, reference, dut, metrics, status, thresholds, metadata)
        return 0 if passed else 1
    except CompareError as exc:
        print(f"CSV_COMPARE ERROR: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(run())
