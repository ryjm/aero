#!/usr/bin/env python3
"""Check Swift 6 main-actor presentation closures and Swift Testing #require macro usage.

Prevents two recurring Swift 6 strict-concurrency regressions seen in git history:
1. Non-@MainActor presentation closures (`() -> Bool`) in App/Aero/Seer (6b48dc5, 61c777e).
2. Swift Testing `#require(...)` wrapping a `while: { ... }` closure or another `#require(...)`
   (ecd8a5c, 423a116, 2f65990).

Usage:
    python3 scripts/check-swift6-isolation.py [paths...]
"""
from __future__ import annotations

import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent

BARE_PROP_RE = re.compile(
    r"^\s*(?:(?:private|fileprivate|internal|public)\s+)?(?:let|var)\s+"
    r"(isPresented|isCurrent|parentIsCurrent|canSubmit|current)\s*:\s*\(\s*\)\s*->\s*Bool\b",
    re.M,
)

UNTYPED_LOCAL_RE = re.compile(
    r"^\s*let\s+(isPresented|presented|current|stillShown|showsOrigin)\s*=\s*\{",
    re.M,
)


def strip_comments_and_strings(source: str) -> str:
    """Replace comments and string literal contents with spaces while preserving line numbers."""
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
                if source[i] == "/" and i + 1 < n and source[i + 1] == "*":
                    depth += 1
                    out.extend("  ")
                    i += 2
                elif source[i] == "*" and i + 1 < n and source[i + 1] == "/":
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


def line_number(text: str, offset: int) -> int:
    return text.count("\n", 0, offset) + 1


def check_seer_file(path: pathlib.Path, display: str) -> list[str]:
    clean = strip_comments_and_strings(path.read_text(encoding="utf-8"))
    errors: list[str] = []
    for match in BARE_PROP_RE.finditer(clean):
        ln = line_number(clean, match.start())
        name = match.group(1)
        errors.append(
            f"{display}:{ln}: '{name}: () -> Bool' drops @MainActor isolation; "
            f"use 'SeerPresentationCheck' (or '@MainActor () -> Bool')."
        )
    for match in UNTYPED_LOCAL_RE.finditer(clean):
        ln = line_number(clean, match.start())
        name = match.group(1)
        errors.append(
            f"{display}:{ln}: local presentation closure '{name}' lacks an explicit @MainActor type; "
            f"annotate it as 'let {name}: SeerPresentationCheck = {{ ... }}' (or '@MainActor () -> Bool')."
        )
    return errors


def check_test_file(path: pathlib.Path, display: str) -> list[str]:
    clean = strip_comments_and_strings(path.read_text(encoding="utf-8"))
    errors: list[str] = []
    for match in re.finditer(r"#require\s*\(", clean):
        open_paren = match.end() - 1
        depth = 0
        i = open_paren
        n = len(clean)
        while i < n:
            if clean[i] == "(":
                depth += 1
            elif clean[i] == ")":
                depth -= 1
                if depth == 0:
                    break
            i += 1
        if depth != 0:
            continue
        inner = clean[open_paren + 1 : i]
        ln = line_number(clean, match.start())
        if re.search(r"#require\s*\(", inner):
            errors.append(
                f"{display}:{ln}: nested '#require(...)' inside '#require(...)'; "
                f"bind the inner '#require' result to a local 'let' first."
            )
        if re.search(r"\bwhile\s*:\s*\{", inner):
            errors.append(
                f"{display}:{ln}: '#require(...)' wraps a 'while: {{ ... }}' main-actor closure; "
                f"assign the call to a local 'let' before passing it to 'try #require(...)'."
            )
    return errors


def classify_and_check(path: pathlib.Path, root: pathlib.Path) -> list[str]:
    try:
        display = str(path.relative_to(root))
    except ValueError:
        display = str(path)
    parts = path.parts
    errors: list[str] = []
    if "Seer" in parts or path.name.startswith("Seer") and not path.name.endswith("Tests.swift"):
        errors.extend(check_seer_file(path, display))
    if (
        "AeroTests" in parts
        or "Tests" in parts
        or path.name.endswith("Tests.swift")
    ):
        errors.extend(check_test_file(path, display))
    return errors


def collect_files(args: list[str]) -> list[pathlib.Path]:
    if not args:
        files: list[pathlib.Path] = []
        for rel in ("App/Aero/Seer", "App/AeroTests", "Tests"):
            base = ROOT / rel
            if base.exists():
                files.extend(sorted(base.rglob("*.swift")))
        return files
    files = []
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
        errors.extend(classify_and_check(path, ROOT))
    if errors:
        for err in errors:
            print(err, file=sys.stderr)
        print(f"check-swift6-isolation: {len(errors)} issue(s) found.", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
