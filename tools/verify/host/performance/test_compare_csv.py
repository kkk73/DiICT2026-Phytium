#!/usr/bin/env python3
"""Regression tests for the replaceable-input CSV precision checker."""

from __future__ import annotations

import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[4]
TOOL = ROOT / "tools" / "performance" / "compare_csv.py"
REFERENCE = ROOT / "tools" / "verify" / "csv" / "reference.csv"
BUILD_DIR = ROOT / "workspace" / "performance" / "verification"
BUILD_DIR.mkdir(parents=True, exist_ok=True)

FIXTURE_COMMANDS = "square 100 1 4\nfilter avg9\nstart\n"
FIXTURE_DUT = """BEGIN,4,avg9
index,input,output
0,100,11
1,-100,0
2,100,11
3,-100,0
END
"""


def invoke(*args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [sys.executable, str(TOOL), *args],
        cwd=ROOT,
        text=True,
        capture_output=True,
        check=False,
    )


class CompareCsvTest(unittest.TestCase):
    @staticmethod
    def write_fixture(temp: str) -> tuple[Path, Path]:
        commands = Path(temp) / "commands.txt"
        dut = Path(temp) / "dut.csv"
        commands.write_text(FIXTURE_COMMANDS, encoding="ascii")
        dut.write_text(FIXTURE_DUT, encoding="utf-8")
        return commands, dut

    def test_command_model_passes_and_writes_goldens(self) -> None:
        with tempfile.TemporaryDirectory(dir=BUILD_DIR) as temp:
            commands, dut = self.write_fixture(temp)
            result = invoke(
                "--commands", str(commands), "--dut", str(dut),
                "--golden-input", str(Path(temp) / "golden_input.csv"),
                "--golden-output", str(Path(temp) / "golden_output.csv"),
                "--report", str(Path(temp) / "report.json"),
            )
            golden_input = (Path(temp) / "golden_input.csv").read_text(encoding="utf-8")
            report = (Path(temp) / "report.json").read_text(encoding="utf-8")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("CSV_COMPARE PASS", result.stdout)
        self.assertIn("samples=4 exact_matches=4", result.stdout)
        self.assertIn("snr_db=inf", result.stdout)
        self.assertIn("0,100", golden_input)
        self.assertIn("command_parameters", report)

    def test_command_output_error_fails(self) -> None:
        with tempfile.TemporaryDirectory(dir=BUILD_DIR) as temp:
            commands, dut = self.write_fixture(temp)
            changed = Path(temp) / "changed.csv"
            changed.write_text(dut.read_text(encoding="utf-8").replace("2,100,11", "2,100,12"), encoding="utf-8")
            result = invoke("--commands", str(commands), "--dut", str(changed))
        self.assertEqual(result.returncode, 1)
        self.assertIn("CSV_COMPARE FAIL", result.stdout)
        self.assertIn("max_abs_error=1", result.stdout)
        self.assertIn("mae=0.25", result.stdout)
        self.assertIn("rmse=0.5", result.stdout)
        self.assertIn("snr_db=23.838", result.stdout)

    def test_command_input_and_count_mismatches_are_errors(self) -> None:
        with tempfile.TemporaryDirectory(dir=BUILD_DIR) as temp:
            commands, dut = self.write_fixture(temp)
            changed_input = Path(temp) / "changed_input.csv"
            changed_input.write_text(dut.read_text(encoding="utf-8").replace("0,100,11", "0,101,11"), encoding="utf-8")
            result = invoke("--commands", str(commands), "--dut", str(changed_input))
            self.assertEqual(result.returncode, 2)
            self.assertIn("DUT input does not match", result.stderr)

            short = Path(temp) / "short.csv"
            short.write_text(dut.read_text(encoding="utf-8").replace("3,-100,0\n", ""), encoding="utf-8")
            result = invoke("--commands", str(commands), "--dut", str(short))
            self.assertEqual(result.returncode, 2)
            self.assertIn("command count=4", result.stderr)

    def test_invalid_filter_and_quiet_without_samples_are_errors(self) -> None:
        with tempfile.TemporaryDirectory(dir=BUILD_DIR) as temp:
            _commands, dut = self.write_fixture(temp)
            dut.write_text(FIXTURE_DUT.replace("0,100,11", "0,100,0").replace("2,100,11", "2,100,0"), encoding="utf-8")
            bad_commands = Path(temp) / "bad_commands.txt"
            bad_commands.write_text("square 100 1 4\nfilter fir\nstart\n", encoding="ascii")
            result = invoke("--commands", str(bad_commands), "--dut", str(dut))
            self.assertEqual(result.returncode, 2)
            self.assertIn("unsupported filter", result.stderr)

            quiet_commands = Path(temp) / "quiet_commands.txt"
            quiet_commands.write_text("square 100 1 4\nfilter avg9\nstart quiet\n", encoding="ascii")
            quiet_log = Path(temp) / "quiet.log"
            quiet_log.write_text("SUMMARY,4,avg9,00000000,00000000\n", encoding="ascii")
            result = invoke("--commands", str(quiet_commands), "--dut", str(quiet_log))
            self.assertEqual(result.returncode, 2)
            self.assertIn("start quiet does not emit pointwise CSV", result.stderr)

    def test_generic_two_csv_mode_remains_available(self) -> None:
        with tempfile.TemporaryDirectory(dir=BUILD_DIR) as temp:
            _commands, dut = self.write_fixture(temp)
            dut.write_text(FIXTURE_DUT.replace("0,100,11", "0,100,0").replace("2,100,11", "2,100,0"), encoding="utf-8")
            result = invoke("--ref", str(REFERENCE), "--dut", str(dut))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("CSV_COMPARE PASS", result.stdout)

    def test_duplicate_and_different_indices_are_errors(self) -> None:
        with tempfile.TemporaryDirectory(dir=BUILD_DIR) as temp:
            duplicate = Path(temp) / "duplicate.csv"
            duplicate.write_text("0,1\n0,2\n", encoding="utf-8")
            result = invoke("--ref", str(REFERENCE), "--dut", str(duplicate))
            self.assertEqual(result.returncode, 2)
            self.assertIn("duplicate index 0", result.stderr)

            missing = Path(temp) / "missing.csv"
            missing.write_text("0,50\n1,-50\n2,100\n", encoding="utf-8")
            result = invoke("--ref", str(REFERENCE), "--dut", str(missing))
            self.assertEqual(result.returncode, 2)
            self.assertIn("index sets differ", result.stderr)
            self.assertIn("missing in DUT", result.stderr)

    def test_single_column_and_two_column_formats_align_by_index(self) -> None:
        with tempfile.TemporaryDirectory(dir=BUILD_DIR) as temp:
            single = Path(temp) / "single.csv"
            single.write_text("BEGIN\n50\n-50\n100\n-100\nEND\n", encoding="utf-8")
            two_column = Path(temp) / "two.csv"
            two_column.write_text("3,-100\n1,-50\n0,50\n2,100\n", encoding="utf-8")
            result = invoke("--ref", str(single), "--dut", str(two_column))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("exact_ratio=1.000000", result.stdout)

    def test_named_column_and_tolerance(self) -> None:
        with tempfile.TemporaryDirectory(dir=BUILD_DIR) as temp:
            ref = Path(temp) / "ref.csv"
            dut = Path(temp) / "dut.csv"
            ref.write_text("index,raw,output\n0,7,1.0\n1,8,2.0\n", encoding="utf-8")
            dut.write_text("index,raw,output\n0,9,1.1\n1,10,1.9\n", encoding="utf-8")
            result = invoke(
                "--ref", str(ref), "--dut", str(dut), "--ref-column", "output",
                "--dut-column", "output", "--max-abs", "0.1", "--mae", "0.1", "--rmse", "0.1",
            )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("CSV_COMPARE PASS", result.stdout)


if __name__ == "__main__":
    unittest.main()
