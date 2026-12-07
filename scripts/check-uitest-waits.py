#!/usr/bin/env python3
"""Keep App/AeroUITests waiting on settled state, never on fixed sleeps.

UI tests that sleep for a fixed time, spin the run loop, or poll on a wall-clock deadline pass
on a quiet host and fail on a loaded one (or the reverse: the shot or tap lands mid-animation).
The shared helpers in App/AeroUITests/UITestWait.swift wait on an observable signal instead:
`waitFor(_:_:)`, `assertSettled(_:)`, and on XCUIElement `waitForAbsence`, `waitForLabel`,
`waitForValue` and `settledFrame`. `assertHolds(_:for:_:)` is the one helper that spends a fixed
time, to prove something does not happen.

This lint rejects, outside UITestWait.swift:
- Thread.sleep, usleep, sleep(...), Task.sleep
- RunLoop.current/main.run(...)
- Timer and DispatchQueue asyncAfter waits
- XCTWaiter.wait on an XCTestExpectation that nothing fulfils (a sleep by another name)
- hand-rolled polling on `Date() < deadline`
- negative proofs that burn time outside assertHolds: XCTAssertFalse(...waitForExistence(...))
  and waits expected to end in .timedOut

A line that truly has to wait on time (a frame cadence, an idle window for a perf metric) may
carry a marker comment `// uitest-wait: <reason>`; the reason must not be empty, and a marker on
a line that does not wait is stale and is reported.

Usage:
    python3 scripts/check-uitest-waits.py [paths...]
"""
from __future__ import annotations

import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
CANONICAL = "UITestWait.swift"
MARKER_RE = re.compile(r"^uitest-wait:(.*)$")

FIX = (
    f"wait on what the app shows with waitFor, assertSettled or an XCUIElement wait in {CANONICAL}; "
    f"if nothing shows it, give the app an accessibility value to wait on"
)
NEGATIVE_FIX = (
    f"if the element should go away, wait for it with XCTAssertTrue(element.waitForAbsence(timeout:)); "
    f"only to prove nothing happens over a quiet period, use assertHolds(condition, for: seconds, claim) from {CANONICAL}"
)

RULES: list[tuple[re.Pattern[str], str, str]] = [
    (re.compile(r"\bThread\s*\.\s*sleep\b"), "fixed Thread.sleep", FIX),
    (re.compile(r"\busleep\s*\("), "fixed usleep", FIX),
    (re.compile(r"(?<![\w.])sleep\s*\("), "fixed sleep(...)", FIX),
    (re.compile(r"\bTask\s*\.\s*sleep\b"), "fixed Task.sleep", FIX),
    (re.compile(r"\bRunLoop\s*\.\s*(?:current|main)\s*\.\s*run\b"), "run-loop spin", FIX),
    (re.compile(r"\bTimer\s*(?:\.\s*(?:scheduledTimer|publish)\b|\()"), "Timer wait", FIX),
    (re.compile(r"\.\s*asyncAfter\s*\("), "asyncAfter wait", FIX),
    (
        re.compile(r"\bXCTWaiter\s*(?:\(\s*\))?\s*\.\s*wait\s*\(\s*for\s*:\s*\[\s*XCTestExpectation\s*\("),
        "wait on an expectation nothing fulfils",
        FIX,
    ),
    (re.compile(r"\bDate\s*\(\s*\)\s*<"), "polling loop on a wall-clock deadline", FIX),
    (
        re.compile(r"\bXCTAssertFalse\s*\([^\n]*\.\s*waitForExistence\s*\("),
        "negative proof that spends its timeout",
        NEGATIVE_FIX,
    ),
    (re.compile(r"\.\s*timedOut\b"), "wait expected to time out", NEGATIVE_FIX),
]


def strip_comments_and_strings(source: str) -> tuple[str, dict[int, list[str]]]:
    """Blank out comments and string contents, preserving line numbers.

    Returns the cleaned source and the text of every `//` comment by line number.
    """
    out: list[str] = []
    comments: dict[int, list[str]] = {}
    line = 1
    i = 0
    n = len(source)
    while i < n:
        ch = source[i]
        nxt = source[i + 1] if i + 1 < n else ""
        if ch == "/" and nxt == "/":
            start = i + 2
            while i < n and source[i] != "\n":
                out.append(" ")
                i += 1
            comments.setdefault(line, []).append(source[start:i])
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
                    if source[i] == "\n":
                        line += 1
                    out.append("\n" if source[i] == "\n" else " ")
                    i += 1
        elif ch == '"':
            if source[i : i + 3] == '"""':
                out.extend('"""')
                i += 3
                while i < n and source[i : i + 3] != '"""':
                    if source[i] == "\n":
                        line += 1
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
            if ch == "\n":
                line += 1
            out.append(ch)
            i += 1
    return "".join(out), comments


def marker(comments: list[str]) -> str | None:
    """The reason given by a `// uitest-wait:` comment on the line, or None if there is none."""
    for text in comments:
        found = MARKER_RE.match(text.strip())
        if found:
            return found.group(1).strip()
    return None


def check_source(source: str, display: str) -> list[str]:
    clean, comments = strip_comments_and_strings(source)
    errors: list[str] = []
    waits: set[int] = set()
    for number, text in enumerate(clean.split("\n"), start=1):
        reason = marker(comments.get(number, []))
        for pattern, what, fix in RULES:
            if not pattern.search(text):
                continue
            waits.add(number)
            if reason:
                continue
            if reason == "":
                errors.append(f"{display}:{number}: {what} carries an empty '// uitest-wait:' marker; state why this line must wait on time.")
            else:
                errors.append(f"{display}:{number}: {what}; {fix}.")
    for number, texts in sorted(comments.items()):
        reason = marker(texts)
        if reason is None or number in waits:
            continue
        if reason == "":
            errors.append(f"{display}:{number}: empty '// uitest-wait:' marker; state why this line must wait on time.")
        else:
            errors.append(f"{display}:{number}: '// uitest-wait:' marker on a line that does not wait; delete the stale marker.")
    return errors


def check_file(path: pathlib.Path, root: pathlib.Path) -> list[str]:
    if path.name == CANONICAL:
        return []
    try:
        display = str(path.relative_to(root))
    except ValueError:
        display = str(path)
    return check_source(path.read_text(encoding="utf-8"), display)


def collect_files(args: list[str]) -> list[pathlib.Path]:
    if not args:
        base = ROOT / "App/AeroUITests"
        return sorted(base.rglob("*.swift")) if base.exists() else []
    files: list[pathlib.Path] = []
    for arg in args:
        p = pathlib.Path(arg)
        if p.is_dir():
            files.extend(sorted(p.rglob("*.swift")))
        elif p.suffix == ".swift":
            files.append(p)
    return files


def main(argv: list[str]) -> int:
    errors: list[str] = []
    for path in collect_files(argv[1:]):
        errors.extend(check_file(path, ROOT))
    if errors:
        for err in errors:
            print(err, file=sys.stderr)
        print(f"check-uitest-waits: {len(errors)} issue(s) found.", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
