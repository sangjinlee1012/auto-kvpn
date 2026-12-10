#!/usr/bin/env python3
"""Check that views read the time only through their one owner, macos/App/ViewClock.swift.

A view that schedules its own redraws from the real clock, with SwiftUI's `TimelineView`, shows a different time each
time it is drawn, so the pictures of render-views.sh would change on every run, and the time the views show would
no longer be one setting. Outside the owner this check fails on `TimelineView`. Views redraw through the owner's
`ClockedView`, and read now from the environment's `viewClock`. Strings and `//` comments are skipped.
docs/developer/development.md lists this check with the project's tools.

Usage: python3 scripts/check-clock.py [repository root]. Prints each failure and exits 1 if there is any.
"""
import re
import sys
from pathlib import Path

from swift_check import line_failures, run

OWNER = Path("macos/App/ViewClock.swift")

BY_HAND = [(re.compile(r"\bTimelineView\b"), "a view redrawn from the real clock")]


def check(root):
    return line_failures(root, BY_HAND, OWNER, {OWNER})


if __name__ == "__main__":
    sys.exit(run("check-clock", check))
