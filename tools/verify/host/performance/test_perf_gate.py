"""Positive and negative checks for the machine-readable performance gate."""

from __future__ import annotations

import sys
import tempfile
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[4]
sys.path.insert(0, str(ROOT / "tools" / "performance"))

import perf_gate  # noqa: E402


class PerfGateTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.case_file = self.root / "case.txn"
        self.fir_log = self.root / "fir.log"
        self.system_log = self.root / "system.log"
        self.case_file.write_text("unit_avg9 1200 4 64\n", encoding="ascii")
        self.fir_log.write_text(
            "PERF_FIR_CORE cycles=64 accepted=64 produced=64 stalls=0\n", encoding="ascii"
        )
        self.system_log.write_text(
            "PERF_DDR_PAYLOAD src=0x60001000 dst=0x60002000 samples=64 bytes_read=128 bytes_write=128 r_beats=32 w_beats=32 ar=2 aw=2\n"
            "PERF_UART_OBSERVE start=900 end=1200 cycles=301 start_bytes=10 bytes=1015 total_bytes=1025\n"
            "PERF_SYSTEM case=unit_avg9 samples=64 cycles=251 (behavior DDR model)\n"
            "PERF_BREAKDOWN mode=wait window=first_ddr_src_ar_to_last_ddr_dst_b start=100 end=350 cycles=251 r_beats=32 w_beats=32 ar=2 aw=2 fir_in=64 fir_out=64 r_stall=0 w_stall=1 fin_starve=20 fin_bp=0 fout_starve=10 fout_bp=0 rfw_overlap=0 rd_model_gap=40 rf_overlap=7 fw_overlap=14\n"
            "PERF_INPUT_CAUSE window=first_ddr_src_ar_to_last_ddr_dst_b start=100 end=350 cycles=251 dma_clear=0 fir_core_not_ready=0 other=0 total=0\n",
            encoding="ascii",
        )

    def collect(self) -> dict[str, object]:
        return perf_gate.collect(self.fir_log, self.system_log, self.case_file)

    def test_valid_report_distinguishes_measurement_windows(self) -> None:
        report = self.collect()
        self.assertEqual(report["fir_core"]["produced_per_cycle"], 1.0)
        self.assertAlmostEqual(report["system"]["samples_per_cycle"], 64 / 251)
        self.assertIsNone(report["system"]["threshold"])
        self.assertEqual(report["environment"], "verilator_behavior_ddr")
        self.assertEqual(report["ddr_payload"]["bytes_read"], 128)
        self.assertEqual(report["system_counters"]["fir_outputs"], 64)
        self.assertGreater(report["uart_observe"]["cycles"], 0)

    def test_rejects_missing_duplicate_and_malformed_records(self) -> None:
        bad_logs = [
            "",
            "PERF_FIR_CORE cycles=64 accepted=64 produced=64 stalls=0\n" * 2,
            "PERF_FIR_CORE cycles=64 accepted=64 produced=64 stalls=nope\n",
        ]
        for value in bad_logs:
            with self.subTest(value=value):
                self.fir_log.write_text(value, encoding="ascii")
                with self.assertRaises(perf_gate.PerfError):
                    self.collect()

    def test_rejects_core_bubbles_and_wrong_system_case(self) -> None:
        self.fir_log.write_text(
            "PERF_FIR_CORE cycles=64 accepted=64 produced=63 stalls=1\n", encoding="ascii"
        )
        with self.assertRaisesRegex(perf_gate.PerfError, "steady-state gate failed"):
            self.collect()
        self.fir_log.write_text(
            "PERF_FIR_CORE cycles=64 accepted=64 produced=64 stalls=0\n", encoding="ascii"
        )
        system_log = self.system_log.read_text(encoding="ascii")
        self.system_log.write_text(
            system_log.replace("case=unit_avg9", "case=other"), encoding="ascii"
        )
        with self.assertRaisesRegex(perf_gate.PerfError, "does not match"):
            self.collect()

    def test_rejects_wrong_sample_count_and_zero_cycles(self) -> None:
        for line in (
            "PERF_SYSTEM case=unit_avg9 samples=63 cycles=251 (behavior DDR model)\n",
            "PERF_SYSTEM case=unit_avg9 samples=64 cycles=0 (behavior DDR model)\n",
        ):
            with self.subTest(line=line):
                self.system_log.write_text(line, encoding="ascii")
                with self.assertRaises(perf_gate.PerfError):
                    self.collect()

    def test_rejects_non_ddr_payload_path_or_missing_uart_window(self) -> None:
        self.system_log.write_text(
            "PERF_DDR_PAYLOAD src=0x20000000 dst=0x60002000 samples=64 bytes_read=128 bytes_write=128 r_beats=32 w_beats=32 ar=2 aw=2\n"
            "PERF_UART_OBSERVE start=900 end=1200 cycles=301 start_bytes=10 bytes=1015 total_bytes=1025\n"
            "PERF_SYSTEM case=unit_avg9 samples=64 cycles=251 (behavior DDR model)\n",
            encoding="ascii",
        )
        with self.assertRaisesRegex(perf_gate.PerfError, "payload path"):
            self.collect()
        self.system_log.write_text(
            "PERF_DDR_PAYLOAD src=0x60001000 dst=0x60002000 samples=64 bytes_read=128 bytes_write=128 r_beats=32 w_beats=32 ar=2 aw=2\n"
            "PERF_SYSTEM case=unit_avg9 samples=64 cycles=251 (behavior DDR model)\n",
            encoding="ascii",
        )
        with self.assertRaises(perf_gate.PerfError):
            self.collect()

    def test_rejects_missing_duplicate_and_malformed_breakdown(self) -> None:
        valid = self.system_log.read_text(encoding="ascii")
        breakdown = next(line for line in valid.splitlines() if line.startswith("PERF_BREAKDOWN"))
        without = "\n".join(
            line for line in valid.splitlines() if not line.startswith("PERF_BREAKDOWN")
        ) + "\n"
        malformed = valid.replace("fir_out=64", "fir_out=nope")
        duplicate = valid + breakdown + "\n"
        for value in (without, malformed, duplicate):
            with self.subTest(value=value):
                self.system_log.write_text(value, encoding="ascii")
                with self.assertRaises(perf_gate.PerfError):
                    self.collect()

    def test_rejects_breakdown_cycle_beat_and_fir_count_mismatches(self) -> None:
        valid = self.system_log.read_text(encoding="ascii")
        breakdown = next(line for line in valid.splitlines() if line.startswith("PERF_BREAKDOWN"))
        mutations = (
            ("end=350 cycles=251", "end=348 cycles=249"),
            ("r_beats=32", "r_beats=31"),
            ("ar=2", "ar=3"),
            ("fir_in=64", "fir_in=63"),
            ("fir_out=64", "fir_out=63"),
        )
        for old, new in mutations:
            with self.subTest(field=old):
                self.system_log.write_text(
                    valid.replace(breakdown, breakdown.replace(old, new)), encoding="ascii"
                )
                with self.assertRaises(perf_gate.PerfError):
                    self.collect()

    def test_rejects_input_cause_presence_window_and_count_mismatches(self) -> None:
        valid = self.system_log.read_text(encoding="ascii")
        cause = next(line for line in valid.splitlines() if line.startswith("PERF_INPUT_CAUSE"))
        without = "\n".join(
            line for line in valid.splitlines() if not line.startswith("PERF_INPUT_CAUSE")
        ) + "\n"
        duplicate = valid + cause + "\n"
        malformed_window = valid.replace(
            "start=100 end=350 cycles=251 dma_clear=0",
            "start=101 end=350 cycles=250 dma_clear=0",
        )
        bad_sum = valid.replace("other=0 total=0", "other=0 total=1")
        bad_fin_bp = valid.replace("fin_bp=0", "fin_bp=1")
        for value in (without, duplicate, malformed_window, bad_sum, bad_fin_bp):
            with self.subTest(value=value):
                self.system_log.write_text(value, encoding="ascii")
                with self.assertRaises(perf_gate.PerfError):
                    self.collect()


if __name__ == "__main__":
    unittest.main()
