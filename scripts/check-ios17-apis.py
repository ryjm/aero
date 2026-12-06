#!/usr/bin/env python3
"""Catch deprecated pre-iOS 17 SwiftUI and ObjC APIs in App/.

The app targets iOS 17+ (`IPHONEOS_DEPLOYMENT_TARGET = 17.0`). Prefer the
iOS 17+ Swift replacements so deprecation warnings and ObjC helpers do not
creep back in.

Usage:
    python3 scripts/check-ios17-apis.py [paths...]
"""
from __future__ import annotations

import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent

RULES: list[tuple[re.Pattern[str], str]] = [
    (
        re.compile(r"\.coordinateSpace\s*\(\s*name\s*:"),
        "deprecated '.coordinateSpace(name:)' — use '.coordinateSpace(.named(...))' (iOS 17+).",
    ),
    (
        re.compile(r"\bNSStringFromCG(?:Rect|Point|Size)\s*\("),
        "ObjC 'NSStringFromCG*' — use 'NSCoder.string(for:)'.",
    ),
    (
        re.compile(r"\.foregroundColor\s*\("),
        "deprecated '.foregroundColor(_:)' — use '.foregroundStyle(_:)'.",
    ),
    (
        re.compile(r"\.cornerRadius\s*\("),
        "deprecated '.cornerRadius(_:)' — use '.clipShape(RoundedRectangle(cornerRadius:style:))'.",
    ),
    (
        re.compile(r"\.edgesIgnoringSafeArea\s*\("),
        "deprecated '.edgesIgnoringSafeArea(_:)' — use '.ignoresSafeArea(_:edges:)'.",
    ),
    (
        re.compile(r"\.navigationBarTitle\s*\("),
        "deprecated '.navigationBarTitle(_:)' — use '.navigationTitle(_:)'.",
    ),
    (
        re.compile(r"\.navigationBarItems\s*\("),
        "deprecated '.navigationBarItems(...)' — use '.toolbar { ... }'.",
    ),
    (
        re.compile(r"\bUIScreen\.main\b"),
        "deprecated 'UIScreen.main' — use GeometryReader, onGeometryChange, or '@Environment(\\.displayScale)'.",
    ),
]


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
    try:
        display = str(path.relative_to(root))
    except ValueError:
        display = str(path)
    clean = strip_comments_and_strings(path.read_text(encoding="utf-8"))
    errors: list[str] = []
    for pattern, message in RULES:
        for match in pattern.finditer(clean):
            ln = line_number(clean, match.start())
            errors.append(f"{display}:{ln}: {message}")
    return errors


def collect_files(args: list[str]) -> list[pathlib.Path]:
    if not args:
        base = ROOT / "App"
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
        print(f"check-ios17-apis: {len(errors)} issue(s) found.", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
