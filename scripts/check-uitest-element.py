#!/usr/bin/env python3
"""Enforce a single strict-identifier UI element helper in App/AeroUITests.

Prevents two recurring UI test weeds:
1. Copy-pasting `descendants(matching: .any).matching(identifier: ...)` across test files.
2. Loose `descendants(matching: .any)[id]` subscript lookups, which in XCTest match both
   accessibility labels and identifiers instead of strictly matching `accessibilityIdentifier`.

All UI tests should use `element(_:)` / `element(_:_:)` / `element(_:in:)` from
`App/AeroUITests/UITestElement.swift`.

Usage:
    python3 scripts/check-uitest-element.py [paths...]
"""
from __future__ import annotations

import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
CANONICAL = "UITestElement.swift"

LOOSE_SUBSCRIPT_RE = re.compile(r"\bdescendants\s*\(\s*matching\s*:\s*\.any\s*\)\s*\[")
DUPLICATE_QUERY_RE = re.compile(
    r"\bdescendants\s*\(\s*matching\s*:\s*\.any\s*\)\s*\.matching\s*\(\s*identifier\s*:"
)
DUPLICATE_TWO_ARG_HELPER_RE = re.compile(
    r"\bfunc\s+element\s*\([^)]*XCUIApplication[^)]*\)\s*->\s*XCUIElement\b"
)


def strip_comments_and_strings(source: str) -> str:
    """Replace comments and string contents with spaces while preserving line numbers."""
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


def line_number(text: str, offset: int) -> int:
    return text.count("\n", 0, offset) + 1


def check_file(path: pathlib.Path, root: pathlib.Path) -> list[str]:
    if path.name == CANONICAL:
        return []
    try:
        display = str(path.relative_to(root))
    except ValueError:
        display = str(path)
    clean = strip_comments_and_strings(path.read_text(encoding="utf-8"))
    errors: list[str] = []
    for match in LOOSE_SUBSCRIPT_RE.finditer(clean):
        ln = line_number(clean, match.start())
        errors.append(
            f"{display}:{ln}: loose 'descendants(matching: .any)[...]' matches labels as well as identifiers; "
            f"use 'app.element(id)' (or 'element(id, app)' / 'element(id, in: app)') from {CANONICAL}."
        )
    for match in DUPLICATE_QUERY_RE.finditer(clean):
        ln = line_number(clean, match.start())
        errors.append(
            f"{display}:{ln}: duplicated 'descendants(matching: .any).matching(identifier: ...)' query; "
            f"use 'element(id)' from {CANONICAL}."
        )
    for match in DUPLICATE_TWO_ARG_HELPER_RE.finditer(clean):
        ln = line_number(clean, match.start())
        errors.append(
            f"{display}:{ln}: duplicated 'func element(..., XCUIApplication)' helper; "
            f"delete it and inherit the shared helper from {CANONICAL}."
        )
    return errors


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
        print(f"check-uitest-element: {len(errors)} issue(s) found.", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
