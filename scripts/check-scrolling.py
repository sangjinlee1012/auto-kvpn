#!/usr/bin/env python3
"""Check that every scrolling area comes from its one owner, macos/App/Scrolling.swift (STA-17).

A scroll view set up at a call site lets its scroller cover the content's trailing edge, where a row keeps its
controls, and scrolls content that should size its window instead. So outside the owner this check fails on a
SwiftUI scroll container (`ScrollView`, `List`, `Table`), a scroll position set by hand (`ScrollViewReader`) and an
AppKit scroll view (`NSScrollView`). Views scroll through the owner's `ScrollArea`, which keeps the content clear of
the scroller. Strings and `//` comments are skipped, because prose such as "the ScrollView of Activity" is no code.
docs/development.md lists this check with the project's tools.

Usage: python3 scripts/check-scrolling.py [repository root]. Prints each failure and exits 1 if there is any.
"""
import re
import sys
from pathlib import Path

OWNER = Path("macos/App/Scrolling.swift")

# Each pattern with what it finds. `List` and `Table` count only where a view is built, so that a name such as
# `PropertyListSerialization` or a type annotation does not.
BY_HAND = [
    (re.compile(r"\bScrollView\b"), "a scroll view set up by hand"),
    (re.compile(r"\b(?:List|Table)\b(?=\s*[({<])"), "a scrolling list set up by hand"),
    (re.compile(r"\bScrollViewReader\b"), "a scroll position set by hand"),
    (re.compile(r"\bNSScrollView\b"), "an AppKit scroll view"),
]
STRING = re.compile(r'"(?:[^"\\]|\\.)*"')


def code(line):
    """The line without string literals and its `//` comment."""
    return STRING.sub('""', line).split("//", 1)[0]


def check(root):
    failures = []
    for path in sorted((root / "macos").rglob("*.swift")):
        if path.relative_to(root) == OWNER:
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
        print(f"check-scrolling: {len(failures)} failures")
        return 1
    print("check-scrolling: ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())
