#!/usr/bin/env python3
"""Unit tests for scripts/check-swift-comments.py.

Proves the lint:
1. Flags a `//` comment the allowlist does not list for its file and enclosing declaration, and one beyond its count.
2. Accepts `///` doc comments, `// uitest-wait:` markers, Package.swift's tools version, and `//` inside strings.
3. Reports the real past mistake: the comment 560eb88 dropped from fakeLiveChannelRejectsAnotherAuthenticatedIdentity.
   The fixture holds that test verbatim (560eb88^:Tests/AeroKitTests/FakeEyreQualityTests.swift lines 73-94), so the
   test needs no Git history.
4. The current tree passes.
"""
from __future__ import annotations

import importlib.util
import pathlib
import sys
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))
import swift_ratchet  # noqa: E402

SPEC = importlib.util.spec_from_file_location("check_swift_comments", ROOT / "scripts/check-swift-comments.py")
assert SPEC is not None and SPEC.loader is not None
lint = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(lint)

PATH = "Sources/AeroKit/Example.swift"


def swift(*body: str) -> str:
    """A function whose body is `body`, one statement per line, starting on line 2."""
    return "\n".join(["func send() {", *(f"    {b}" for b in body), "}", ""])


class CheckSwiftCommentsTests(unittest.TestCase):
    def test_flags_an_unlisted_comment(self) -> None:
        for line in ("// Retry once.", "retry() // once", "//"):
            with self.subTest(line):
                errors = lint.check_source(swift(line), PATH, {})
                self.assertEqual(len(errors), 1, errors)
                self.assertTrue(errors[0].startswith(f"{PATH}:2: // comment (send is not in swift-comments.tsv); "), errors[0])

    def test_counts_lines_against_the_entry(self) -> None:
        allowed = {swift_ratchet.Key(PATH, "send", lint.WHAT): (1, "predates the rule")}
        self.assertEqual(lint.check_source(swift("retry()", "// Retry once."), PATH, allowed), [])
        errors = lint.check_source(swift("// Retry once.", "retry()", "// And again."), PATH, allowed)
        self.assertEqual(len(errors), 1, errors)
        self.assertIn("(2 in send, swift-comments.tsv allows 1, also lines 4)", errors[0])

    def test_accepts_what_is_not_a_line_comment(self) -> None:
        source = swift(
            "/// Sends the form.",
            "Thread.sleep(forTimeInterval: 1) // uitest-wait: the frame cadence has no signal",
            'let url = "http://localhost:8080//apps"',
            'let raw = #"a // b"#',
            "/* a block */",
        )
        self.assertEqual(lint.check_source(source, PATH, {}), [])
        self.assertEqual(lint.check_source("// swift-tools-version:6.0\nimport PackageDescription\n", "Package.swift", {}), [])

    def test_reports_the_comment_560eb88_dropped(self) -> None:
        fixture = ROOT / "scripts/fixtures/swift-comments/fakeEyreQuality-560eb88-parent.swift"
        allowed, _ = swift_ratchet.load(lint.ALLOWLIST)
        errors = lint.check_source(fixture.read_text(encoding="utf-8"), "Tests/AeroKitTests/FakeEyreQualityTests.swift", allowed)
        self.assertEqual(len(errors), 1, errors)
        self.assertTrue(
            errors[0].startswith(
                "Tests/AeroKitTests/FakeEyreQualityTests.swift:17: // comment "
                "(fakeLiveChannelRejectsAnotherAuthenticatedIdentity is not in swift-comments.tsv); "
            ),
            errors[0],
        )

    def test_the_current_tree_passes(self) -> None:
        self.assertEqual(swift_ratchet.check_tree([], ROOT, lint.find, lint.SOURCES, lint.ALLOWLIST, lint.FIX), [])


if __name__ == "__main__":
    unittest.main()
