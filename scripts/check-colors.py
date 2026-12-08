#!/usr/bin/env python3
"""Check that every color in the app comes from its one owner, macos/App/Palette.swift (STA-14).

A fixed color written in a view looks right in one appearance and may be unreadable in the other, and it escapes
the contrast test, which reads only the palette's roles. So outside Palette.swift this check fails on a named hue
(`Color.green`, `.orange`, `NSColor.black`), a color built from components (`Color(red:...)`, `NSColor(srgbRed:...)`),
any `NSColor` value or system color (`NSColor.systemGreen`, `.secondaryLabelColor`), `Color(nsColor:)`, and an opacity
set by hand on a hierarchical color (`Color.secondary.opacity(0.08)`). The hierarchical styles `.primary`,
`.secondary` and `.tertiary` themselves are allowed, because they are system roles that adapt. `Color.clear` is
allowed, because it draws nothing. docs/development.md lists this check with the project's tools.

Usage: python3 scripts/check-colors.py [repository root]. Prints each failure and exits 1 if there is any.
"""
import re
import sys
from pathlib import Path

OWNER = Path("macos/App/Palette.swift")

HUES = r"(?:red|orange|yellow|green|mint|teal|cyan|blue|indigo|purple|pink|brown|gray|grey|black|white)"
# Each pattern with what it finds. An implicit member such as `.green` counts only where no expression precedes the
# dot, so a property such as `state.color` or `connection.statusColor` is not taken for a color.
IMPLICIT = r"(?<![\w)\]?!])\."
FIXED = [
    (re.compile(r"\b(?:Color|NSColor)\s*\.\s*" + HUES + r"\b"), "a named hue"),
    (re.compile(IMPLICIT + HUES + r"\b"), "a named hue"),
    (re.compile(r"\bColor\s*\(\s*(?:red|white|hue|nsColor|cgColor|\.sRGB|\.displayP3)\b"), "a color built by hand"),
    (re.compile(r"\bNSColor\s*\("), "a color built by hand"),
    (re.compile(r"\bNSColor\s*\.\s*\w+"), "an AppKit color"),
    # `.foregroundColor` and `.backgroundColor` are also attribute keys, which name no color.
    (re.compile(IMPLICIT + r"(?!(?:foreground|background)Color\b)(?:system[A-Z]\w*|\w+Color)\b"), "an AppKit color"),
    (re.compile(r"\b(?:primary|secondary|tertiary|quaternary)\s*\.\s*opacity\s*\("), "an opacity set by hand on a color"),
    (re.compile(r"\bColor\s*\.\s*\w+\s*\.\s*opacity\s*\("), "an opacity set by hand on a color"),
]
STRING = re.compile(r'"(?:[^"\\]|\\.)*"')


def code(line):
    """The line without string literals and its `//` comment, because prose such as "the lock stays white" is no color."""
    return STRING.sub('""', line).split("//", 1)[0]


def check(root):
    failures = []
    for path in sorted((root / "macos").rglob("*.swift")):
        if path.relative_to(root) == OWNER:
            continue
        for number, line in enumerate(path.read_text().splitlines(), 1):
            text = code(line)
            for pattern, what in FIXED:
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
        print(f"check-colors: {len(failures)} failures")
        return 1
    print("check-colors: ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())
