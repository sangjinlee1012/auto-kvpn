#!/usr/bin/env python3
"""Check that every scrolling area comes from its one owner, macos/App/Scrolling.swift.

A scroll view set up at a call site lets its scroller cover the content's trailing edge, where a row keeps its
controls, and scrolls content that should size its window instead. So outside the owner this check fails on a
SwiftUI scroll container (`ScrollView`, `List`, `Table`), a scroll position set by hand (`ScrollViewReader`) and an
AppKit scroll view (`NSScrollView`). Views scroll through the owner's `ScrollArea`, which keeps the content clear of
the scroller. Strings and `//` comments are skipped, because prose such as "the ScrollView of Activity" is no code.
docs/developer/development.md lists this check with the project's tools.

Usage: python3 scripts/check-scrolling.py [repository root]. Prints each failure and exits 1 if there is any.
"""
import re
import sys
from pathlib import Path

from swift_check import line_failures, run

OWNER = Path("macos/App/Scrolling.swift")

# Each pattern with what it finds. `List` and `Table` count only where a view is built, so that a name such as
# `PropertyListSerialization` or a type annotation does not.
BY_HAND = [
    (re.compile(r"\bScrollView\b"), "a scroll view set up by hand"),
    (re.compile(r"\b(?:List|Table)\b(?=\s*[({<])"), "a scrolling list set up by hand"),
    (re.compile(r"\bScrollViewReader\b"), "a scroll position set by hand"),
    (re.compile(r"\bNSScrollView\b"), "an AppKit scroll view"),
]


def check(root):
    return line_failures(root, BY_HAND, OWNER, {OWNER})


if __name__ == "__main__":
    sys.exit(run("check-scrolling", check))
