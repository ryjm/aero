"""Count literal SwiftUI arguments in Groups, excluding named tokens and computed sizes."""

import re
from pathlib import Path


GROUPS = Path(__file__).resolve().parents[1] / "App/Aero/Groups"
NUMBER = r"-?\d+(?:\.\d+)?"


def report(label: str, values: list[str]) -> None:
    distinct = sorted(set(map(float, values)))
    numbers = ", ".join(f"{value:g}" for value in distinct)
    print(f"{label}: {len(values)} uses, {len(distinct)} distinct [{numbers}]")


def main() -> None:
    source = "\n".join(path.read_text() for path in GROUPS.rglob("*.swift"))
    literal = rf"\s*({NUMBER})(?=\s*[,)])"
    report("Padding", re.findall(r"\.padding\(\s*(?:\.\w+,)?" + literal, source))
    report("Spacing", re.findall(r"\bspacing:" + literal, source))
    report("Corner radius", re.findall(r"\bcornerRadius:" + literal, source))
    frames = re.findall(r"\.frame\([^()]*\)", source)
    report("Fixed frame dimensions", re.findall(r"\b(?:width|height):" + literal, "\n".join(frames)))
    washes = re.findall(r"Lantern\.wash\.opacity\(([^*)]+)", source)
    print(f"Lantern.wash.opacity: {len(washes)} calls")
    report("Wash coefficients", re.findall(NUMBER, "\n".join(washes)))
    feedback = re.findall(r"\.sensoryFeedback\s*\(", source)
    print(f"sensoryFeedback: {len(feedback)} calls")


if __name__ == "__main__":
    main()
