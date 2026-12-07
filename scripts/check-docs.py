#!/usr/bin/env python3
"""Check the documentation rules that a program can judge.

Enforces the rules of docs/development.md ("Documentation checks"): requirement pages keep the
format of docs/requirements/index.md, every requirement says what checks it through links that
resolve, tests own which requirement they check, requirement pages carry no history, docs name no
test functions, every page is reachable from its index, and no page grows past one reading.

Usage: scripts/check-docs.py [repository root]. Prints each failure and exits 1 if there is any.
"""
import ast
import re
import sys
from pathlib import Path

# A page longer than this is more than a reader takes in at one sitting (about 20 minutes at
# 200 words a minute), so it should be split by subject instead.
MAXIMUM_WORDS = 4000

TABLE_HEADER = "| Number | Requirement | Checked by |"
REQUIREMENT_ID = re.compile(r"[A-Z]{3}-[1-9][0-9]*")
LINK = re.compile(r"\[[^\]]*\]\(([^)\s]+)\)")
MONTH = r"(?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)[a-z]*"

# Words that record history or conversation rather than state a requirement and its reason.
HISTORY = [
    (re.compile(r"\b\d{1,2} " + MONTH + r"\b"), "a date"),
    (re.compile(r"\b" + MONTH + r" \d{1,2}\b"), "a date"),
    (re.compile(r"\b\d{4}-\d{2}-\d{2}\b"), "a date"),
    (re.compile(r"\btoday\b", re.IGNORECASE), "'today'"),
    (re.compile(r"\breplaced\b", re.IGNORECASE), "'replaced'"),
    (re.compile(r"\bearlier versions?\b", re.IGNORECASE), "'earlier version'"),
    (re.compile(r"\bthe owner said\b", re.IGNORECASE), "'the owner said'"),
    (re.compile(r"\bused to\b", re.IGNORECASE), "'used to'"),
    (re.compile(r"\bno longer\b", re.IGNORECASE), "'no longer'"),
]


def slug(heading):
    """The anchor GitHub gives a heading."""
    text = re.sub(r"[`*_]", "", heading.strip().lower())
    text = re.sub(r"[^\w\- ]", "", text)
    return text.replace(" ", "-")


def anchors(path):
    """Every anchor a link may name in a Markdown page."""
    found = set()
    seen = {}
    for line in path.read_text().splitlines():
        heading = re.match(r"#{1,6} (.+)", line)
        if heading:
            base = slug(heading.group(1))
            count = seen.get(base, 0)
            seen[base] = count + 1
            found.add(base if count == 0 else f"{base}-{count}")
        found.update(re.findall(r'<a id="([^"]+)"', line))
    return found


def swift_checks(path, failures):
    """Requirement IDs named by `/// Checks ...` lines, each directly above an @Test."""
    ids = set()
    lines = path.read_text().splitlines()
    for number, line in enumerate(lines):
        if not re.match(r"\s*/// Checks ", line):
            continue
        if number + 1 >= len(lines) or "@Test" not in lines[number + 1]:
            failures.append(f"{path}:{number + 1}: a '/// Checks' line must sit directly above its @Test")
        ids.update(REQUIREMENT_ID.findall(line))
    return ids


def python_checks(path):
    """Requirement IDs named by test docstrings that start with 'Checks'."""
    ids = set()
    for node in ast.walk(ast.parse(path.read_text())):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)) and node.name.startswith("test"):
            doc = ast.get_docstring(node) or ""
            if doc.startswith("Checks "):
                ids.update(REQUIREMENT_ID.findall(doc.splitlines()[0]))
    return ids


def test_names(tests):
    """Names of every test function, which docs must not repeat."""
    names = set()
    for path in tests.glob("*.swift"):
        pending = False
        for line in path.read_text().splitlines():
            if "@Test" in line:
                pending = True
            match = re.search(r"\bfunc (\w+)\(", line)
            if match and pending:
                names.add(match.group(1))
                pending = False
    for path in tests.glob("*.py"):
        names.update(re.findall(r"\bdef (test_\w+)\(", path.read_text()))
    return names


def requirement_rows(page, failures):
    """(line number, ID, Checked-by cell) for each row of the page's one requirement table."""
    rows = []
    lines = page.read_text().splitlines()
    if TABLE_HEADER not in lines:
        failures.append(f"{page}: the requirement table header must be '{TABLE_HEADER}'")
        return rows
    start = lines.index(TABLE_HEADER) + 2
    for number, line in enumerate(lines[start:], start + 1):
        if not line.startswith("|"):
            break
        cells = [cell.strip() for cell in line.strip().strip("|").split(" | ")]
        if len(cells) != 3:
            failures.append(f"{page}:{number}: a requirement row has three cells, found {len(cells)}")
            continue
        rows.append((number, cells[0], cells[2]))
    return rows


def check(root):
    failures = []
    docs = root / "docs"
    requirements = docs / "requirements"
    tests = root / "tests"
    index = requirements / "index.md"

    # Which test file names which requirement.
    named = {}
    for path in sorted(tests.glob("*.swift")):
        named[path.resolve()] = swift_checks(path, failures)
    for path in sorted(tests.glob("*.py")):
        named[path.resolve()] = python_checks(path)

    # The index's system table gives each page its code.
    codes = {}
    for line in index.read_text().splitlines():
        row = re.match(r"\| ([A-Z]{3}) \| \[[^\]]+\]\(([^)]+)\)", line)
        if row:
            codes[(requirements / row.group(2)).resolve()] = row.group(1)

    seen = {}
    linked_tests = {}
    pages = sorted(path for path in requirements.glob("*.md") if path != index)
    for page in pages:
        code = codes.get(page.resolve())
        if code is None:
            failures.append(f"{page}: not listed in the system table of {index}")
        for number, rid, checked in requirement_rows(page, failures):
            where = f"{page}:{number}"
            if not REQUIREMENT_ID.fullmatch(rid):
                failures.append(f"{where}: '{rid}' is not a requirement ID (three capitals, '-', a number)")
                continue
            if code and not rid.startswith(code + "-"):
                failures.append(f"{where}: {rid} does not use this page's code {code}")
            if rid in seen:
                failures.append(f"{where}: {rid} is also defined at {seen[rid]}")
            seen[rid] = where
            links = LINK.findall(checked)
            if not links and "Review:" not in checked and "Not checked yet" not in checked:
                failures.append(f"{where}: {rid} needs a Checked-by entry: a link, 'Review:' or 'Not checked yet'")
            for target in links:
                if re.match(r"[a-z]+:", target):
                    failures.append(f"{where}: {rid} links outside the repository: {target}")
                    continue
                file, _, anchor = target.partition("#")
                path = (page.parent / file).resolve()
                if not path.is_file():
                    failures.append(f"{where}: {rid} links to a missing file {file}")
                    continue
                if anchor and anchor not in anchors(path):
                    failures.append(f"{where}: {rid} links to a missing anchor {target}")
                if path in named:
                    linked_tests.setdefault(rid, set()).add(path)
                    if rid not in named[path]:
                        failures.append(f"{where}: {rid} links {file}, but no test there names {rid}")

    # Tests own which requirement they check, so every tagged ID exists and its row links the file.
    for path, ids in sorted(named.items()):
        for rid in sorted(ids):
            if rid not in seen:
                failures.append(f"{path}: names {rid}, which no requirement page defines")
            elif path not in linked_tests.get(rid, set()):
                failures.append(f"{seen[rid]}: {rid} is named by {path.name}, which its Checked by does not link")

    # Requirement pages state the current requirement, never its history.
    for page in [index] + pages:
        for number, line in enumerate(page.read_text().splitlines(), 1):
            for pattern, what in HISTORY:
                match = pattern.search(line)
                if match:
                    failures.append(f"{page}:{number}: history in a requirement page, {what}: '{match.group(0)}'")

    # Docs explain behaviour and link test files. Test function names belong to the tests.
    names = test_names(tests)
    pages_read = sorted(docs.rglob("*.md")) + [root / "README.md"]
    for page in pages_read:
        text = page.read_text()
        for name in sorted(names):
            if re.search(r"\b" + re.escape(name) + r"\b", text):
                failures.append(f"{page}: names the test function {name}")
        words = len(text.split())
        if words > MAXIMUM_WORDS:
            failures.append(f"{page}: {words} words, more than the limit of {MAXIMUM_WORDS}")

    # Every page is reachable: guides from the README's docs table, system pages from the index.
    readme = (root / "README.md").read_text()
    listed = {(root / target.partition("#")[0]).resolve() for target in LINK.findall(readme)}
    for page in sorted(docs.glob("*.md")) + [index]:
        if page.resolve() not in listed:
            failures.append(f"{page}: not listed in the docs table of README.md")
    return failures


def main():
    root = Path(sys.argv[1] if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent)
    failures = check(root)
    for failure in failures:
        print(failure)
    if failures:
        print(f"check-docs: {len(failures)} failures")
        return 1
    print("check-docs: ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())
