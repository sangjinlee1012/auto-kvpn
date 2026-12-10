#!/usr/bin/env python3
"""Check that every color in the app comes from its one owner, macos/App/Palette.swift.

A fixed color written in a view looks right in one appearance and may be unreadable in the other, and it escapes
the contrast test, which reads only the palette's roles. So outside Palette.swift this check fails on a named hue
(`Color.green`, `.orange`, `NSColor.black`), a color built from components (`Color(red:...)`, `NSColor(srgbRed:...)`),
any `NSColor` value or system color (`NSColor.systemGreen`, `.secondaryLabelColor`), `Color(nsColor:)`, and an opacity
set by hand on a hierarchical color (`Color.secondary.opacity(0.08)`). The hierarchical styles `.primary`,
`.secondary` and `.tertiary` themselves are allowed, because they are system roles that adapt. `Color.clear` is
allowed, because it draws nothing. docs/developer/development.md lists this check with the project's tools.

Usage: python3 scripts/check-colors.py [repository root]. Prints each failure and exits 1 if there is any.
"""
import re
import sys
from pathlib import Path

from swift_check import line_failures, run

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


def check(root):
    return line_failures(root, FIXED, OWNER, {OWNER})


if __name__ == "__main__":
    sys.exit(run("check-colors", check))
