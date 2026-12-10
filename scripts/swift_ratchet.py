"""Shared by the lints that ratchet a pattern already common in the tree: new occurrences fail, old ones are listed.

An allowlist entry names a file, the Swift declaration enclosing the occurrence (`Type.function`, or `(top level)`),
what was found and how many times. Line numbers stay out of the key, so an edit above an allowed occurrence does not
break the lint, and a new occurrence in an allowed function still fails once it exceeds the count. Every entry gives a
reason. A full-tree run also fails on an entry that allows more than the tree holds, so the list only shrinks.

Allowlist format, one entry per line, fields separated by tabs; `#` starts a comment line:
    path<TAB>scope<TAB>what<TAB>count<TAB>reason
"""
from __future__ import annotations

import bisect
import importlib.util
import pathlib
import re
import sys
from collections import Counter
from collections.abc import Callable
from dataclasses import dataclass

ROOT = pathlib.Path(__file__).resolve().parent.parent
_SPEC = importlib.util.spec_from_file_location("check_uitest_waits", ROOT / "scripts/check-uitest-waits.py")
assert _SPEC is not None and _SPEC.loader is not None
uitest = importlib.util.module_from_spec(_SPEC)
_SPEC.loader.exec_module(uitest)
strip_comments_and_strings = uitest.strip_comments_and_strings

TOP_LEVEL = "(top level)"
NOT_A_NAME = r"(?!(?:func|var|let|subscript|init|deinit)\b)"
DECLARATION = re.compile(
    r"\bfunc\s+(?P<func>[^\s(<]+)"
    r"|\b(?P<special>init|deinit|subscript)\b"
    rf"|\b(?:struct|class|enum|actor|extension|protocol)\s+{NOT_A_NAME}(?P<type>[\w.]+)"
    r"|\bvar\s+(?P<property>\w+)\s*:[^=\n{}]*(?=\{)"
)


@dataclass(frozen=True, order=True)
class Key:
    path: str
    scope: str
    what: str


def scope_finder(clean: str) -> Callable[[int], str]:
    """Returns a function giving the declaration that encloses an offset in `clean`, Swift source with comments and
    string contents blanked: the names of the enclosing types, functions, initializers and computed properties, outermost
    first, joined by `.`. Closures and control-flow blocks take their enclosing declaration's name."""
    events: list[tuple[int, str, str | None]] = [(m.start(), "name", next(v for v in m.groupdict().values() if v)) for m in DECLARATION.finditer(clean)]
    events += [(i, ch, None) for i, ch in enumerate(clean) if ch in "{}"]
    events.sort(key=lambda e: e[0])
    stack: list[str | None] = []
    pending: str | None = None
    offsets: list[int] = [0]
    scopes: list[str] = [TOP_LEVEL]
    for offset, kind, name in events:
        if kind == "name":
            pending = name
            continue
        if kind == "{":
            stack.append(pending)
        elif stack:
            stack.pop()
        pending = None
        offsets.append(offset + 1)
        scopes.append(".".join(n for n in stack if n) or TOP_LEVEL)
    return lambda at: scopes[bisect.bisect_right(offsets, at) - 1]


def line_finder(clean: str) -> Callable[[int], int]:
    newlines = [i for i, ch in enumerate(clean) if ch == "\n"]
    return lambda offset: bisect.bisect_left(newlines, offset) + 1


def load(path: pathlib.Path) -> tuple[dict[Key, tuple[int, str]], list[str]]:
    """The allowlist's entries, and an error for each malformed or reasonless line."""
    entries: dict[Key, tuple[int, str]] = {}
    errors: list[str] = []
    if not path.exists():
        return entries, errors
    for number, raw in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        if not raw.strip() or raw.lstrip().startswith("#"):
            continue
        fields = raw.split("\t")
        if len(fields) != 5 or not fields[3].isdigit():
            errors.append(f"{path.name}:{number}: expected path, scope, what, count and reason separated by tabs.")
            continue
        file, scope, what, count, reason = fields
        if not reason.strip():
            errors.append(f"{path.name}:{number}: entry for {file} {scope} gives no reason.")
            continue
        key = Key(file, scope, what)
        if key in entries:
            errors.append(f"{path.name}:{number}: duplicate entry for {file} {scope} {what}.")
        entries[key] = (int(count), reason.strip())
    return entries, errors


def compare(
    found: dict[Key, list[int]],
    allowed: dict[Key, tuple[int, str]],
    allowlist: str,
    fix: str,
    full_tree: bool,
) -> list[str]:
    """Errors for every key found more often than its entry allows, and, on a full-tree run, for every entry that
    allows more than the tree holds. `found` maps each key to the lines it occurs on."""
    errors: list[str] = []
    for key in sorted(found, key=lambda k: (k.path, found[k][0])):
        lines = found[key]
        permitted = allowed.get(key, (0, ""))[0]
        if len(lines) > permitted:
            held = f"{len(lines)} in {key.scope}, {allowlist} allows {permitted}" if permitted else f"{key.scope} is not in {allowlist}"
            also = f", also lines {', '.join(str(n) for n in lines[1:])}" if len(lines) > 1 else ""
            errors.append(f"{key.path}:{lines[0]}: {key.what} ({held}{also}); {fix}.")
    if full_tree:
        counts = Counter({key: len(lines) for key, lines in found.items()})
        for key in sorted(allowed):
            permitted = allowed[key][0]
            if permitted > counts[key]:
                errors.append(
                    f"{allowlist}: {key.path} {key.scope} allows {permitted} {key.what} but the tree holds {counts[key]}; "
                    f"lower the count, or delete the entry at 0."
                )
    return errors


Finder = Callable[[str, str], dict[Key, list[int]]]


def collect_files(args: list[str], defaults: tuple[str, ...]) -> list[pathlib.Path]:
    """The Swift files under `args`, or under the repository's `defaults` when there are none."""
    files: list[pathlib.Path] = []
    for arg in args or [str(ROOT / d) for d in defaults if (ROOT / d).exists()]:
        p = pathlib.Path(arg)
        files.extend(sorted(p.rglob("*.swift")) if p.is_dir() else [p] if p.suffix == ".swift" else [])
    return files


def check_tree(paths: list[str], root: pathlib.Path, find: Finder, defaults: tuple[str, ...], allowlist: pathlib.Path, fix: str) -> list[str]:
    allowed, errors = load(allowlist)
    found: dict[Key, list[int]] = {}
    for path in collect_files(paths, defaults):
        try:
            display = path.resolve().relative_to(root.resolve()).as_posix()
        except ValueError:
            display = str(path)
        found.update(find(path.read_text(encoding="utf-8"), display))
    return errors + compare(found, allowed, allowlist.name, fix, full_tree=not paths)


def main(argv: list[str], name: str, find: Finder, defaults: tuple[str, ...], allowlist: pathlib.Path, fix: str) -> int:
    """Runs a ratchet lint: `[--root DIR] [paths...]`; DIR, the repository by default, is what paths are keyed against."""
    args = argv[1:]
    root = ROOT
    if args[:1] == ["--root"] and len(args) >= 2:
        root, args = pathlib.Path(args[1]), args[2:]
    errors = check_tree(args, root, find, defaults, allowlist, fix)
    if errors:
        for err in errors:
            print(err, file=sys.stderr)
        print(f"{name}: {len(errors)} issue(s) found.", file=sys.stderr)
        return 1
    return 0
