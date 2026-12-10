import tempfile
import unittest
from pathlib import Path

from phase_runner import read_manifest, read_results, selected_manifest, timed_out


class PhaseRunnerTest(unittest.TestCase):
    def test_select_phase_and_reject_unassigned_test(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            tests = root / "checks"
            tests.mkdir()
            (tests / "tests.conf").write_text(
                "[headless]\n# phase: logic\nlogic\n[cleanup]\n# phase: cleanup\ncleanup\n")
            for name in ("logic", "cleanup"):
                (tests / f"{name}.gd").touch()
            phases = {"logic": "headless", "cleanup": "cleanup"}
            suite = read_manifest(root, phases, test_dir="checks", suffix=".gd")
            self.assertEqual(selected_manifest(suite, "cleanup"), ("[cleanup]\ncleanup\n", ["cleanup"]))
            (tests / "unassigned.gd").touch()
            with self.assertRaisesRegex(ValueError, "未登録: unassigned"):
                read_manifest(root, phases, test_dir="checks", suffix=".gd")

    def test_reports_keep_failures_and_flag_duplicate_results(self):
        results = read_results([
            "  boot                         OK\n",
            "  logic                        時間切れ(30s)\n",
            "      test diagnostic\n",
            "  repeated                     OK\n",
            "  repeated                     OK\n",
        ], ["logic", "repeated", "missing"])
        self.assertEqual(results["logic"], ("時間切れ(30s)", ["test diagnostic"]))
        self.assertTrue(timed_out("logic", results["logic"][0]))
        self.assertFalse(timed_out("repeated", results["repeated"][0]))
        self.assertEqual(results["repeated"][0], "重複した結果")
        self.assertNotIn("missing", results)


if __name__ == "__main__":
    unittest.main()
