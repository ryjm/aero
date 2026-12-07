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

A call that truly has to wait on time (a frame cadence, an idle window for a perf metric) may
carry a marker comment `// uitest-wait: <reason>` on any of its lines; the reason must not be empty,
and a marker on a line that does not wait is stale and is reported.

Every rule matches the whole call or expression, however it wraps across lines: whitespace in a
pattern may span newlines, and a match covers the outermost bracketed expression around it.

Usage:
    python3 scripts/check-uitest-waits.py [paths...]
"""
from __future__ import annotations

import bisect
import pathlib
import re
import sys
from collections.abc import Callable, Iterator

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

# A finder yields the (start, end) offsets of each offending construct in the cleaned source.
Finder = Callable[[str], Iterator[tuple[int, int]]]


def token(pattern: str) -> Finder:
    """Finds every match of `pattern`; its `\\s` may span lines, so wrapped calls match too."""
    compiled = re.compile(pattern)
    return lambda clean: ((m.start(), m.end()) for m in compiled.finditer(clean))


def assertion(name: str, argument: str) -> Finder:
    """Finds every call to the assertion `name` whose argument list, however it wraps, matches `argument`."""
    head = re.compile(rf"\b{name}\s*\(")
    inner = re.compile(argument)

    def find(clean: str) -> Iterator[tuple[int, int]]:
        for m in head.finditer(clean):
            if inner.search(clean, m.end(), closing(clean, m.end() - 1)):
                yield m.start(), m.end()

    return find


RULES: list[tuple[Finder, str, str]] = [
    (token(r"\bThread\s*\.\s*sleep\b"), "fixed Thread.sleep", FIX),
    (token(r"\busleep\s*\("), "fixed usleep", FIX),
    (token(r"(?<![\w.])sleep\s*\("), "fixed sleep(...)", FIX),
    (token(r"\bTask\s*\.\s*sleep\b"), "fixed Task.sleep", FIX),
    (token(r"\bRunLoop\s*\.\s*(?:current|main)\s*\.\s*run\b"), "run-loop spin", FIX),
    (token(r"\bTimer\s*(?:\.\s*(?:scheduledTimer|publish)\b|\()"), "Timer wait", FIX),
    (token(r"\.\s*asyncAfter\s*\("), "asyncAfter wait", FIX),
    (
        token(r"\bXCTWaiter\s*(?:\(\s*\))?\s*\.\s*wait\s*\(\s*for\s*:\s*\[\s*XCTestExpectation\s*\("),
        "wait on an expectation nothing fulfils",
        FIX,
    ),
    (token(r"\bDate\s*\(\s*\)\s*<"), "polling loop on a wall-clock deadline", FIX),
    (
        assertion("XCTAssertFalse", r"\.\s*waitForExistence\s*\("),
        "negative proof that spends its timeout",
        NEGATIVE_FIX,
    ),
    (token(r"\.\s*timedOut\b"), "wait expected to time out", NEGATIVE_FIX),
]


def closing(text: str, opener: int) -> int:
    """The offset just past the bracket that closes the `(` or `[` at `opener`, or the end of `text`."""
    depth = 0
    for i in range(opener, len(text)):
        if text[i] in "([":
            depth += 1
        elif text[i] in ")]":
            depth -= 1
            if depth == 0:
                return i + 1
    return len(text)


def opening(text: str, closer: int) -> int:
    """The offset of the bracket that opens the `)` or `]` at `closer`, or 0."""
    depth = 0
    for i in range(closer, -1, -1):
        if text[i] in ")]":
            depth += 1
        elif text[i] in "([":
            depth -= 1
            if depth == 0:
                return i
    return 0


def outermost_opener(text: str, pos: int) -> int | None:
    """The outermost `(` or `[` still open at `pos`, looking back no further than the enclosing brace."""
    outer = None
    depth = 0
    for i in range(pos - 1, -1, -1):
        ch = text[i]
        if ch in ")]":
            depth += 1
        elif ch in "([":
            if depth:
                depth -= 1
            else:
                outer = i
        elif ch in "{}" and depth == 0:
            break
    return outer


def expression_start(text: str, pos: int) -> int:
    """The start of the postfix chain that ends at `pos`: `XCTWaiter()` before `.wait`, or
    `DispatchQueue.main` on the line above `.asyncAfter`."""
    i = pos
    while True:
        j = i
        while j > 0 and (text[j - 1].isalnum() or text[j - 1] in "_."):
            j -= 1
        if j > 0 and text[j - 1] in ")]":
            i = opening(text, j - 1)
            continue
        k = j
        while k > 0 and text[k - 1].isspace():
            k -= 1
        if 0 < k < j and "." in (text[j], text[k - 1]) and (text[k - 1].isalnum() or text[k - 1] in "_.)]"):
            i = k
            continue
        return j


def call_span(text: str, start: int, end: int) -> tuple[int, int]:
    """The whole expression around the match at `start`..`end`: the outermost bracketed call holding it,
    else the match's own call and its arguments."""
    outer = outermost_opener(text, start)
    if outer is not None:
        return expression_start(text, outer), closing(text, outer)
    begin = expression_start(text, start)
    unclosed: list[int] = []
    for i in range(start, end):
        if text[i] in "([":
            unclosed.append(i)
        elif text[i] in ")]" and unclosed:
            unclosed.pop()
    if unclosed:
        return begin, closing(text, unclosed[0])
    after = end
    while after < len(text) and text[after] in " \t":
        after += 1
    if after < len(text) and text[after] == "(":
        return begin, closing(text, after)
    return begin, end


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
    newlines = [i for i, ch in enumerate(clean) if ch == "\n"]

    def line_of(offset: int) -> int:
        return bisect.bisect_left(newlines, offset) + 1

    findings: dict[tuple[int, int], tuple[str, str, range]] = {}
    for index, (find, what, fix) in enumerate(RULES):
        for start, end in find(clean):
            begin, finish = call_span(clean, start, end)
            findings.setdefault((line_of(start), index), (what, fix, range(line_of(begin), line_of(finish - 1) + 1)))
    errors: list[str] = []
    waits: set[int] = set()
    for (number, _), (what, fix, lines) in sorted(findings.items()):
        waits.update(lines)
        reasons = [reason for n in lines if (reason := marker(comments.get(n, []))) is not None]
        if any(reasons):
            continue
        if reasons:
            errors.append(f"{display}:{number}: {what} carries an empty '// uitest-wait:' marker; state why this call must wait on time.")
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
