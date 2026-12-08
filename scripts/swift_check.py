"""Shared parts of the checks that read the app's Swift source: check-colors.py, check-controls.py, check-text.py
and check-scrolling.py. Each check names one owner file of a rule and fails on the rule's patterns anywhere else
under macos/. This module holds what they share: the files they read, a line with its strings and `//` comment
removed, the line-by-line search, and the command-line run that prints each failure.

Not a tool of its own: the checks import it from this folder.
"""
import re
import sys
from pathlib import Path

STRING = re.compile(r'"(?:[^"\\]|\\.)*"')


def swift_files(root, exempt=()):
    """Every Swift file under macos/, in a fixed order, except the `exempt` paths relative to `root`."""
    for path in sorted((root / "macos").rglob("*.swift")):
        if path.relative_to(root) not in exempt:
            yield path


def code(line):
    """The line without string literals and its `//` comment, because prose is no code. A string keeps its quotes,
    so a pattern that includes the opening quote, such as `.custom("`, still matches."""
    return STRING.sub('""', line).split("//", 1)[0]


def line_failures(root, patterns, owner, exempt):
    """One failure for each line, outside the `exempt` files, where one of `patterns` matches, named by the first
    that does. `patterns` are (compiled pattern, what it finds) pairs, and `owner` is the file the failure points to."""
    failures = []
    for path in swift_files(root, exempt):
        for number, line in enumerate(path.read_text().splitlines(), 1):
            text = code(line)
            for pattern, what in patterns:
                match = pattern.search(text)
                if match:
                    failures.append(f"{path.relative_to(root)}:{number}: {what} outside {owner}: '{match.group(0)}'")
                    break
    return failures


def run(name, check):
    """Runs `check(root)` on the repository root given as the first argument, or the one this script is in, prints
    each failure and a summary, and returns the exit status: 1 when there is a failure, else 0."""
    root = Path(sys.argv[1] if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent)
    failures = check(root)
    for failure in failures:
        print(failure)
    if failures:
        print(f"{name}: {len(failures)} failures")
        return 1
    print(f"{name}: ok")
    return 0
