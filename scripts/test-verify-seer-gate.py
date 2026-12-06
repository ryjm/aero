#!/usr/bin/env python3
"""Unit tests for scripts/verify-seer-gate.py.

Proves the gate verification catches:
1. New live Groups tests added to GroupsLiveTests.swift (even without a `groupsLive` prefix).
2. A live Groups test being selected in tests.json (reconstructs 2d1e360^).
3. A missing Seer*UITests case in tests.json (reconstructs b3a5c98^).
4. An unexpected skipped unit test in AeroTests (which main's gate silently ignored),
   while still allowing explicitly allowlisted opt-in skips (LiveWorkbenchTests, Metal OceanTests).
"""
from __future__ import annotations

import importlib.util
import json
import pathlib
import re
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
SPEC = importlib.util.spec_from_file_location("verify_seer_gate", ROOT / "scripts/verify-seer-gate.py")
assert SPEC is not None and SPEC.loader is not None
gate = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(gate)


def build_complete_ui_cases(repo_root: pathlib.Path) -> list[dict]:
    """Build a synthetic AeroUITests tree containing every declared test method in the Seer gate."""
    ui = repo_root / "App/AeroUITests"
    files = ["AeroUITests", "SeerShotTests", "SeerAuditPixelTests"]
    files += [p.stem for p in sorted(ui.glob("Seer*UITests.swift")) if p.stem != "SeerTraversalUITests"]
    by_suite: dict[str, list[dict]] = {}
    for file in files:
        source = (ui / (file + ".swift")).read_text(encoding="utf-8")
        parts = re.split(r"^\s*(?:(?:final\s+)?class|extension)\s+(\w+Tests)\b", source, flags=re.M)
        for suite, body in zip(parts[1::2], parts[2::2]):
            for method in re.findall(r"^\s*(?:@objc\s+)?func (test\w+)\(", body, re.M):
                by_suite.setdefault(suite, []).append(
                    {
                        "nodeType": "Test Case",
                        "name": f"{method}()",
                        "nodeIdentifier": f"{suite}/{method}()",
                        "result": "Passed",
                    }
                )
    return [
        {"nodeType": "Test Suite", "name": suite, "children": cases}
        for suite, cases in sorted(by_suite.items())
    ]


def write_bundle(
    directory: pathlib.Path,
    unit_cases: list[dict],
    ui_suites: list[dict],
    result: str = "Passed",
) -> None:
    total = len(unit_cases) + sum(len(s["children"]) for s in ui_suites)
    skipped = sum(1 for c in unit_cases if c["result"] == "Skipped") + sum(
        1 for s in ui_suites for c in s["children"] if c["result"] == "Skipped"
    )
    failed = sum(1 for c in unit_cases if c["result"] == "Failed") + sum(
        1 for s in ui_suites for c in s["children"] if c["result"] == "Failed"
    )
    summary = {
        "result": result,
        "totalTestCount": total,
        "passedTests": total - skipped - failed,
        "failedTests": failed,
        "skippedTests": skipped,
        "testFailures": [],
    }
    tests = {
        "testNodes": [
            {
                "nodeType": "Unit test bundle",
                "name": "AeroTests",
                "children": unit_cases,
            },
            {
                "nodeType": "UI test bundle",
                "name": "AeroUITests",
                "children": ui_suites,
            },
        ]
    }
    (directory / "summary.json").write_text(json.dumps(summary), encoding="utf-8")
    (directory / "tests.json").write_text(json.dumps(tests), encoding="utf-8")


class VerifySeerGateTests(unittest.TestCase):
    def test_discovers_existing_live_groups_tests(self) -> None:
        source = (ROOT / "App/AeroTests/GroupsLiveTests.swift").read_text(encoding="utf-8")
        self.assertEqual(
            gate.discover_live_groups_tests(source),
            ["AeroTests/groupsLivePostReactRead()", "AeroTests/groupsLiveQuote()"],
        )

    def test_discovers_newly_added_live_groups_test_without_prefix(self) -> None:
        source = (ROOT / "App/AeroTests/GroupsLiveTests.swift").read_text(encoding="utf-8")
        augmented = (
            source
            + '\n@MainActor\n@Test(.enabled(if: GroupsLiveConfig.configured))\n'
            + 'func postReactionLive(kind: String) async throws {}\n'
        )
        self.assertIn(
            "AeroTests/postReactionLive(kind:)",
            gate.discover_live_groups_tests(augmented),
        )

    def test_passes_with_allowlisted_unit_skips(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            unit_cases = [
                {
                    "nodeType": "Test Case",
                    "name": "sampleUnitTest()",
                    "nodeIdentifier": "AeroTests/sampleUnitTest()",
                    "result": "Passed",
                },
                {
                    "nodeType": "Test Case",
                    "name": "readsLiveWorkbench(id:)",
                    "nodeIdentifier": "AeroTests/LiveWorkbenchTests/readsLiveWorkbench(id:)",
                    "result": "Skipped",
                },
                {
                    "nodeType": "Test Case",
                    "name": "oceanSceneMovesTheWaterOverTime()",
                    "nodeIdentifier": "AeroTests/oceanSceneMovesTheWaterOverTime()",
                    "result": "Skipped",
                },
            ]
            write_bundle(root, unit_cases, build_complete_ui_cases(ROOT))
            self.assertEqual(gate.verify_gate(root, ROOT), [])

    def test_catches_selected_live_groups_test(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            unit_cases = [
                {
                    "nodeType": "Test Case",
                    "name": "groupsLiveQuote()",
                    "nodeIdentifier": "AeroTests/groupsLiveQuote()",
                    "result": "Skipped",
                },
            ]
            write_bundle(root, unit_cases, build_complete_ui_cases(ROOT))
            errors = gate.verify_gate(root, ROOT)
            self.assertTrue(any("live Groups cases were selected" in e for e in errors), errors)

    def test_catches_missing_ui_test_case(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            ui_suites = build_complete_ui_cases(ROOT)
            for suite in ui_suites:
                if suite["name"] == "SeerUITests":
                    suite["children"].pop()
                    break
            unit_cases = [
                {
                    "nodeType": "Test Case",
                    "name": "sampleUnitTest()",
                    "nodeIdentifier": "AeroTests/sampleUnitTest()",
                    "result": "Passed",
                },
            ]
            write_bundle(root, unit_cases, ui_suites)
            errors = gate.verify_gate(root, ROOT)
            self.assertTrue(any("missing test cases" in e for e in errors), errors)

    def test_catches_unexpected_skipped_unit_test(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            unit_cases = [
                {
                    "nodeType": "Test Case",
                    "name": "sampleUnitTest()",
                    "nodeIdentifier": "AeroTests/sampleUnitTest()",
                    "result": "Passed",
                },
                {
                    "nodeType": "Test Case",
                    "name": "seerReceiptRule()",
                    "nodeIdentifier": "AeroTests/SeerClientTests/seerReceiptRule()",
                    "result": "Skipped",
                },
            ]
            write_bundle(root, unit_cases, build_complete_ui_cases(ROOT))
            errors = gate.verify_gate(root, ROOT)
            self.assertTrue(any("unexpected skipped AeroTests case" in e for e in errors), errors)


if __name__ == "__main__":
    unittest.main()
