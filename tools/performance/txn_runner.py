#!/usr/bin/env python3
"""Run or check a shared square-wave/avg9 board transaction."""

from __future__ import annotations

import argparse
import fcntl
import os
import re
import select
import stat
import sys
import termios
import time
from dataclasses import dataclass
from pathlib import Path


class TxnError(Exception):
    """A transaction, UART log, or serial operation failed validation."""


@dataclass(frozen=True)
class Transaction:
    case_id: str
    amplitude: int
    half_period: int
    count: int
    quiet: bool = False
    taps: int = 9


@dataclass(frozen=True)
class CaptureResult:
    performance_cycles: int | None
    performance_invalid: bool


def load_case(path: Path) -> Transaction:
    try:
        content = path.read_text(encoding="ascii")
    except (OSError, UnicodeError) as exc:
        raise TxnError(f"cannot read transaction file {path}: {exc}") from exc
    fields = content.split()
    if len(fields) not in (4, 5, 6):
        raise TxnError(
            f"{path}: expected one transaction line: case_id amplitude half_period count [quiet] [avgN]"
        )
    if any(not re.fullmatch(r"[0-9]+", value) for value in fields[1:4]):
        raise TxnError(f"{path}: amplitude, half_period, and count must be unsigned decimal integers")
    extras = fields[4:]
    if len(set(extras)) != len(extras) or any(value != 'quiet' and not re.fullmatch(r'avg[0-9]+', value) for value in extras):
        raise TxnError(f"{path}: expected optional quiet and avgN")
    filters = [value for value in extras if value.startswith('avg')]
    if len(filters) > 1:
        raise TxnError(f"{path}: more than one filter")
    taps = int(filters[0][3:]) if filters else 9
    if not 1 <= taps <= 82:
        raise TxnError(f"{path}: taps outside 1..82")
    case_id = fields[0]
    if not re.fullmatch(r"[A-Za-z0-9_.-]+", case_id):
        raise TxnError(f"{path}: invalid case_id {case_id!r}")
    try:
        amplitude, half_period, count = (int(value, 10) for value in fields[1:4])
    except ValueError as exc:
        raise TxnError(f"{path}: amplitude, half_period, and count must be decimal integers") from exc
    if not 1 <= amplitude <= 32767:
        raise TxnError(f"{path}: amplitude={amplitude} outside firmware range 1..32767")
    if not 1 <= half_period <= 128:
        raise TxnError(f"{path}: half_period={half_period} outside firmware range 1..128")
    if not 2 <= count <= 65536 or count % 2:
        raise TxnError(f"{path}: count={count} must be even and in range 2..65536")
    return Transaction(case_id, amplitude, half_period, count, "quiet" in extras, taps)


def square_sample(txn: Transaction, index: int) -> int:
    phase = (index // txn.half_period) & 1
    return txn.amplitude if phase == 0 else -txn.amplitude


def avg9_q15(txn: Transaction, index: int) -> int:
    """Independent causal Q15 mean; the configured first tap is always h[0]."""
    n = txn.taps
    coefficients = [32767] if n == 1 else [32768 // n] * n
    if n == 9:
        coefficients = [3641,3641,3641,3641,3640,3641,3641,3641,3641]
    elif n > 1:
        remainder = 32768-sum(coefficients)
        if n % 2:
            coefficients[n//2] += remainder
        else:
            coefficients[n//2-1] += remainder//2
            coefficients[n//2] += remainder//2
    accumulator = sum(square_sample(txn,index-tap)*coefficient for tap,coefficient in enumerate(coefficients) if index >= tap)
    magnitude = abs(accumulator)
    rounded_magnitude = (magnitude + (1 << 14)) >> 15
    rounded = -rounded_magnitude if accumulator < 0 else rounded_magnitude
    return max(-32768, min(32767, rounded))


def hash_samples(samples: object) -> int:
    """FNV-1a over each signed 16-bit sample encoded low byte first."""
    value = 2166136261
    for sample in samples:
        bits = int(sample) & 0xFFFF
        value = ((value ^ (bits & 0xFF)) * 16777619) & 0xFFFFFFFF
        value = ((value ^ (bits >> 8)) * 16777619) & 0xFFFFFFFF
    return value


def expected_hashes(txn: Transaction) -> tuple[int, int]:
    return (
        hash_samples(square_sample(txn, index) for index in range(txn.count)),
        hash_samples(avg9_q15(txn, index) for index in range(txn.count)),
    )


def validate_capture(txn: Transaction, raw: bytes | str) -> CaptureResult:
    if isinstance(raw, bytes):
        try:
            text = raw.decode("ascii")
        except UnicodeDecodeError as exc:
            raise TxnError(f"UART log contains non-ASCII byte at offset {exc.start}") from exc
    else:
        text = raw

    begun = False
    ended = False
    summarized = False
    passed = False
    seen_samples = 0
    performance_samples: int | None = None
    performance_cycles: int | None = None
    performance_invalid = False
    for line_number, original in enumerate(text.splitlines(), 1):
        line = original.strip()
        if not line:
            continue
        if line.startswith("DDR FIR FAIL") or line.startswith("DDR FIR DMA ERROR") or line.startswith("DDR FIR DMA TIMEOUT"):
            raise TxnError(f"UART line {line_number}: firmware reported failure: {line}")
        if line.startswith("ERR"):
            raise TxnError(f"UART line {line_number}: firmware rejected command: {line}")
        if line == "PERF_BOARD_INVALID" or line.startswith("PERF_BOARD_INVALID "):
            if performance_invalid or performance_samples is not None:
                raise TxnError(f"UART line {line_number}: duplicate/conflicting board performance status")
            if line != "PERF_BOARD_INVALID":
                match = re.fullmatch(
                    r"PERF_BOARD_INVALID samples=(\d+) reason=([A-Za-z0-9_.-]+)", line
                )
                if not match:
                    raise TxnError(f"UART line {line_number}: malformed PERF_BOARD_INVALID line {line!r}")
                invalid_samples = int(match.group(1))
                if invalid_samples != txn.count:
                    raise TxnError(
                        f"UART line {line_number}: invalid-performance samples={invalid_samples}, expected {txn.count}"
                    )
            performance_invalid = True
            continue
        if line.startswith("PERF_BOARD_CPU"):
            if performance_invalid or performance_samples is not None:
                raise TxnError(f"UART line {line_number}: duplicate/conflicting PERF_BOARD_CPU status")
            match = re.fullmatch(r"PERF_BOARD_CPU samples=(\d+) cycles=(\d+)", line)
            if not match:
                raise TxnError(f"UART line {line_number}: malformed PERF_BOARD_CPU line {line!r}")
            performance_samples, performance_cycles = map(int, match.groups())
            if performance_samples != txn.count:
                raise TxnError(
                    f"UART line {line_number}: performance samples={performance_samples}, expected {txn.count}"
                )
            if performance_cycles <= 0:
                raise TxnError(f"UART line {line_number}: performance cycles must be > 0")
            continue
        if line.startswith("PERF_BOARD"):
            raise TxnError(f"UART line {line_number}: unknown/malformed board performance status {line!r}")
        if line.startswith("BEGIN"):
            if txn.quiet:
                raise TxnError(f"UART line {line_number}: quiet transaction unexpectedly emitted BEGIN")
            if begun or ended:
                raise TxnError(f"UART line {line_number}: duplicate or misplaced BEGIN marker")
            if line != f"BEGIN,{txn.count},avg{txn.taps}":
                raise TxnError(
                    f"UART line {line_number}: expected BEGIN,{txn.count},avg{txn.taps}, got {line!r}"
                )
            begun = True
            continue
        if line.startswith("SUMMARY"):
            if not txn.quiet:
                raise TxnError(f"UART line {line_number}: non-quiet transaction unexpectedly emitted SUMMARY")
            if summarized or begun or ended:
                raise TxnError(f"UART line {line_number}: duplicate or misplaced SUMMARY")
            match = re.fullmatch(
                rf"SUMMARY,{txn.count},avg{txn.taps},([0-9a-f]{{8}}),([0-9a-f]{{8}})", line
            )
            if not match:
                raise TxnError(f"UART line {line_number}: malformed quiet summary {line!r}")
            actual_input_hash, actual_output_hash = (
                int(value, 16) for value in match.groups()
            )
            expected_input_hash, expected_output_hash = expected_hashes(txn)
            if actual_input_hash != expected_input_hash:
                raise TxnError(
                    f"UART line {line_number}: input hash={actual_input_hash:08x}, "
                    f"expected {expected_input_hash:08x}"
                )
            if actual_output_hash != expected_output_hash:
                raise TxnError(
                    f"UART line {line_number}: output hash={actual_output_hash:08x}, "
                    f"expected {expected_output_hash:08x}"
                )
            summarized = True
            continue
        if line == "END":
            if not begun or ended:
                raise TxnError(f"UART line {line_number}: misplaced or duplicate END marker")
            if seen_samples != txn.count:
                raise TxnError(
                    f"UART line {line_number}: END after {seen_samples} samples, expected {txn.count}"
                )
            ended = True
            continue
        if line in {"DDR FIR PASS", "BRAM FIR PASS"}:
            complete = summarized if txn.quiet else ended
            if not complete or passed:
                marker = "SUMMARY" if txn.quiet else "END"
                raise TxnError(
                    f"UART line {line_number}: PASS marker before {marker} or duplicate PASS"
                )
            passed = True
            continue
        if "," in line and (begun or ended):
            if ended:
                raise TxnError(f"UART line {line_number}: sample row appears after END")
            match = re.fullmatch(r"(-?\d+),(-?\d+),(-?\d+)", line)
            if not match:
                raise TxnError(f"UART line {line_number}: malformed sample CSV row {line!r}")
            index, actual_input, actual_output = map(int, match.groups())
            if seen_samples >= txn.count:
                raise TxnError(f"UART line {line_number}: unexpected extra sample row index={index}")
            expected_input = square_sample(txn, seen_samples)
            expected_output = avg9_q15(txn, seen_samples)
            if index != seen_samples:
                raise TxnError(
                    f"UART line {line_number}: sample index={index}, expected {seen_samples}"
                )
            if actual_input != expected_input:
                raise TxnError(
                    f"UART line {line_number}: sample {index} input={actual_input}, expected {expected_input}"
                )
            if actual_output != expected_output:
                raise TxnError(
                    f"UART line {line_number}: sample {index} output={actual_output}, expected {expected_output}"
                )
            seen_samples += 1

    if txn.quiet:
        if not summarized:
            raise TxnError("UART capture is missing quiet SUMMARY")
    else:
        if not begun:
            raise TxnError("UART capture is missing BEGIN,count,avg9")
        if not ended:
            raise TxnError(f"UART capture is missing END after {seen_samples}/{txn.count} samples")
    if not passed:
        raise TxnError("UART capture is missing FIR PASS")
    return CaptureResult(performance_cycles, performance_invalid)


def commands_for(txn: Transaction) -> bytes:
    start_command = "start quiet" if txn.quiet else "start"
    return (
        f"square {txn.amplitude} {txn.half_period} {txn.count}\r\n"
        f"filter avg{'9' if txn.taps == 9 else ' '+str(txn.taps)}\r\n"
        f"{start_command}\r\n"
    ).encode("ascii")


def read_until(fd: int, marker: bytes, timeout: float, description: str) -> bytes:
    deadline = time.monotonic() + timeout
    data = bytearray()
    while marker not in data:
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            raise TxnError(f"timeout waiting for {description}")
        readable, _, _ = select.select([fd], [], [], remaining)
        if not readable:
            continue
        try:
            chunk = os.read(fd, 4096)
        except OSError as exc:
            raise TxnError(f"serial read failed: {exc}") from exc
        if not chunk:
            continue
        data.extend(chunk)
        if (b"DDR FIR FAIL" in data or b"DDR FIR DMA ERROR" in data or
                b"DDR FIR DMA TIMEOUT" in data or b"ERR " in data):
            return bytes(data)
    return bytes(data)


def drain_after_marker(fd: int, data: bytes, quiet_period: float = 0.2) -> bytes:
    """Collect trailing UART bytes, including a performance row after PASS."""
    result = bytearray(data)
    while True:
        readable, _, _ = select.select([fd], [], [], quiet_period)
        if not readable:
            return bytes(result)
        try:
            chunk = os.read(fd, 4096)
        except OSError as exc:
            raise TxnError(f"serial read failed: {exc}") from exc
        if not chunk:
            return bytes(result)
        result.extend(chunk)


def write_all(fd: int, data: bytes, timeout: float) -> None:
    deadline = time.monotonic() + timeout
    sent = 0
    while sent < len(data):
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            raise TxnError("timeout writing UART commands")
        _, writable, _ = select.select([], [fd], [], remaining)
        if not writable:
            continue
        try:
            sent += os.write(fd, data[sent:])
        except OSError as exc:
            raise TxnError(f"serial write failed: {exc}") from exc


def capture_from_port(port: str, txn: Transaction, timeout: float) -> bytes:
    if os.name != "posix":
        raise TxnError("--port currently requires a POSIX serial device")
    if not port.startswith("/"):
        raise TxnError("--port must be an explicit absolute device path, such as /dev/ttyUSB0")
    flags = os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK
    try:
        fd = os.open(port, flags)
    except OSError as exc:
        raise TxnError(f"cannot open specified serial port {port}: {exc}") from exc
    try:
        if not stat.S_ISCHR(os.fstat(fd).st_mode):
            raise TxnError(f"specified path is not a character device: {port}")
        exclusive = getattr(termios, "TIOCEXCL", None)
        if exclusive is not None:
            fcntl.ioctl(fd, exclusive)
        attrs = termios.tcgetattr(fd)
        attrs[0] = 0
        attrs[1] = 0
        attrs[2] = termios.CS8 | termios.CREAD | termios.CLOCAL
        attrs[3] = 0
        attrs[4] = termios.B115200
        attrs[5] = termios.B115200
        attrs[6][termios.VMIN] = 0
        attrs[6][termios.VTIME] = 0
        termios.tcsetattr(fd, termios.TCSANOW, attrs)

        # A boot banner is useful when opening immediately after reset. If it
        # has already passed, a harmless help command confirms the selected
        # port is responsive before the transaction is submitted.
        try:
            startup = read_until(fd, b"DDR FIR READY", min(timeout, 3.0), "DDR FIR READY banner")
        except TxnError as exc:
            if not str(exc).startswith("timeout waiting for DDR FIR READY banner"):
                raise
            startup = b""
        if b"DDR FIR READY" not in startup:
            write_all(fd, b"help\r\n", timeout)
            startup += read_until(
                fd, b"Defaults: square 12000 8 64", timeout,
                "firmware help response (board may need reset)",
            )
        # Pace the command stream by firmware acknowledgements.  Sending all
        # three lines at once can overflow the deliberately small UART RX FIFO
        # while the M0 is transmitting the preceding acknowledgement.
        write_all(
            fd,
            f"square {txn.amplitude} {txn.half_period} {txn.count}\r\n".encode("ascii"),
            timeout,
        )
        square_response = read_until(fd, b"OK square", timeout, "OK square")
        if b"OK square" not in square_response:
            return startup + square_response
        write_all(fd, f"filter avg{'9' if txn.taps == 9 else ' '+str(txn.taps)}\r\n".encode("ascii"), timeout)
        filter_marker = ("OK filter avg9" if txn.taps == 9 else f"OK filter avg {txn.taps}").encode("ascii")
        filter_response = read_until(fd, filter_marker, timeout, filter_marker.decode("ascii"))
        if filter_marker not in filter_response:
            return startup + square_response + filter_response
        write_all(fd, b"start quiet\r\n" if txn.quiet else b"start\r\n", timeout)
        capture = square_response + filter_response + read_until(
            fd, b"FIR PASS", timeout, "FIR PASS"
        )
        if b"FIR PASS" in capture:
            capture = drain_after_marker(fd, capture)
        return capture
    except (OSError, termios.error) as exc:
        raise TxnError(f"serial setup failed for {port}: {exc}") from exc
    finally:
        os.close(fd)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--case", required=True, type=Path, help="shared one-line transaction file")
    action = parser.add_mutually_exclusive_group(required=True)
    action.add_argument("--emit", action="store_true", help="emit M0 UART commands to stdout")
    action.add_argument("--capture", type=Path, help="validate an offline UART log")
    action.add_argument("--port", help="run over exactly this POSIX serial device at 115200 8N1")
    parser.add_argument("--timeout", type=float, default=30.0, help="per-stage serial timeout in seconds")
    args = parser.parse_args(argv)

    try:
        if args.timeout <= 0:
            raise TxnError("--timeout must be greater than zero")
        txn = load_case(args.case)
        print(
            f"TESTCASE id={txn.case_id} amplitude={txn.amplitude} "
            f"half_period={txn.half_period} count={txn.count} "
            f"mode={'quiet' if txn.quiet else 'csv'}",
            file=sys.stderr if args.emit else sys.stdout,
        )
        if args.emit:
            sys.stdout.buffer.write(commands_for(txn))
            sys.stdout.buffer.flush()
            print("PASS: transaction validated; commands emitted (hardware not run)", file=sys.stderr)
        else:
            raw = args.capture.read_bytes() if args.capture is not None else capture_from_port(
                args.port, txn, args.timeout
            )
            if args.port is not None:
                sys.stdout.write(raw.decode("ascii", errors="replace"))
            capture_result = validate_capture(txn, raw)
            mode = "offline capture" if args.capture is not None else f"serial capture on {args.port}"
            print(f"PASS: {mode} matches independent configured-average Q15 model")
            if capture_result.performance_invalid:
                print("PERFORMANCE INVALID: firmware reported PERF_BOARD_INVALID; not accepted for performance")
                return 1
            if capture_result.performance_cycles is None:
                print("performance=NOT_MEASURED")
            else:
                rate = txn.count / capture_result.performance_cycles
                print(
                    f"PERF_BOARD_CPU samples={txn.count} cycles={capture_result.performance_cycles} "
                    f"rate={rate:.6f} samples/cycle"
                )
        return 0
    except (TxnError, OSError) as exc:
        print(f"FAIL: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
