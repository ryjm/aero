#!/usr/bin/env python3
"""Discover live Groups tests and verify `scripts/test-seer.sh` xcresult output.

Replaces the hardcoded live-test skip list and inline heredoc in
`scripts/test-seer.sh` with a testable script that:
1. Discovers every `@Test` / `@Suite` in `App/AeroTests/GroupsLiveTests.swift`
   so new live Groups checks are never accidentally selected by the gate.
2. Verifies no live Groups test was selected (skipped or not).
3. Verifies every declared Seer/shell UI test case actually ran.
4. Enforces an explicit allowlist for skipped unit tests in `AeroTests`
   instead of silently ignoring all `AeroTests` skips.

Usage:
    python3 scripts/verify-seer-gate.py --skip-live-args
    python3 scripts/verify-seer-gate.py <result-dir>
"""
from __future__ import annotations

import collections
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent

# Opt-in unit tests in AeroTests that legitimately skip in the offline Seer gate:
# - LiveWorkbenchTests: requires AERO_SHIP_URL + AERO_SHIP_CODE (explicitly unset by the gate).
# - OceanTests Metal checks: require MTLCreateSystemDefaultDevice() != nil.
ALLOWED_UNIT_SKIP_EXACT = frozenset(
    {
        "oceanSceneMovesTheWaterOverTime()",
        "stillOceanHoldsOneFrame()",
    }
)
ALLOWED_UNIT_SKIP_PREFIXES = (
    "LiveWorkbenchTests/",
)


def strip_comments_and_strings(source: str) -> str:
    """Replace Swift comments and string contents with spaces while preserving line structure."""
    out: list[str] = []
    i = 0
    n = len(source)
    while i < n:
        ch = source[i]
        nxt = source[i + 1] if i + 1 < n else ""
        if ch == "/" and nxt == "/":
            while i < n and source[i] != "\n":
                out.append(" ")
                i += 1
        elif ch == "/" and nxt == "*":
            depth = 1
            out.extend("  ")
            i += 2
            while i < n and depth > 0:
                if source[i : i + 2] == "/*":
                    depth += 1
                    out.extend("  ")
                    i += 2
                elif source[i : i + 2] == "*/":
                    depth -= 1
                    out.extend("  ")
                    i += 2
                else:
                    out.append("\n" if source[i] == "\n" else " ")
                    i += 1
        elif ch == '"':
            if source[i : i + 3] == '"""':
                out.extend('"""')
                i += 3
                while i < n and source[i : i + 3] != '"""':
                    out.append("\n" if source[i] == "\n" else " ")
                    i += 1
                if i < n:
                    out.extend('"""')
                    i += 3
            else:
                out.append('"')
                i += 1
                while i < n and source[i] != '"' and source[i] != "\n":
                    if source[i] == "\\" and i + 1 < n:
                        out.extend("  ")
                        i += 2
                    else:
                        out.append(" ")
                        i += 1
                if i < n and source[i] == '"':
                    out.append('"')
                    i += 1
        else:
            out.append(ch)
            i += 1
    return "".join(out)


def _skip_ws(text: str, pos: int) -> int:
    n = len(text)
    while pos < n and text[pos].isspace():
        pos += 1
    return pos


def _skip_parens(text: str, pos: int) -> int:
    """Advance past balanced parentheses starting at text[pos] == '('."""
    depth = 0
    n = len(text)
    while pos < n:
        if text[pos] == "(":
            depth += 1
        elif text[pos] == ")":
            depth -= 1
            if depth == 0:
                return pos + 1
        pos += 1
    return pos


def _swift_param_labels(params_text: str) -> str:
    """Convert a Swift parameter list body into its selector labels, e.g. 'id:_:'. """
    if not params_text.strip():
        return ""
    parts: list[str] = []
    depth = 0
    start = 0
    for idx, ch in enumerate(params_text):
        if ch in "([<":
            depth += 1
        elif ch in ")]>":
            depth = max(0, depth - 1)
        elif ch == "," and depth == 0:
            parts.append(params_text[start:idx])
            start = idx + 1
    parts.append(params_text[start:])
    labels: list[str] = []
    for part in parts:
        before_colon = part.split(":", 1)[0].strip()
        if not before_colon:
            continue
        tokens = before_colon.split()
        labels.append(tokens[0] + ":")
    return "".join(labels)


def discover_live_groups_tests(source: str) -> list[str]:
    """Return `AeroTests/<target>` identifiers for every @Suite or @Test in GroupsLiveTests.swift."""
    clean = strip_comments_and_strings(source)
    targets: list[str] = []

    suite_attr_re = re.compile(r"@Suite\b")
    test_attr_re = re.compile(r"@Test\b")
    ident_re = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")
    mod_re = re.compile(r"(?:private|fileprivate|internal|public|open|static|class|nonisolated|final)\b")

    def advance_attrs_and_mods(pos: int) -> int:
        n = len(clean)
        while pos < n:
            pos = _skip_ws(clean, pos)
            if pos < n and clean[pos] == "@":
                pos += 1
                m = ident_re.match(clean, pos)
                if not m:
                    break
                pos = m.end()
                pos = _skip_ws(clean, pos)
                if pos < n and clean[pos] == "(":
                    pos = _skip_parens(clean, pos)
                continue
            m = mod_re.match(clean, pos)
            if m:
                pos = m.end()
                continue
            break
        return _skip_ws(clean, pos)

    suite_names: set[str] = set()
    for match in suite_attr_re.finditer(clean):
        pos = match.end()
        pos = _skip_ws(clean, pos)
        if pos < len(clean) and clean[pos] == "(":
            pos = _skip_parens(clean, pos)
        pos = advance_attrs_and_mods(pos)
        decl = re.match(r"(?:struct|class|actor|enum)\s+([A-Za-z_][A-Za-z0-9_]*)", clean[pos:])
        if decl:
            name = decl.group(1)
            suite_names.add(name)
            targets.append(f"AeroTests/{name}")

    for match in test_attr_re.finditer(clean):
        pos = match.end()
        pos = _skip_ws(clean, pos)
        if pos < len(clean) and clean[pos] == "(":
            pos = _skip_parens(clean, pos)
        pos = advance_attrs_and_mods(pos)
        decl = re.match(r"func\s+([A-Za-z_][A-Za-z0-9_]*)\s*\(", clean[pos:])
        if not decl:
            continue
        func_name = decl.group(1)
        open_paren = pos + decl.end() - 1
        close_paren = _skip_parens(clean, open_paren)
        labels = _swift_param_labels(clean[open_paren + 1 : close_paren - 1])
        target = f"AeroTests/{func_name}({labels})"
        if target not in targets:
            targets.append(target)

    # Preserve declaration order while removing duplicates
    seen: set[str] = set()
    ordered: list[str] = []
    for t in targets:
        if t not in seen:
            seen.add(t)
            ordered.append(t)
    return ordered


def normalize_unit_test_id(identifier: str) -> str:
    """Strip an optional leading `AeroTests/` bundle prefix from a Swift Testing nodeIdentifier."""
    if identifier.startswith("AeroTests/"):
        return identifier[len("AeroTests/") :]
    return identifier


def is_allowed_unit_skip(identifier: str) -> bool:
    norm = normalize_unit_test_id(identifier)
    if norm in ALLOWED_UNIT_SKIP_EXACT:
        return True
    return any(norm.startswith(prefix) for prefix in ALLOWED_UNIT_SKIP_PREFIXES)


def verify_gate(result_dir: pathlib.Path, repo_root: pathlib.Path = ROOT) -> list[str]:
    """Verify summary.json and tests.json in result_dir. Returns a list of error strings."""
    summary = json.loads((result_dir / "summary.json").read_text(encoding="utf-8"))
    print({k: summary[k] for k in ("result", "totalTestCount", "passedTests", "failedTests", "skippedTests")})
    for failure in summary.get("testFailures", []):
        print(failure["testIdentifierString"], failure["failureText"])

    counts: dict[str, collections.Counter[str]] = collections.defaultdict(collections.Counter)
    ids: set[str] = set()
    skipped_cases: list[tuple[str, str]] = []

    def visit(node: dict, suite: str = "") -> None:
        if node["nodeType"] == "Unit test bundle" or (node["nodeType"] == "Test Suite" and suite != "AeroTests"):
            suite = node["name"]
        if node["nodeType"] == "Test Case":
            result = node["result"]
            identifier = node["nodeIdentifier"]
            counts[suite][result] += 1
            ids.add(identifier)
            if result == "Skipped":
                skipped_cases.append((suite, identifier))
        for child in node.get("children", []):
            visit(child, suite)

    for node in json.loads((result_dir / "tests.json").read_text(encoding="utf-8"))["testNodes"]:
        visit(node)

    errors: list[str] = []

    # 1. No live Groups case may even be selected, skipped or not.
    live_file = repo_root / "App/AeroTests/GroupsLiveTests.swift"
    discovered_live = discover_live_groups_tests(live_file.read_text(encoding="utf-8")) if live_file.exists() else []
    discovered_short = {normalize_unit_test_id(t) for t in discovered_live}
    selected_live = sorted(
        i
        for i in ids
        if "groupsLive" in i
        or i in discovered_live
        or normalize_unit_test_id(i) in discovered_short
        or any(normalize_unit_test_id(i).startswith(short + "/") for short in discovered_short)
    )
    if selected_live:
        errors.append(f"live Groups cases were selected: {selected_live}")

    for name, totals in sorted(counts.items()):
        print(name, dict(totals))

    # 2. Xcode can accept an unmatched test selector. Check every declared UI case.
    ui = repo_root / "App/AeroUITests"
    files = ["AeroUITests", "SeerShotTests", "SeerAuditPixelTests"]
    # Traversal has a separate run; this invocation selects the SeerUITests extensions.
    files += [p.stem for p in sorted(ui.glob("Seer*UITests.swift")) if p.stem != "SeerTraversalUITests"]
    if "SeerLibraryUITests" not in files:
        errors.append("SeerLibraryUITests.swift missing from UI inventory")
    for file in files:
        source = (ui / (file + ".swift")).read_text(encoding="utf-8")
        parts = re.split(r"^\s*(?:(?:final\s+)?class|extension)\s+(\w+Tests)\b", source, flags=re.M)
        if len(parts) == 1:
            errors.append(f"{file}: no test suite found")
            continue
        for suite, body in zip(parts[1::2], parts[2::2]):
            methods = re.findall(r"^\s*(?:@objc\s+)?func (test\w+)\(", body, re.M)
            missing = [m for m in methods if suite + "/" + m + "()" not in ids]
            if not methods or missing:
                errors.append(f"{file} ({suite}): missing test cases: {missing}")
            else:
                print(f"{file}.swift ({suite}): {len(methods)} cases found")

    # 3. Require AeroTests to have run and overall summary to pass.
    if not counts["AeroTests"]:
        errors.append("AeroTests ran 0 test cases")
    if summary.get("result") != "Passed":
        errors.append(f"test summary result is {summary.get('result')!r}, expected 'Passed'")

    # 4. Reject any unexpected skipped test (UI tests never skip; AeroTests skips must be allowlisted).
    unexpected_ui_skips = sorted(f"{s}: {i}" for s, i in skipped_cases if s != "AeroTests")
    if unexpected_ui_skips:
        errors.append(f"unexpected skipped UI test case(s): {unexpected_ui_skips}")

    unexpected_unit_skips = sorted(i for s, i in skipped_cases if s == "AeroTests" and not is_allowed_unit_skip(i))
    if unexpected_unit_skips:
        errors.append(
            f"unexpected skipped AeroTests case(s): {unexpected_unit_skips}; "
            "fix the skipped test or add it explicitly to ALLOWED_UNIT_SKIP_* in scripts/verify-seer-gate.py."
        )

    return errors


def main(argv: list[str]) -> int:
    if len(argv) == 2 and argv[1] == "--skip-live-args":
        live_file = ROOT / "App/AeroTests/GroupsLiveTests.swift"
        targets = discover_live_groups_tests(live_file.read_text(encoding="utf-8"))
        if not targets:
            print(f"verify-seer-gate: no live Groups tests found in {live_file}", file=sys.stderr)
            return 1
        for target in targets:
            print(f"-skip-testing:{target}")
        return 0

    if len(argv) != 2:
        print("usage: verify-seer-gate.py (--skip-live-args | <result-dir>)", file=sys.stderr)
        return 2

    errors = verify_gate(pathlib.Path(argv[1]), ROOT)
    if errors:
        for err in errors:
            print(err, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
