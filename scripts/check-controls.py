#!/usr/bin/env python3
"""Check that every button's size and style come from their one owner, macos/App/Controls.swift (STA-15).

A size or style chosen at a call site drifts from its neighbours: a button sized by its container's font is larger
than the same kind of button elsewhere. So outside Controls.swift this check fails on a control size set by hand
(`.controlSize(`), on a button or menu style set by hand (`.buttonStyle(`, `.menuStyle(`), because the owner's roles
(`.action()`, `.inlineAction()`, `.inlineControl()`, `.disclosureHeading()`) set them, and on a font set on a
`Button` or `Menu` itself, in the modifier chain that follows it. A font on a container is not judged here: the roles
reset the font, so it no longer reaches a button's title. Strings and comments are skipped, because prose such as
"Use .controlSize(" is no code. docs/development.md lists this check with the project's tools.

Usage: python3 scripts/check-controls.py [repository root]. Prints each failure and exits 1 if there is any.
"""
import re
import sys
from pathlib import Path

OWNER = Path("macos/App/Controls.swift")

# Each modifier with what it sets, found anywhere outside the owner.
BY_HAND = [
    (re.compile(r"\.\s*controlSize\s*\("), "a control size set by hand"),
    (re.compile(r"\.\s*buttonStyle\s*\("), "a button style set by hand"),
    (re.compile(r"\.\s*menuStyle\s*\("), "a menu style set by hand"),
]
CONTROL = re.compile(r"\b(?:Button|Menu)\b(?=\s*[({])")
IDENTIFIER = re.compile(r"[A-Za-z_]\w*")


def skip_string(text, i):
    """The index after the string literal that starts at `i`, interpolations and multi-line literals included."""
    quote = '"""' if text.startswith('"""', i) else '"'
    i += len(quote)
    while i < len(text):
        if text.startswith("\\(", i):
            i = skip_group(text, i + 1)
        elif text[i] == "\\":
            i += 2
        elif text.startswith(quote, i):
            return i + len(quote)
        else:
            i += 1
    return i


def skip_group(text, i):
    """The index after the bracketed group that opens at `i`, with strings inside it skipped."""
    close = {"(": ")", "{": "}", "[": "]"}[text[i]]
    opening = text[i]
    depth = 0
    while i < len(text):
        if text[i] == '"':
            i = skip_string(text, i)
            continue
        if text[i] == opening:
            depth += 1
        elif text[i] == close:
            depth -= 1
            if depth == 0:
                return i + 1
        i += 1
    return i


def blank(source):
    """The source with every string literal and comment replaced by spaces, newlines kept, so positions still give
    line numbers and brackets inside prose do not count."""
    out = list(source)
    i = 0
    while i < len(source):
        if source[i] == '"':
            end = skip_string(source, i)
        elif source.startswith("//", i):
            end = source.find("\n", i)
            end = len(source) if end < 0 else end
        elif source.startswith("/*", i):
            end = source.find("*/", i + 2)
            end = len(source) if end < 0 else end + 2
        else:
            i += 1
            continue
        for j in range(i, end):
            if out[j] != "\n":
                out[j] = " "
        i = end
    return "".join(out)


def skip_space(text, i):
    while i < len(text) and text[i].isspace():
        i += 1
    return i


def chain_fonts(text, start):
    """The positions of `.font(` in the modifier chain of the Button or Menu whose name ends at `start`: after its
    arguments and trailing closures (`label:` included), each `.modifier(...)` that follows, across lines."""
    fonts = []
    i = skip_space(text, start)
    if i < len(text) and text[i] == "(":
        i = skip_group(text, i)
    while True:
        # Trailing closures, the first bare and later ones labelled, such as `label: { ... }`.
        j = skip_space(text, i)
        label = IDENTIFIER.match(text, j)
        if label and text[skip_space(text, label.end())] == ":":
            after = skip_space(text, skip_space(text, label.end()) + 1)
            if after < len(text) and text[after] == "{":
                i = skip_group(text, after)
                continue
        if j < len(text) and text[j] == "{":
            i = skip_group(text, j)
            continue
        break
    while True:
        j = skip_space(text, i)
        if j >= len(text) or text[j] != ".":
            return fonts
        name = IDENTIFIER.match(text, skip_space(text, j + 1))
        if not name:
            return fonts
        if name.group(0) == "font":
            fonts.append(j)
        i = name.end()
        k = skip_space(text, i)
        if k < len(text) and text[k] == "(":
            i = skip_group(text, k)
        k = skip_space(text, i)
        if k < len(text) and text[k] == "{":
            i = skip_group(text, k)


def check(root):
    failures = []
    for path in sorted((root / "macos").rglob("*.swift")):
        relative = path.relative_to(root)
        if relative == OWNER:
            continue
        text = blank(path.read_text())
        found = []
        for pattern, what in BY_HAND:
            found += [(match.start(), what, match.group(0)) for match in pattern.finditer(text)]
        for control in CONTROL.finditer(text):
            found += [(at, f"a font set on a {control.group(0)}", ".font(") for at in chain_fonts(text, control.end())]
        for at, what, shown in sorted(set(found)):
            line = text.count("\n", 0, at) + 1
            failures.append(f"{relative}:{line}: {what} outside {OWNER}: '{shown}'")
    return failures


def main():
    root = Path(sys.argv[1] if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent)
    failures = check(root)
    for failure in failures:
        print(failure)
    if failures:
        print(f"check-controls: {len(failures)} failures")
        return 1
    print("check-controls: ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())
