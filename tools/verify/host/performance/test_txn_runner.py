"""Offline regression for the shared board transaction host utility."""

from __future__ import annotations

import sys
import tempfile
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[4]
sys.path.insert(0, str(ROOT / "tools" / "performance"))

import txn_runner  # noqa: E402


class TxnRunnerTests(unittest.TestCase):
    def setUp(self) -> None:
        self.txn = txn_runner.Transaction("ut_avg9", 1200, 4, 64)

    def reference_rows(self) -> list[str]:
        """Build CSV from explicit FIR taps, independently of the runner model."""
        taps = [3641, 3641, 3641, 3641, 3640, 3641, 3641, 3641, 3641]

        def input_sample(index: int) -> int:
            return self.txn.amplitude if (index // self.txn.half_period) % 2 == 0 else -self.txn.amplitude

        rows = [f"BEGIN,{self.txn.count},avg9"]
        for index in range(self.txn.count):
            accumulator = sum(
                input_sample(index - tap_index) * coefficient
                for tap_index, coefficient in enumerate(taps)
                if index >= tap_index
            )
            magnitude = abs(accumulator)
            rounded = (magnitude + 16384) // 32768
            output = -rounded if accumulator < 0 else rounded
            output = max(-32768, min(32767, output))
            rows.append(f"{index},{input_sample(index)},{output}")
        return rows

    def make_capture(self, performance: str | None = "PERF_BOARD_CPU samples=64 cycles=256") -> str:
        rows = self.reference_rows()
        rows.extend(["END", "DDR FIR PASS"])
        if performance is not None:
            rows.append(performance)
        return "\r\n".join(rows) + "\r\n"

    def test_configured_82_tap_filter_uses_current_sample_and_checks_full_csv(self) -> None:
        txn = txn_runner.Transaction("order82",1200,4,256,False,82)
        self.assertIn(b"filter avg 82\r\n",txn_runner.commands_for(txn))
        coefficients = [399]*40 + [424,424] + [399]*40
        rows = ["BEGIN,256,avg82"]
        for index in range(256):
            total = sum((1200 if ((index-tap)//4)%2 == 0 else -1200)*value
                        for tap,value in enumerate(coefficients) if index >= tap)
            value = (abs(total)+16384)//32768
            value = -value if total < 0 else value
            rows.append(f"{index},{1200 if (index//4)%2 == 0 else -1200},{value}")
        rows += ["END","BRAM FIR PASS"]
        txn_runner.validate_capture(txn,"\n".join(rows))
        self.assertEqual(txn_runner.avg9_q15(txn,0),15)
        self.assertEqual(txn_runner.avg9_q15(self.txn,0),133)
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp)/"order.txn"
            path.write_text("order82 1200 4 256 avg82\n")
            self.assertEqual(txn_runner.load_case(path),txn)
            path.write_text("bad 1200 4 256 avg83\n")
            with self.assertRaises(txn_runner.TxnError): txn_runner.load_case(path)

    def test_loads_valid_transaction(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "case.txn"
            path.write_text("unit_avg9 1200 4 64\n", encoding="ascii")
            self.assertEqual(
                txn_runner.load_case(path),
                txn_runner.Transaction("unit_avg9", 1200, 4, 64),
            )

    def test_loads_quiet_long_transaction(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "case.txn"
            path.write_text("unit_long 32767 128 65536 quiet\n", encoding="ascii")
            self.assertEqual(
                txn_runner.load_case(path),
                txn_runner.Transaction("unit_long", 32767, 128, 65536, True),
            )

    def test_rejects_illegal_transaction_fields_and_ranges(self) -> None:
        invalid_cases = [
            "only three fields 1 2\n",
            "bad/id 1200 4 64\n",
            "unit nope 4 64\n",
            "unit 0 4 64\n",
            "unit 1200 129 64\n",
            "unit 1200 4 63\n",
            "unit 1200 4 259\n",
            "unit 32768 4 64\n",
            "unit 1200 4 65538 quiet\n",
            "unit 1200 4 64 noisy\n",
            "unit 1200 4 64 extra\n",
        ]
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "invalid.txn"
            for content in invalid_cases:
                with self.subTest(content=content):
                    path.write_text(content, encoding="ascii")
                    with self.assertRaises(txn_runner.TxnError):
                        txn_runner.load_case(path)

    def test_accepts_ordered_csv_and_cpu_performance(self) -> None:
        result = txn_runner.validate_capture(self.txn, self.make_capture())
        self.assertEqual(result.performance_cycles, 256)
        self.assertFalse(result.performance_invalid)

    def test_accepts_bram_capture(self) -> None:
        capture = self.make_capture().replace("DDR FIR PASS", "BRAM FIR PASS")
        result = txn_runner.validate_capture(self.txn, capture)
        self.assertEqual(result.performance_cycles, 256)

    def test_rejects_tampered_output_sample(self) -> None:
        rows = self.make_capture().splitlines()
        rows[1 + 10] = rows[1 + 10].rsplit(",", 1)[0] + ",1234"
        with self.assertRaisesRegex(txn_runner.TxnError, "sample 10 output"):
            txn_runner.validate_capture(self.txn, "\n".join(rows))

    def test_rejects_reordered_and_missing_csv_rows(self) -> None:
        rows = self.make_capture().splitlines()
        rows[1], rows[2] = rows[2], rows[1]
        with self.assertRaisesRegex(txn_runner.TxnError, "sample index=1, expected 0"):
            txn_runner.validate_capture(self.txn, "\n".join(rows))

        rows = self.make_capture().splitlines()
        del rows[64]
        with self.assertRaisesRegex(txn_runner.TxnError, "END after 63 samples"):
            txn_runner.validate_capture(self.txn, "\n".join(rows))

    def test_rejects_wrong_performance_count_and_zero_cycles(self) -> None:
        for perf_line, expected in (
            ("PERF_BOARD_CPU samples=63 cycles=256", "performance samples=63, expected 64"),
            ("PERF_BOARD_CPU samples=64 cycles=0", "performance cycles must be > 0"),
        ):
            with self.subTest(perf_line=perf_line):
                with self.assertRaisesRegex(txn_runner.TxnError, expected):
                    txn_runner.validate_capture(self.txn, self.make_capture(perf_line))

    def test_invalid_performance_keeps_functional_result_but_marks_invalid(self) -> None:
        result = txn_runner.validate_capture(
            self.txn,
            self.make_capture("PERF_BOARD_INVALID samples=64 reason=systick_wrap"),
        )
        self.assertIsNone(result.performance_cycles)
        self.assertTrue(result.performance_invalid)

    def test_legacy_capture_passes_functionally_without_performance(self) -> None:
        result = txn_runner.validate_capture(self.txn, self.make_capture(None))
        self.assertIsNone(result.performance_cycles)
        self.assertFalse(result.performance_invalid)

    def test_quiet_summary_and_command_are_independently_checked(self) -> None:
        txn = txn_runner.Transaction("quiet_avg9", 32767, 7, 4096, True)
        input_hash, output_hash = txn_runner.expected_hashes(txn)
        capture = (
            "PERF_BOARD_CPU samples=4096 cycles=12345\r\n"
            f"SUMMARY,4096,avg9,{input_hash:08x},{output_hash:08x}\r\n"
            "DDR FIR PASS\r\n"
        )
        result = txn_runner.validate_capture(txn, capture)
        self.assertEqual(result.performance_cycles, 12345)
        self.assertEqual(
            txn_runner.commands_for(txn),
            b"square 32767 7 4096\r\nfilter avg9\r\nstart quiet\r\n",
        )

    def test_quiet_summary_rejects_tampered_hash_and_csv_mode(self) -> None:
        txn = txn_runner.Transaction("quiet_avg9", 1200, 4, 64, True)
        input_hash, output_hash = txn_runner.expected_hashes(txn)
        bad_capture = (
            f"SUMMARY,64,avg9,{input_hash:08x},{output_hash ^ 1:08x}\n"
            "DDR FIR PASS\n"
        )
        with self.assertRaisesRegex(txn_runner.TxnError, "output hash"):
            txn_runner.validate_capture(txn, bad_capture)
        with self.assertRaisesRegex(txn_runner.TxnError, "unexpectedly emitted BEGIN"):
            txn_runner.validate_capture(txn, "BEGIN,64,avg9\nEND\nDDR FIR PASS\n")


if __name__ == "__main__":
    unittest.main()
