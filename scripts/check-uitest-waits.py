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
- a wait on an XCTestExpectation that nothing fulfils (a sleep by another name), inline or bound to
  a local that is only ever waited on
- `while` loops whose condition reads the clock (hand-rolled polling on a deadline)
- negative proofs that burn time outside assertHolds: an assertion that a wait fails
  (XCTAssertFalse(...waitForExistence/waitForAbsence/waitForLabel/waitForValue(...)), a negated wait,
  XCTAssertNil(...settledFrame(...))), an assertion that a wait, or a local holding its result, ends in
  .timedOut or false, or not in .completed or true, and inverted expectations

A call that truly has to wait on time (a frame cadence, an idle window for a perf metric) may
carry a marker comment `// uitest-wait: <reason>` on any line of its invocation, or on the line
closing its trailing closure; the reason must not be empty, and a marker on a line that does not
wait is stale and is reported.

Every rule matches the whole call or expression, however it wraps across lines: whitespace in a
pattern may span newlines, and a match covers its own invocation, from the receiver to the bracket
closing its arguments, but not an enclosing call or collection literal.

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
# A string opens with `"`, or `"""` for a multi-line one; a raw string puts one or more `#` before either.
STRING_OPEN = re.compile(r'(#*)("""|")')
# A multi-line raw string's `"""` must end its line; otherwise `#"""` opens a one-line raw string holding `""`.
LINE_END = re.compile(r"[ \t]*\r?\n")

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


def assertion(name: str, test: Callable[[list[str], str, int], bool]) -> Finder:
    """Finds every call to the assertion `name` whose top-level arguments, however they wrap, pass `test`;
    `test` also gets the cleaned source and the call's offset, to look up the locals it compares."""
    head = re.compile(rf"\b{name}\s*\(")

    def find(clean: str) -> Iterator[tuple[int, int]]:
        for m in head.finditer(clean):
            if test(arguments(clean, m.end() - 1), clean, m.start()):
                yield m.start(), m.end()

    return find


WAIT_CALL = re.compile(r"\.\s*(?:waitFor(?:Existence|NonExistence|Absence|Label|Value)|wait)\s*\(")
NEGATED_WAIT = re.compile(rf"!(?!=)\s*(?:[\w.\s\[\]\"]|\([^()]*\))*{WAIT_CALL.pattern}")
# What a wait returns when it gives up (XCTWaiter's result, or an XCUIElement wait's Bool), and when it succeeds.
FAILED = re.compile(r"(?:XCTWaiter\s*\.\s*Result\s*)?\.\s*timedOut|false")
SUCCEEDED = re.compile(r"(?:XCTWaiter\s*\.\s*Result\s*)?\.\s*completed|true")
COMPARISON = re.compile(r"(?<![=!<>])(?:==|!=)(?!=)")
CLOCK = re.compile(
    r"\bDate\s*\(\s*\)|\bDate\s*\.\s*now\b|\.\s*systemUptime\b|\.\s*timeIntervalSinceNow\b"
    r"|\bCFAbsoluteTimeGetCurrent\s*\(|\bDispatchTime\s*\.\s*now\s*\("
)
NEW_EXPECTATION = r"(?:XCTestExpectation\s*\(|expectation\s*\(\s*description\s*:)"
WAIT_LIST = r"\b(?:wait\s*\(\s*for|fulfillment\s*\(\s*of)\s*:\s*\["
LOCAL_EXPECTATION = re.compile(rf"\b(?:let|var)\s+(\w+)\s*(?::\s*XCTestExpectation\s*)?=\s*{NEW_EXPECTATION}")


def is_value(argument: str, value: re.Pattern[str]) -> bool:
    return value.fullmatch(argument.strip()) is not None


def is_wait(operand: str, clean: str, at: int) -> bool:
    """Whether `operand` is a wait's result: it calls a wait, or names a local, in scope at `at`, that holds one."""
    if WAIT_CALL.search(operand):
        return True
    name = operand.strip()
    if not re.fullmatch(r"\w+", name):
        return False
    bindings = re.finditer(rf"\b(?:let|var)\s+{name}\s*(?::[^=\n]*)?=(?!=)", clean[:at])
    in_scope = [b for b in bindings if block_end(clean, b.end()) >= at]
    if not in_scope:
        return False
    value = in_scope[-1].end()
    # A bound value ends like a `repeat ... while` condition: at the end of its line, wrapped brackets aside.
    return WAIT_CALL.search(clean, value, condition_end(clean, value, repeat=True)) is not None


def expects_failure(left: str, operator: str, right: str, clean: str, at: int) -> bool:
    """Whether `left operator right` asserts that a wait gave up: equal to .timedOut or false, or unequal to
    .completed or true. What the other side is decides it, so `error.code == .timedOut` passes."""
    gave_up = FAILED if operator == "==" else SUCCEEDED
    return any(is_value(value, gave_up) and is_wait(other, clean, at) for value, other in ((left, right), (right, left)))


def comparisons(expression: str) -> Iterator[tuple[str, str, str]]:
    """The top-level `==` and `!=` comparisons in `expression`, one per `&&` or `||` clause, as (left, operator, right)."""
    depth = 0
    top: list[str] = []
    for ch in expression:
        if ch in ")]}":
            depth -= 1
        top.append(ch if depth == 0 else " ")
        if ch in "([{":
            depth += 1
    flat = "".join(top)
    bounds = [0, *(p for m in re.finditer(r"&&|\|\|", flat) for p in (m.start(), m.end())), len(flat)]
    for start, end in zip(bounds[::2], bounds[1::2]):
        if op := COMPARISON.search(flat, start, end):
            yield expression[start : op.start()], op.group(), expression[op.end() : end]


def clock_loops(clean: str) -> Iterator[tuple[int, int]]:
    """`while` loops, or `repeat ... while`, whose condition reads the clock."""
    for m in re.finditer(r"\bwhile\b", clean):
        end = condition_end(clean, m.end(), repeat_tail(clean, m.start()))
        if CLOCK.search(clean, m.end(), end):
            yield m.start(), end


def repeat_tail(text: str, pos: int) -> bool:
    """Whether the `while` at `pos` ends a `repeat { ... }` block, not just follows some other block's `}`."""
    before = text[:pos].rstrip()
    if not before.endswith("}"):
        return False
    depth = 0
    for i in range(len(before) - 1, -1, -1):
        if before[i] == "}":
            depth += 1
        elif before[i] == "{":
            depth -= 1
            if depth == 0:
                return re.search(r"\brepeat\s*$", before[:i]) is not None
    return False


def unfulfilled_locals(clean: str) -> Iterator[tuple[int, int]]:
    """Waits on a local expectation that its scope only ever waits on: nothing fulfils it or hands it on."""
    for decl in LOCAL_EXPECTATION.finditer(clean):
        name = decl.group(1)
        scope_end = block_end(clean, decl.end())
        waits = list(re.finditer(rf"{WAIT_LIST}[^\]]*\b{name}\b", clean[:scope_end]))
        waits = [w for w in waits if w.start() >= decl.end()]
        listed = {use for w in waits for use in range(w.start(), w.end())}
        uses = [u for u in re.finditer(rf"\b{name}\b", clean[:scope_end]) if u.start() >= decl.end() and u.start() not in listed]
        if waits and not uses:
            for w in waits:
                yield w.start(), w.end()


RULES: list[tuple[Finder, str, str]] = [
    (token(r"\bThread\s*\.\s*sleep\b"), "fixed Thread.sleep", FIX),
    (token(r"\busleep\s*\("), "fixed usleep", FIX),
    (token(r"(?<![\w.])(?<!\bfunc\s)sleep\s*\("), "fixed sleep(...)", FIX),
    (token(r"\bTask\s*\.\s*sleep\b"), "fixed Task.sleep", FIX),
    (token(r"\bRunLoop\s*\.\s*(?:current|main)\s*\.\s*run\b"), "run-loop spin", FIX),
    (token(r"\bTimer\s*(?:\.\s*(?:scheduledTimer|publish)\b|\()"), "Timer wait", FIX),
    (token(r"\.\s*asyncAfter\s*\("), "asyncAfter wait", FIX),
    (token(rf"{WAIT_LIST}\s*{NEW_EXPECTATION}"), "wait on an expectation nothing fulfils", FIX),
    (unfulfilled_locals, "wait on an expectation nothing fulfils", FIX),
    (clock_loops, "polling loop on a wall-clock deadline", FIX),
    (
        assertion("XCTAssertFalse", lambda args, clean, at: bool(args) and is_wait(args[0], clean, at)),
        "negative proof that spends its timeout",
        NEGATIVE_FIX,
    ),
    (
        assertion("XCTAssert(?:True)?", lambda args, clean, at: bool(args) and NEGATED_WAIT.search(args[0]) is not None),
        "negative proof that spends its timeout",
        NEGATIVE_FIX,
    ),
    (
        assertion(
            "XCTAssertNil",
            lambda args, clean, at: bool(args) and re.search(r"\.\s*settledFrame\s*\(", args[0]) is not None,
        ),
        "negative proof that spends its timeout",
        NEGATIVE_FIX,
    ),
    (
        assertion("XCTAssertEqual", lambda args, clean, at: len(args) >= 2 and expects_failure(args[0], "==", args[1], clean, at)),
        "wait expected to time out",
        NEGATIVE_FIX,
    ),
    (
        assertion(
            "XCTAssert(?:True)?",
            lambda args, clean, at: bool(args) and any(expects_failure(*c, clean, at) for c in comparisons(args[0])),
        ),
        "wait expected to time out",
        NEGATIVE_FIX,
    ),
    (
        assertion("XCTAssertNotEqual", lambda args, clean, at: len(args) >= 2 and expects_failure(args[0], "!=", args[1], clean, at)),
        "wait expected to time out",
        NEGATIVE_FIX,
    ),
    (token(r"\.\s*isInverted\s*=\s*true\b"), "inverted expectation that spends its timeout", NEGATIVE_FIX),
]


def arguments(text: str, opener: int) -> list[str]:
    """The top-level arguments of the call whose `(` is at `opener`."""
    found: list[str] = []
    depth = 0
    start = opener + 1
    for i in range(opener, closing(text, opener)):
        ch = text[i]
        if ch in "([{":
            depth += 1
        elif ch in ")]}":
            depth -= 1
            if depth == 0:
                found.append(text[start:i])
        elif ch == "," and depth == 1:
            found.append(text[start:i])
            start = i + 1
    return found


def condition_end(text: str, pos: int, repeat: bool) -> int:
    """Where the condition of a `while` starting at `pos` ends: at the loop body's `{`, or for `repeat ... while`
    at the end of the line; brackets may wrap it across lines."""
    depth = 0
    for i in range(pos, len(text)):
        ch = text[i]
        if ch in "([":
            depth += 1
        elif ch in ")]":
            depth -= 1
        elif depth == 0 and (ch in "{};" or (repeat and ch == "\n")):
            return i
    return len(text)


def block_end(text: str, pos: int) -> int:
    """The offset of the `}` that closes the block holding `pos`, or the end of `text`."""
    depth = 0
    for i in range(pos, len(text)):
        if text[i] == "{":
            depth += 1
        elif text[i] == "}":
            if depth == 0:
                return i
            depth -= 1
    return len(text)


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
    """The invocation the match at `start`..`end` belongs to: from its receiver to the bracket closing its arguments.
    An enclosing call or collection literal is not part of it, so one marker cannot excuse a sibling wait."""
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


def trailing_closure_end(text: str, end: int) -> int | None:
    """The offset of the `}` closing a trailing closure that follows, on the same line, the call ending at `end`."""
    if end == 0 or text[end - 1] != ")":
        return None
    after = end
    while after < len(text) and text[after] in " \t":
        after += 1
    if after < len(text) and text[after] == "{":
        return block_end(text, after + 1)
    return None


def string_open(source: str, i: int) -> tuple[str, str] | None:
    """The `#`s and quotes of a string literal opening at `i`, or None."""
    m = STRING_OPEN.match(source, i)
    if m is None:
        return None
    hashes, quotes = m.groups()
    if hashes and quotes == '"""' and not LINE_END.match(source, m.end()):
        quotes = '"'
    return hashes, quotes


def block_comment_end(source: str, i: int) -> int:
    """The offset just past the `*/` closing the `/*` at `i`, nested comments included, or the end of `source`."""
    depth = 0
    while i < len(source):
        if source.startswith("/*", i):
            depth += 1
            i += 2
        elif source.startswith("*/", i):
            depth -= 1
            i += 2
            if depth == 0:
                return i
        else:
            i += 1
    return len(source)


def string_body_end(source: str, i: int, hashes: str, quotes: str) -> int:
    """The offset of the closer of the string whose body starts at `i`, or where a one-line string meets the end
    of its line, or the end of `source`. Only `\\` followed by the string's own `#`s escapes: the escaped character
    never closes the string, and `\\(` (`\\#(`, ...) opens an interpolation, code that may hold its own strings."""
    closer = quotes + hashes
    escape = "\\" + hashes
    one_line = quotes == '"'
    n = len(source)
    while i < n and not source.startswith(closer, i) and not (one_line and source[i] == "\n"):
        if source.startswith(escape, i):
            i += len(escape)
            if source.startswith("(", i):
                i = interpolation_end(source, i + 1, one_line)
            elif i < n and source[i] != "\n":
                i += 1
        else:
            i += 1
    return i


def string_end(source: str, i: int, hashes: str, quotes: str) -> tuple[int, int]:
    """For the string whose body starts at `i`: where its body ends and where its closer, if any, ends."""
    body_end = string_body_end(source, i, hashes, quotes)
    closer = quotes + hashes
    return body_end, body_end + len(closer) if source.startswith(closer, body_end) else body_end


def interpolation_end(source: str, i: int, one_line: bool) -> int:
    """The offset just past the `)` closing an interpolation whose code starts at `i`, past nested brackets, strings
    and comments; in a one-line string, the end of the line stops it."""
    depth = 0
    n = len(source)
    while i < n:
        ch = source[i]
        if ch == "\n" and one_line:
            return i
        if source.startswith("//", i):
            line_end = source.find("\n", i)
            i = n if line_end < 0 else line_end
        elif source.startswith("/*", i):
            i = block_comment_end(source, i)
        elif opened := string_open(source, i):
            hashes, quotes = opened
            i = string_end(source, i + len(hashes) + len(quotes), hashes, quotes)[1]
        elif ch == ")" and depth == 0:
            return i + 1
        else:
            depth += {"(": 1, ")": -1}.get(ch, 0)
            i += 1
    return n


def strip_comments_and_strings(source: str) -> tuple[str, dict[int, list[str]]]:
    """Blank out comments and string contents, raw (`#"..."#`, any number of `#`, one line or many) or not,
    interpolations included, preserving line numbers.

    Returns the cleaned source and the text of every `//` comment by line number.
    """
    out: list[str] = []
    comments: dict[int, list[str]] = {}
    line = 1
    i = 0
    n = len(source)

    def blank(start: int, end: int) -> None:
        nonlocal line
        text = source[start:end]
        out.append(re.sub(r"[^\n]", " ", text))
        line += text.count("\n")

    while i < n:
        if source.startswith("//", i):
            end = source.find("\n", i)
            end = n if end < 0 else end
            comments.setdefault(line, []).append(source[i + 2 : end])
            blank(i, end)
        elif source.startswith("/*", i):
            end = block_comment_end(source, i)
            blank(i, end)
        elif opened := string_open(source, i):
            hashes, quotes = opened
            body = i + len(hashes) + len(quotes)
            body_end, end = string_end(source, body, hashes, quotes)
            out.append(source[i:body])
            blank(body, body_end)
            out.append(source[body_end:end])
        else:
            end = i + 1
            out.append(source[i])
            line += source[i] == "\n"
        i = end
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

    findings: dict[tuple[int, int], tuple[str, str, set[int]]] = {}
    for index, (find, what, fix) in enumerate(RULES):
        for start, end in find(clean):
            begin, finish = call_span(clean, start, end)
            lines = set(range(line_of(begin), line_of(finish - 1) + 1))
            if (closure := trailing_closure_end(clean, finish)) is not None:
                lines.add(line_of(closure))
            findings.setdefault((line_of(start), index), (what, fix, lines))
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
