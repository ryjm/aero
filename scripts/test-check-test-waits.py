#!/usr/bin/env python3
"""Unit tests for scripts/check-test-waits.py and the allowlist ratchet in scripts/swift_ratchet.py.

Proves:
1. A fixed wait in a unit test fails unless the allowlist lists its file, enclosing declaration and rule, and only up to
   the listed count; an edit that moves it to another line does not matter.
2. Scopes name the enclosing types and functions, not closures or control flow.
3. A full-tree run fails on an entry that allows more than the tree holds, and any run on an entry without a reason.
4. It reports the real past mistake: 8435012 slept 100 ms twice in SeerReviewSessionTests for the store to consume a
   fact, which 4733f56 replaced with a wait on SeerStore.primaryFactsHandled. The fixture holds those two tests verbatim
   (8435012:App/AeroTests/SeerReviewSessionTests.swift lines 664-727), so the test needs no Git history.
5. The current tree passes.
"""
from __future__ import annotations

import importlib.util
import pathlib
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))
import swift_ratchet  # noqa: E402

SPEC = importlib.util.spec_from_file_location("check_test_waits", ROOT / "scripts/check-test-waits.py")
assert SPEC is not None and SPEC.loader is not None
lint = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(lint)

PATH = "App/AeroTests/ExampleTests.swift"


def swift(*body: str) -> str:
    """A test function whose body is `body`, one statement per line, starting on line 4."""
    return "\n".join(["import Testing", "", "@Test func waitsForTheStore() async throws {", *(f"    {b}" for b in body), "}", ""])


def allowing(count: int, scope: str = "waitsForTheStore", what: str = "fixed Task.sleep") -> dict:
    return {swift_ratchet.Key(PATH, scope, what): (count, "a reason")}


class CheckTestWaitsTests(unittest.TestCase):
    def test_flags_a_wait_the_allowlist_does_not_list(self) -> None:
        errors = lint.check_source(swift("try await Task.sleep(for: .milliseconds(100))"), PATH, {})
        self.assertEqual(len(errors), 1, errors)
        self.assertTrue(errors[0].startswith(f"{PATH}:4: fixed Task.sleep (waitsForTheStore is not in test-waits.tsv); "), errors[0])

    def test_flags_each_kind_of_wait_the_ui_test_lint_forbids(self) -> None:
        for statement in (
            "Thread.sleep(forTimeInterval: 0.5)",
            "RunLoop.main.run(until: Date().addingTimeInterval(0.05))",
            "DispatchQueue.main.asyncAfter(deadline: .now() + 1) {}",
            "while Date() < deadline {}",
            "idle.isInverted = true",
        ):
            with self.subTest(statement):
                self.assertEqual(len(lint.check_source(swift(statement), PATH, {})), 1)

    def test_accepts_a_listed_wait_on_any_line(self) -> None:
        sleep = "try await Task.sleep(for: .milliseconds(100))"
        self.assertEqual(lint.check_source(swift(sleep), PATH, allowing(1)), [])
        self.assertEqual(lint.check_source(swift("let store = Store()", "", sleep), PATH, allowing(1)), [])

    def test_flags_a_wait_beyond_the_listed_count(self) -> None:
        sleep = "try await Task.sleep(for: .milliseconds(100))"
        errors = lint.check_source(swift(sleep, "store.emit()", sleep), PATH, allowing(1))
        self.assertEqual(len(errors), 1, errors)
        self.assertIn(":4: fixed Task.sleep (2 in waitsForTheStore, test-waits.tsv allows 1, also lines 6); ", errors[0])

    def test_an_entry_covers_only_its_own_function_and_rule(self) -> None:
        source = swift("try await Task.sleep(for: .milliseconds(100))")
        self.assertEqual(len(lint.check_source(source, PATH, allowing(1, scope="otherTest"))), 1)
        self.assertEqual(len(lint.check_source(source, PATH, allowing(1, what="fixed Thread.sleep"))), 1)

    def test_ignores_waits_in_comments_strings_and_declarations(self) -> None:
        source = swift(
            "// try await Task.sleep(for: .seconds(1))",
            'let note = "Thread.sleep(forTimeInterval: 1)"',
            "func sleep(_ duration: Duration) throws {}",
        )
        self.assertEqual(lint.check_source(source, PATH, {}), [])

    def test_names_enclosing_types_and_functions_but_not_closures(self) -> None:
        source = "\n".join([
            "struct Ship {",
            "    var ready: Bool { true }",
            "    func hold(_ endpoint: String) async {",
            "        Task { if ready { try? await Task.sleep(for: .seconds(1)) } }",
            "    }",
            "    static func make() -> Ship { Ship() }",
            "}",
            "extension Ship {",
            "    init(name: String) { try? await Task.sleep(for: .seconds(1)) }",
            "}",
            "func free() { try? await Task.sleep(for: .seconds(1)) }",
            "try? await Task.sleep(for: .seconds(1))",
        ])
        scopes = {k.scope: v for k, v in lint.find(source, PATH).items()}
        self.assertEqual(scopes, {"Ship.hold": [4], "Ship.init": [9], "free": [11], swift_ratchet.TOP_LEVEL: [12]})

    def test_a_full_tree_run_fails_on_an_entry_the_tree_no_longer_needs(self) -> None:
        found = {swift_ratchet.Key(PATH, "waitsForTheStore", "fixed Task.sleep"): [4]}
        self.assertEqual(swift_ratchet.compare(found, allowing(1), "test-waits.tsv", "fix", full_tree=True), [])
        stale = swift_ratchet.compare(found, allowing(2), "test-waits.tsv", "fix", full_tree=True)
        self.assertEqual(len(stale), 1, stale)
        self.assertIn("allows 2 fixed Task.sleep but the tree holds 1; lower the count", stale[0])
        self.assertEqual(swift_ratchet.compare({}, allowing(1), "test-waits.tsv", "fix", full_tree=False), [])

    def test_rejects_an_entry_without_a_reason_or_a_count(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            listed = pathlib.Path(tmp) / "list.tsv"
            listed.write_text(f"# header\n{PATH}\tf\tfixed Task.sleep\t1\t \n{PATH}\tg\tfixed Task.sleep\tone\twhy\n", encoding="utf-8")
            entries, errors = swift_ratchet.load(listed)
        self.assertEqual(entries, {})
        self.assertEqual(len(errors), 2, errors)
        self.assertIn("gives no reason", errors[0])

    def test_reports_the_review_session_sleeps_from_8435012(self) -> None:
        fixture = ROOT / "scripts/fixtures/test-waits/seerReviewSession-8435012.swift"
        allowed, _ = swift_ratchet.load(lint.ALLOWLIST)
        errors = lint.check_source(fixture.read_text(encoding="utf-8"), "App/AeroTests/SeerReviewSessionTests.swift", allowed)
        self.assertEqual(len(errors), 2, errors)
        self.assertTrue(errors[0].startswith("App/AeroTests/SeerReviewSessionTests.swift:26: fixed Task.sleep "), errors[0])
        self.assertIn("seerCoalescedFactsCannotRestoreAnInvalidatedProof", errors[0])
        self.assertTrue(errors[1].startswith("App/AeroTests/SeerReviewSessionTests.swift:51: fixed Task.sleep "), errors[1])

    def test_the_current_tree_passes(self) -> None:
        files = swift_ratchet.collect_files([], lint.DIRECTORIES)
        self.assertTrue(any(path.name == "SeerReviewSessionTests.swift" for path in files))
        self.assertEqual(swift_ratchet.check_tree([], ROOT, lint.find, lint.DIRECTORIES, lint.ALLOWLIST, lint.FIX), [])


if __name__ == "__main__":
    unittest.main()
