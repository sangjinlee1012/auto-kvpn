#!/usr/bin/env python3
"""Check that every text's font comes from its one owner, macos/App/Typography.swift (STA-16).

A size, weight or digit style chosen at a call site drifts from the places that mean the same, and a fixed point
size does not follow the system's text settings. So outside the owners this check fails on a font set by hand
(`.font(`, or `\\.font` in the environment), a weight, slant or design set by hand (`.fontWeight(`, `.bold(`, `.italic(`, `.fontDesign(`,
`.fontWidth(`), a digit or letter width set by hand (`.monospacedDigit(`, `.monospaced(`), a font built by hand
(`Font.`, `.system(size:`, `.custom(`) and any AppKit font (`NSFont`). Views use the owner's roles through
`.textRole(_:)`.

Two files are exempt. Typography.swift names every text role. Controls.swift resets a button's font to its control
size's (STA-15), because a button's title takes its size from its control, not from a text role, so that reset
belongs to the owner of button sizes. Strings and `//`
comments are skipped, because prose such as "the .font( of a label" is no code. docs/development.md lists this check
with the project's tools.

Usage: python3 scripts/check-text.py [repository root]. Prints each failure and exits 1 if there is any.
"""
import re
import sys
from pathlib import Path

OWNERS = {Path("macos/App/Typography.swift"), Path("macos/App/Controls.swift")}
OWNER = Path("macos/App/Typography.swift")

# Each pattern with what it finds.
BY_HAND = [
    (re.compile(r"\.\s*font\s*\("), "a font set by hand"),
    (re.compile(r"\\\s*\.\s*font\b"), "a font set by hand"),
    (re.compile(r"\.\s*(?:fontWeight|bold|italic|fontDesign|fontWidth)\s*\("), "a weight, slant or design set by hand"),
    (re.compile(r"\.\s*(?:monospacedDigit|monospaced)\s*\("), "a digit or letter width set by hand"),
    (re.compile(r"\bFont\s*\.\s*\w+"), "a font built by hand"),
    (re.compile(r"\.\s*system\s*\(\s*size\s*:"), "a font built by hand"),
    (re.compile(r"\.\s*custom\s*\(\s*\""), "a font built by hand"),
    (re.compile(r"\bNSFont\b"), "an AppKit font"),
]
STRING = re.compile(r'"(?:[^"\\]|\\.)*"')


def code(line):
    """The line without string literals and its `//` comment. A string keeps its quotes, so `.custom("` still shows."""
    return STRING.sub('""', line).split("//", 1)[0]


def check(root):
    failures = []
    for path in sorted((root / "macos").rglob("*.swift")):
        if path.relative_to(root) in OWNERS:
            continue
        for number, line in enumerate(path.read_text().splitlines(), 1):
            text = code(line)
            for pattern, what in BY_HAND:
                match = pattern.search(text)
                if match:
                    failures.append(f"{path.relative_to(root)}:{number}: {what} outside {OWNER}: '{match.group(0)}'")
                    break
    return failures


def main():
    root = Path(sys.argv[1] if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent)
    failures = check(root)
    for failure in failures:
        print(failure)
    if failures:
        print(f"check-text: {len(failures)} failures")
        return 1
    print("check-text: ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())
