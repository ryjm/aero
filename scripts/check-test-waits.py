#!/usr/bin/env python3
"""Keep the unit and live tests (Tests/ and App/AeroTests) from adding fixed sleeps and wall-clock waits.

check-uitest-waits.py holds App/AeroUITests to waits on settled state. The same mistake kept landing in the unit tests:
dc70eaa replaced their fixed waits with settled signals, and later commits slept again (c0ad3fc, 9ceb487, 8435012,
whose two 100 ms sleeps 4733f56 replaced with a wait on the store's handled-fact count). This lint applies the
UI test lint's rules (Thread.sleep, usleep, sleep, Task.sleep, run-loop spins, Timer and asyncAfter waits, expectations
nothing fulfils, loops on a wall-clock deadline, inverted expectations) to these directories.

The tree already holds waits that are deliberate or not yet replaced: polling helpers that sleep between reads of a
condition, timeouts raced against a result, and a few fixed sleeps. They are listed in scripts/allowlists/test-waits.tsv
by file, enclosing function and rule, each with a reason (see swift_ratchet.py). A new wait fails unless it waits on a
signal: call the file's existing polling helper, or expose a count or state the test can wait for.

Usage:
    python3 scripts/check-test-waits.py [--root DIR] [paths...]

With no paths, scans Tests/ and App/AeroTests and also fails on allowlist entries the tree no longer needs. --root
names the directory paths are keyed against, to check a file checked out from history under its repository path.
"""
from __future__ import annotations

import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))
import swift_ratchet  # noqa: E402

DIRECTORIES = ("Tests", "App/AeroTests")
ALLOWLIST = ROOT / "scripts/allowlists/test-waits.tsv"
FIX = (
    "wait on a signal instead: poll the state the test needs with the file's polling helper, or give the code under "
    "test a count or state to wait for, as 4733f56 waits on SeerStore.primaryFactsHandled"
)


def find(source: str, path: str) -> dict[swift_ratchet.Key, list[int]]:
    """Every fixed-time wait in `source`, by file, enclosing declaration and rule, with the lines it is on."""
    clean, _ = swift_ratchet.strip_comments_and_strings(source)
    scope = swift_ratchet.scope_finder(clean)
    line = swift_ratchet.line_finder(clean)
    found: dict[swift_ratchet.Key, list[int]] = {}
    seen: set[tuple[int, str]] = set()
    for finder, what, _ in swift_ratchet.uitest.RULES:
        for start, _ in finder(clean):
            number = line(start)
            if (number, what) in seen:
                continue
            seen.add((number, what))
            found.setdefault(swift_ratchet.Key(path, scope(start), what), []).append(number)
    return found


def check_source(source: str, path: str, allowed: dict[swift_ratchet.Key, tuple[int, str]]) -> list[str]:
    return swift_ratchet.compare(find(source, path), allowed, ALLOWLIST.name, FIX, full_tree=False)


if __name__ == "__main__":
    raise SystemExit(swift_ratchet.main(sys.argv, "check-test-waits", find, DIRECTORIES, ALLOWLIST, FIX))
