"""Reject inconsistent performance windows before making tradeoff claims."""

from __future__ import annotations

import sys
import tempfile
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[4]
sys.path.insert(0, str(ROOT / "tools" / "performance"))

import perf_tradeoff  # noqa: E402
from perf_gate import PerfError  # noqa: E402


class PerfTradeoffTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        root = Path(self.tmp.name)
        self.case_file = root / "case.txn"
        self.wait_log = root / "wait.log"
        self.zero_log = root / "zero.log"
        self.case_file.write_text("case64 1200 4 64\n", encoding="ascii")
        self.write_log(self.wait_log, "wait", 251)
        self.write_log(self.zero_log, "zero_extra_wait", 218)

    def write_log(self, path: Path, mode: str, cycles: int) -> None:
        path.write_text(
            "PERF_DDR_PAYLOAD src=0x60001000 dst=0x60002000 samples=64 bytes_read=128 bytes_write=128 r_beats=32 w_beats=32 ar=2 aw=2\n"
            "PERF_UART_OBSERVE start=900 end=1200 cycles=301 start_bytes=10 bytes=1015 total_bytes=1025\n"
            f"PERF_SYSTEM case=case64 samples=64 cycles={cycles} (behavior DDR model)\n"
            f"PERF_BREAKDOWN mode={mode} window=first_ddr_src_ar_to_last_ddr_dst_b "
            f"start=100 end={100 + cycles - 1} cycles={cycles} r_beats=32 w_beats=32 "
            "ar=2 aw=2 fir_in=64 fir_out=64 r_stall=0 w_stall=1 "
            "fin_starve=20 fin_bp=0 fout_starve=10 fout_bp=0 rfw_overlap=0 "
            "rd_model_gap=40 rf_overlap=7 fw_overlap=14\n"
            f"PERF_INPUT_CAUSE window=first_ddr_src_ar_to_last_ddr_dst_b "
            f"start=100 end={100 + cycles - 1} cycles={cycles} "
            "dma_clear=0 fir_core_not_ready=0 other=0 total=0\n",
            encoding="ascii",
        )

    def test_valid_comparison(self) -> None:
        report = perf_tradeoff.compare(self.wait_log, self.zero_log, self.case_file)
        self.assertEqual(report["removed_wait_cycles"], 33)
        self.assertAlmostEqual(report["speedup"], 251 / 218)
        self.assertIn("consecutive RVALID", report["note"])

    def test_rejects_wrong_beat_count(self) -> None:
        content = self.wait_log.read_text(encoding="ascii").replace("r_beats=32", "r_beats=31")
        self.wait_log.write_text(content, encoding="ascii")
        with self.assertRaisesRegex(PerfError, "beat"):
            perf_tradeoff.compare(self.wait_log, self.zero_log, self.case_file)

    def test_rejects_window_mismatch_and_duplicate(self) -> None:
        content = self.zero_log.read_text(encoding="ascii").replace("cycles=218", "cycles=217", 1)
        self.zero_log.write_text(content, encoding="ascii")
        with self.assertRaisesRegex(PerfError, "does not match"):
            perf_tradeoff.compare(self.wait_log, self.zero_log, self.case_file)
        self.write_log(self.zero_log, "zero_extra_wait", 218)
        self.zero_log.write_text(self.zero_log.read_text(encoding="ascii") * 2, encoding="ascii")
        with self.assertRaisesRegex(PerfError, "expected one PERF_BREAKDOWN"):
            perf_tradeoff.compare(self.wait_log, self.zero_log, self.case_file)

    def test_rejects_input_cause_mismatch(self) -> None:
        valid = self.wait_log.read_text(encoding="ascii")
        cause = next(line for line in valid.splitlines() if line.startswith("PERF_INPUT_CAUSE"))
        without = "\n".join(
            line for line in valid.splitlines() if not line.startswith("PERF_INPUT_CAUSE")
        ) + "\n"
        duplicate = valid + cause + "\n"
        bad_window = valid.replace(
            "start=100 end=350 cycles=251 dma_clear=0",
            "start=101 end=350 cycles=250 dma_clear=0",
        )
        bad_total = valid.replace("other=0 total=0", "other=0 total=1")
        for value in (without, duplicate, bad_window, bad_total):
            with self.subTest(value=value):
                self.wait_log.write_text(value, encoding="ascii")
                with self.assertRaises(PerfError):
                    perf_tradeoff.compare(self.wait_log, self.zero_log, self.case_file)


if __name__ == "__main__":
    unittest.main()
