"""Exercise the actual log collector embedded in the iOS UI workflow."""

import subprocess
import textwrap
import unittest
from pathlib import Path


WORKFLOW = Path(__file__).resolve().parents[1] / ".github/workflows/ios-ui.yml"
MIB = 1024**2
CHATTY = (
    b'    "XC_kAXXCAttributeChildren" = (12345);\n'
    b'}: (no error) for children using XC_kAXXCAttributeChildren\n'
    b'2026-12-08 12:35:52.668 Df Hardset[2574:4216a] Sending idle reply with error: (null)\n'
) * 20_000


def collect(stream, contents):
    shell = WORKFLOW.read_text().split("          cap_ui_log() {\n", 1)[1]
    shell = shell.split("\n          }\n", 1)[0]
    return subprocess.run(
        ["bash", "-e", "-c", textwrap.dedent(shell), "cap_ui_log", stream],
        input=contents,
        capture_output=True,
        check=True,
        timeout=10,
    )


class UILogCaptureTests(unittest.TestCase):
    def test_small_stderr_is_preserved_verbatim(self):
        contents = b"swift runtime details\nFatal error: invalid index\nlast line"
        for sample in (b"", contents):
            result = collect("stderr", sample)
            self.assertEqual(result.stdout, sample)
            self.assertEqual(result.stderr, b"")

    def test_unified_header_early_errors_and_latest_tail_survive_a_flood(self):
        header = (
            b"getpwuid_r did not find a match for uid 501\n"
            b'Filtering the log data using "process == Hardset"\n'
            b"Timestamp               Ty Process[PID:TID]\n"
        )
        diagnostics = (
            b"2026-12-08 12:35:57.422 E  Hardset[2574:420db] XC_kAXXC invalid value\n"
            b"    details from the error record\n"
            b"2026-12-08 12:35:57.423 F  Hardset[2574:420db] invalid state\n"
        )
        result = collect("unified", header + b"old context\n" + diagnostics + CHATTY + b"last line\n")
        self.assertTrue(result.stdout.startswith(header + b"[CI log cap:"))
        self.assertIn(diagnostics, result.stdout)
        self.assertNotIn(b"old context", result.stdout)
        self.assertTrue(result.stdout.endswith(b"last line\n"))
        self.assertLess(len(result.stdout), 3 * MIB)
        self.assertEqual(result.stderr, b"")

    def test_stderr_keeps_swift_fatal_errors_and_untyped_failures(self):
        diagnostics = (
            b"Hardset/Logger.swift:90: Fatal error: bad state\n"
            b"    0 Hardset  0x12345\n"
            b"Database could not open XC_kAXXC fixture\n"
        )
        result = collect("stderr", diagnostics + CHATTY + b"last line")
        self.assertIn(diagnostics, result.stdout)
        self.assertTrue(result.stdout.endswith(b"last line"))
        self.assertLess(len(result.stdout), 3 * MIB)
        self.assertEqual(result.stderr, b"")

    def test_diagnostic_overflow_and_an_oversized_line_are_bounded(self):
        errors = (b"Error: " + b"x" * 1000 + b"\n") * 12_000
        result = collect("stderr", errors + b"x" * (12 * MIB) + b"\nFatal error: latest\n")
        self.assertLess(len(result.stdout), 11 * MIB)
        self.assertTrue(result.stdout.endswith(b"Fatal error: latest\n"))
        self.assertIn(b"older diagnostic lines", result.stdout)
        self.assertIn(b"::warning::stderr log exceeded its diagnostic budget", result.stderr)


if __name__ == "__main__":
    unittest.main()
