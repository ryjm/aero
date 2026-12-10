#!/usr/bin/env python3
"""Unit tests for scripts/check-uitest-waits.py.

Proves the lint:
1. Flags every fixed-time wait it forbids, naming the shared helper that replaces it.
2. Ignores the same text inside comments and strings, raw strings and interpolations included, and reports a wait
   right after them.
3. Accepts a line marked `// uitest-wait: <reason>`, and rejects an empty or stale marker.
4. Reports the real past mistake: the flow shots' openIsland slept 0.5 s after tapping the island.
   The fixture holds that function verbatim (40cb71c^:App/AeroUITests/FlowShotTests.swift lines 213-218),
   so the test needs no Git history. The current tree passes.
"""
from __future__ import annotations

import importlib.util
import pathlib
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
SPEC = importlib.util.spec_from_file_location("check_uitest_waits", ROOT / "scripts/check-uitest-waits.py")
assert SPEC is not None and SPEC.loader is not None
lint = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(lint)


def swift(*body: str) -> str:
    """A test method whose body is `body`, one statement per line, starting on line 4."""
    lines = ["import XCTest", "", "func testSomething() {"]
    lines += [f"    {line}" for line in body]
    lines += ["}", ""]
    return "\n".join(lines)


FORBIDDEN = {
    "Thread.sleep": "Thread.sleep(forTimeInterval: 0.5)",
    "usleep": "usleep(500_000)",
    "sleep": "sleep(1)",
    "Task.sleep": "try await Task.sleep(nanoseconds: 500_000_000)",
    "RunLoop.current.run": "RunLoop.current.run(until: Date().addingTimeInterval(0.2))",
    "RunLoop.main.run": "RunLoop.main.run(until: .now)",
    "Timer.scheduledTimer": "Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { _ in }",
    "Timer()": "let timer = Timer(timeInterval: 1, repeats: false) { _ in }",
    "asyncAfter": "DispatchQueue.main.asyncAfter(deadline: .now() + 1) {}",
    "unfulfilled expectation": "_ = XCTWaiter.wait(for: [XCTestExpectation(description: \"idle\")], timeout: 5)",
    "unfulfilled expectation, instance wait": "wait(for: [expectation(description: \"idle\")], timeout: 5)",
    "unfulfilled expectation, async": "await fulfillment(of: [XCTestExpectation(description: \"idle\")], timeout: 5)",
    "wall-clock deadline": "while Date() < deadline, !button.exists {}",
    "uptime deadline": "while ProcessInfo.processInfo.systemUptime < deadline, !button.exists {}",
    "repeat until a deadline": "repeat { button.tap() } while Date() < deadline",
}

NEGATIVE_PROOFS = {
    "XCTAssertFalse waitForExistence": "XCTAssertFalse(app.buttons[\"Reload\"].waitForExistence(timeout: 1))",
    "XCTAssertFalse waitForLabel": "XCTAssertFalse(row.waitForLabel(\"Ready\", timeout: 3))",
    "XCTAssertFalse waitForValue": "XCTAssertFalse(row.waitForValue(\"2 posts\", timeout: 3))",
    "XCTAssertFalse waitForAbsence": "XCTAssertFalse(banner.waitForAbsence(timeout: 3))",
    "negated waitForLabel": "XCTAssertTrue(!element(\"row\", app).waitForLabel(\"Ready\", timeout: 3))",
    "XCTAssertNil settledFrame": "XCTAssertNil(tile.settledFrame(timeout: 2))",
    "timedOut": "XCTAssertEqual(XCTWaiter.wait(for: [switched], timeout: 3), .timedOut)",
    "== .timedOut": "XCTAssert(XCTWaiter().wait(for: [switched], timeout: 3) == .timedOut)",
    "not .completed": "XCTAssertNotEqual(XCTWaiter.wait(for: [switched], timeout: 3), .completed)",
    "waitForExistence equal to false": "XCTAssertEqual(row.waitForExistence(timeout: 3), false)",
    "false equal to waitForLabel": "XCTAssertEqual(false, row.waitForLabel(\"Ready\", timeout: 3))",
    "== false in a clause": "XCTAssertTrue(row.exists && row.waitForExistence(timeout: 3) == false)",
    "waitForAbsence not true": "XCTAssertNotEqual(banner.waitForAbsence(timeout: 3), true)",
    "inverted expectation": "switched.isInverted = true",
}

# Code that reads a clock, a timeout or a wait without waiting on time.
ALLOWED = {
    "URLError(.timedOut)": "let failure = URLError(.timedOut)",
    "URLError code in an assertion": "XCTAssertEqual(error.code, URLError(.timedOut).code)",
    "URLError code against .timedOut": "XCTAssertEqual(error.code, .timedOut)",
    "URLError code compared to .timedOut": "XCTAssert(error.code == .timedOut)",
    "wait equal to true": "XCTAssertEqual(row.waitForExistence(timeout: 3), true)",
    "if on an expiry": "if Date() < expiry { refresh() }",
    "guard on an expiry": "guard Date() < expiry else { return }",
    "while not on the clock": "while index < posts.count { index += 1 }",
    "positive wait": "XCTAssertTrue(row.waitForLabel(\"Ready\", timeout: 3))",
    "absent or gone": "XCTAssertTrue(!banner.exists || banner.waitForAbsence(timeout: 2))",
    "completed wait": "XCTAssertEqual(XCTWaiter.wait(for: [loaded], timeout: 5), .completed)",
    "not timed out": "XCTAssertNotEqual(XCTWaiter.wait(for: [loaded], timeout: 5), .timedOut)",
    "XCTAssertFalse on state": "XCTAssertFalse(row.exists)",
    "XCTAssertNil on a lookup": "XCTAssertNil(posts.first)",
    "a fake's own sleep method": "func sleep(_ duration: Duration) throws { seen.append(duration) }",
    "calling a fake's sleep": "try sleeps.sleep(.seconds(1))",
}


class CheckUITestWaitsTests(unittest.TestCase):
    def test_flags_each_forbidden_wait_and_names_the_fix(self) -> None:
        for name, statement in {**FORBIDDEN, **NEGATIVE_PROOFS}.items():
            with self.subTest(name):
                errors = lint.check_source(swift(statement), "Test.swift")
                self.assertEqual(len(errors), 1, errors)
                self.assertTrue(errors[0].startswith("Test.swift:4: "), errors[0])
                self.assertIn(lint.CANONICAL, errors[0])

    def test_negative_proofs_point_at_absence_and_assert_holds(self) -> None:
        for name, statement in NEGATIVE_PROOFS.items():
            with self.subTest(name):
                errors = lint.check_source(swift(statement), "Test.swift")
                self.assertIn("waitForAbsence", errors[0])
                self.assertIn("assertHolds", errors[0])

    def test_accepts_code_that_does_not_wait_on_time(self) -> None:
        for name, statement in ALLOWED.items():
            with self.subTest(name):
                self.assertEqual(lint.check_source(swift(statement), "Test.swift"), [])

    def test_flags_a_local_expectation_that_is_only_waited_on(self) -> None:
        for declaration in ("let idle = XCTestExpectation(description: \"idle\")", "let idle = expectation(description: \"idle\")"):
            with self.subTest(declaration):
                errors = lint.check_source(swift(declaration, "_ = XCTWaiter.wait(for: [idle], timeout: 5)"), "Test.swift")
                self.assertEqual(len(errors), 1, errors)
                self.assertTrue(errors[0].startswith("Test.swift:5: wait on an expectation nothing fulfils; "), errors[0])

    def test_accepts_a_local_expectation_that_something_fulfils(self) -> None:
        for use in ("app.onReady = { ready.fulfill() }", "observe(ready)"):
            with self.subTest(use):
                source = swift("let ready = XCTestExpectation(description: \"ready\")", use, "wait(for: [ready], timeout: 5)")
                self.assertEqual(lint.check_source(source, "Test.swift"), [])

    def test_flags_a_failed_wait_held_in_a_local(self) -> None:
        cases = {
            "let result = XCTWaiter.wait(for: [switched], timeout: 3)": (
                "XCTAssertEqual(result, .timedOut)",
                "XCTAssert(result == .timedOut)",
                "XCTAssertNotEqual(result, .completed)",
            ),
            "let shown: Bool = row.waitForExistence(timeout: 3)": ("XCTAssertEqual(shown, false)", "XCTAssertFalse(shown)"),
        }
        for binding, checks in cases.items():
            for check in checks:
                with self.subTest(check):
                    errors = lint.check_source(swift(binding, check), "Test.swift")
                    self.assertEqual(len(errors), 1, errors)
                    self.assertTrue(errors[0].startswith("Test.swift:5: "), errors[0])
                    self.assertIn("assertHolds", errors[0])

    def test_accepts_a_local_that_holds_no_failed_wait(self) -> None:
        sources = {
            "a completed wait": swift("let result = XCTWaiter.wait(for: [loaded], timeout: 3)", "XCTAssertEqual(result, .completed)"),
            "a URLError": swift("let error = URLError(.timedOut)", "XCTAssertEqual(error.code, .timedOut)"),
            "a wait bound in a closed block": swift(
                "do {",
                "    let result = XCTWaiter.wait(for: [loaded], timeout: 3)",
                "    XCTAssertEqual(result, .completed)",
                "}",
                "XCTAssertEqual(result, .timedOut)",
            ),
        }
        for name, source in sources.items():
            with self.subTest(name):
                self.assertEqual(lint.check_source(source, "Test.swift"), [])

    def test_ignores_comments_and_strings(self) -> None:
        source = swift(
            "// Thread.sleep(forTimeInterval: 1) would be wrong here",
            "/// usleep(5) in a doc comment",
            "/* RunLoop.current.run(until: x)",
            "   sleep(1) */",
            "let note = \"Task.sleep(nanoseconds: 1) and Date() < deadline\"",
            "let block = \"\"\"",
            "    DispatchQueue.main.asyncAfter(deadline: .now()) {}",
            "    XCTAssertFalse(x.waitForExistence(timeout: 1)) .timedOut",
            "    \"\"\"",
            "XCTAssertTrue(button.waitForExistence(timeout: 5))",
        )
        self.assertEqual(lint.check_source(source, "Test.swift"), [])

    def test_ignores_raw_strings_and_reports_a_sleep_right_after_them(self) -> None:
        raw = {
            "comment opener": ['let json = #"{"body":"/*"}"#'],
            "one-hash closer inside two": ['let json = ##"{"a":"x"#, "b":"/*"}"##'],
            "escaped quote": ['let json = #"say \\#"/*\\#" Thread.sleep(forTimeInterval: 1)"#'],
            "interpolation": ['let json = #"{"id":"\\#(id)","note":"/*"}"#'],
            "multi-line": ['let json = #"""', '    """ /* Thread.sleep(forTimeInterval: 1) "#', '    """#'],
        }
        for name, lines in raw.items():
            with self.subTest(name):
                errors = lint.check_source(swift(*lines, "Thread.sleep(forTimeInterval: 1)"), "Test.swift")
                self.assertEqual(len(errors), 1, errors)
                self.assertTrue(errors[0].startswith(f"Test.swift:{4 + len(lines)}: fixed Thread.sleep; "), errors[0])

    def test_skips_interpolations_and_reports_a_sleep_right_after_them(self) -> None:
        interpolated = {
            "nested string": [r'let header = "Accept: \(accept ?? "*/*")"'],
            "nested parentheses": [r'let header = "Accept: \(String(describing: (accept ?? "*/*")))"'],
            "nested interpolation": [r'let path = "\("/*\(name)" + "/*")"'],
            "comment inside": [r'let header = "Accept: \(accept /* ) */ ?? "*/*")"'],
            "escaped backslash before a paren": [r'let path = "C:\\(" + "/*"'],
            "raw string": [r'let json = #"{"accept":"\#(accept ?? #"x"#)","note":"/*"}"#'],
            "two-hash raw string": [r'let json = ##"{"accept":"\##(accept ?? ##"x"##)","note":"/*"}"##'],
            "multi-line string": ['let body = """', r'    \(accept ?? """', "        */*", '        """)', '    """'],
        }
        for name, lines in interpolated.items():
            with self.subTest(name):
                errors = lint.check_source(swift(*lines, "Thread.sleep(forTimeInterval: 1)"), "Test.swift")
                self.assertEqual(len(errors), 1, errors)
                self.assertTrue(errors[0].startswith(f"Test.swift:{4 + len(lines)}: fixed Thread.sleep; "), errors[0])

    def test_scans_past_wrapped_raw_json(self) -> None:
        fixture = ROOT / "scripts/fixtures/uitest-waits/wrapped-raw-json.swift"
        lines = fixture.read_text(encoding="utf-8").rstrip("\n").split("\n")
        lines.append("Thread.sleep(forTimeInterval: 1)")
        errors = lint.check_source("\n".join(lines), "Fixture.swift")
        self.assertEqual(errors, [f"Fixture.swift:{len(lines)}: fixed Thread.sleep; {lint.FIX}."])

    def test_accepts_a_marked_line(self) -> None:
        source = swift("Thread.sleep(forTimeInterval: 1) // uitest-wait: the water animates and nothing reports its phase")
        self.assertEqual(lint.check_source(source, "Test.swift"), [])

    def test_rejects_an_empty_marker(self) -> None:
        for comment in ("// uitest-wait:", "// uitest-wait:   "):
            with self.subTest(comment):
                errors = lint.check_source(swift(f"Thread.sleep(forTimeInterval: 1) {comment}"), "Test.swift")
                self.assertEqual(len(errors), 1, errors)
                self.assertIn("Test.swift:4: ", errors[0])
                self.assertIn("empty", errors[0])

    def test_rejects_a_stale_marker(self) -> None:
        errors = lint.check_source(swift("button.tap() // uitest-wait: used to sleep here"), "Test.swift")
        self.assertEqual(len(errors), 1, errors)
        self.assertIn("does not wait", errors[0])

    def test_flags_calls_wrapped_across_lines(self) -> None:
        wrapped = {
            "XCTAssertFalse waitForExistence": (4, "XCTAssertFalse(", "    button.waitForExistence(timeout: 1))"),
            "unfulfilled expectation": (
                4,
                "_ = XCTWaiter.wait(",
                "    for: [XCTestExpectation(description: \"idle\")],",
                "    timeout: 5)",
            ),
            "asyncAfter on a receiver above": (5, "DispatchQueue.main", "    .asyncAfter(deadline: .now() + 1) {}"),
            "deadline loop after another block": (
                5,
                "guard button.exists else { return }",
                "while !button.isHittable,",
                "      Date() < deadline {}",
            ),
            "repeat around a nested block": (6, "repeat {", "    if button.exists { button.tap() }", "} while Date() < deadline"),
        }
        for name, (line, *statement) in wrapped.items():
            with self.subTest(name):
                errors = lint.check_source(swift(*statement), "Test.swift")
                self.assertEqual(len(errors), 1, errors)
                self.assertTrue(errors[0].startswith(f"Test.swift:{line}: "), errors[0])

    def test_accepts_a_marker_on_any_line_of_a_wrapped_call(self) -> None:
        call = ["_ = XCTWaiter.wait(", "    for: [XCTestExpectation(description: \"idle window\")],", "    timeout: 5)"]
        for at in range(len(call)):
            with self.subTest(line=at):
                marked = list(call)
                marked[at] += " // uitest-wait: measures idle CPU over a fixed window"
                self.assertEqual(lint.check_source(swift(*marked), "Test.swift"), [])
        marked = [*call, "button.tap() // uitest-wait: measures idle CPU over a fixed window"]
        errors = lint.check_source(swift(*marked), "Test.swift")
        self.assertEqual(len(errors), 2, errors)
        self.assertTrue(errors[0].startswith("Test.swift:4: wait on an expectation nothing fulfils; "), errors[0])
        self.assertTrue(errors[1].startswith("Test.swift:7: ") and "does not wait" in errors[1], errors[1])

    def test_a_marker_excuses_only_its_own_invocation(self) -> None:
        reason = " // uitest-wait: measures idle CPU over a fixed window"
        wait = "XCTWaiter.wait(for: [XCTestExpectation(description: \"idle\")], timeout: 5),"
        errors = lint.check_source(swift("let results = [", f"    {wait}{reason}", f"    {wait}", "]"), "Test.swift")
        self.assertEqual(len(errors), 1, errors)
        self.assertTrue(errors[0].startswith("Test.swift:6: wait on an expectation nothing fulfils; "), errors[0])
        on_closing_lines = [
            "let results = [",
            "    XCTWaiter.wait(for: [XCTestExpectation(description: \"idle\")],",
            f"                   timeout: 5),{reason}",
            f"    {wait}{reason}",
            "]",
        ]
        self.assertEqual(lint.check_source(swift(*on_closing_lines), "Test.swift"), [])

    def test_accepts_a_marker_closing_a_trailing_closure_but_not_for_its_body(self) -> None:
        reason = " // uitest-wait: the deadline fires once the frame cadence settles"
        closure = ["DispatchQueue.main.asyncAfter(deadline: .now() + 1) {", "    expectation.fulfill()", f"}}{reason}"]
        self.assertEqual(lint.check_source(swift(*closure), "Test.swift"), [])
        closure[1] = "    Thread.sleep(forTimeInterval: 1)"
        errors = lint.check_source(swift(*closure), "Test.swift")
        self.assertEqual(len(errors), 1, errors)
        self.assertTrue(errors[0].startswith("Test.swift:5: fixed Thread.sleep; "), errors[0])

    def test_the_shared_helper_file_is_exempt(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            helper = pathlib.Path(tmp) / lint.CANONICAL
            helper.write_text(swift("XCTAssertEqual(XCTWaiter.wait(for: [broke], timeout: 1), .timedOut)"), encoding="utf-8")
            self.assertEqual(lint.check_file(helper, pathlib.Path(tmp)), [])

    def test_reports_the_flow_shots_sleep_before_the_keyboard_fix(self) -> None:
        fixture = ROOT / "scripts/fixtures/uitest-waits/openIsland-40cb71c-parent.swift"
        errors = lint.check_source(fixture.read_text(encoding="utf-8"), "FlowShotTests.swift")
        self.assertEqual(len(errors), 1, errors)
        self.assertTrue(errors[0].startswith("FlowShotTests.swift:5: fixed Thread.sleep; "), errors[0])

    def test_the_current_tree_passes(self) -> None:
        files = lint.collect_files([])
        self.assertTrue(any(path.name == "FlowShotTests.swift" for path in files))
        errors = [error for path in files for error in lint.check_file(path, ROOT)]
        self.assertEqual(errors, [])


if __name__ == "__main__":
    unittest.main()
