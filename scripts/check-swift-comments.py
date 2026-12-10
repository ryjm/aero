#!/usr/bin/env python3
"""Keep new `//` comments out of the Swift sources.

The owner does not want `//` comments in Swift: say it in a name, a type, a test, a `///` doc comment where an API needs
one, or the commit message. Commits kept adding them anyway (653 lines in 120 of the 300 commits before this lint), and
560eb88 had to drop the ones the fake Eyre tests had collected.

Doc comments (`///`) are allowed. So are the `// uitest-wait: <reason>` markers check-uitest-waits.py reads, and the
`// swift-tools-version` line SwiftPM reads from Package.swift.

The comments the tree held when this lint was adopted are listed in scripts/allowlists/swift-comments.tsv by file and
enclosing declaration (see swift_ratchet.py). A new comment fails; removing one requires lowering its entry's count.

Usage:
    python3 scripts/check-swift-comments.py [--root DIR] [paths...]

With no paths, scans every Swift file in Package.swift, Sources/, Tests/ and App/, and also fails on allowlist entries
the tree no longer needs. --root names the directory paths are keyed against, to check a file checked out from history
under its repository path.
"""
from __future__ import annotations

import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))
import swift_ratchet  # noqa: E402

SOURCES = ("Package.swift", "Sources", "Tests", "App")
ALLOWLIST = ROOT / "scripts/allowlists/swift-comments.tsv"
WHAT = "// comment"
EXEMPT = re.compile(r"^/|^\s*uitest-wait:|^\s*swift-tools-version:")
FIX = "delete it, or say it in a name, a type, a test or the commit message; use /// only to document an API"


def find(source: str, path: str) -> dict[swift_ratchet.Key, list[int]]:
    """Every line holding a `//` comment that is not exempt, by file and enclosing declaration."""
    clean, comments = swift_ratchet.strip_comments_and_strings(source)
    scope = swift_ratchet.scope_finder(clean)
    starts = [0] + [i + 1 for i, ch in enumerate(clean) if ch == "\n"]
    found: dict[swift_ratchet.Key, list[int]] = {}
    for number, texts in sorted(comments.items()):
        if all(EXEMPT.match(text) for text in texts):
            continue
        found.setdefault(swift_ratchet.Key(path, scope(starts[number - 1]), WHAT), []).append(number)
    return found


def check_source(source: str, path: str, allowed: dict[swift_ratchet.Key, tuple[int, str]]) -> list[str]:
    return swift_ratchet.compare(find(source, path), allowed, ALLOWLIST.name, FIX, full_tree=False)


if __name__ == "__main__":
    raise SystemExit(swift_ratchet.main(sys.argv, "check-swift-comments", find, SOURCES, ALLOWLIST, FIX))
