#!/usr/bin/env python3
"""Check the documentation rules that a program can judge.

docs/development.md lists these rules under "Documentation check". Each check below states its reason.
Rules that only a reader can judge, such as whether a page explains rather than restates code,
are left to review.

Usage: python3 scripts/check-docs.py [repository root]. Prints each failure and exits 1 if there
is any.
"""
import ast
import re
import subprocess
import sys
from pathlib import Path

# A page longer than this is more than a reader takes in at one sitting (about 20 minutes at
# 200 words a minute), so it should be split by subject instead.
MAXIMUM_WORDS = 4000

TABLE_HEADER = "| Number | Requirement | Checked by |"
REQUIREMENT_ID = re.compile(r"[A-Z]{3}-[1-9][0-9]*")
LINK = re.compile(r"\[[^\]]*\]\(([^)\s]+)\)")
CODE_SPAN = re.compile(r"`[^`]*`")
MONTH = (r"(?:Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|June?|July?|Aug(?:ust)?"
         r"|Sep(?:tember)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)")

# Words that record history or conversation rather than state a requirement and its reason.
# Code spans are skipped, because they quote formats and output, such as a JSON timestamp.
HISTORY = [
    (re.compile(r"\b\d{1,2} " + MONTH + r"\b"), "a date"),
    (re.compile(r"\b" + MONTH + r" \d{1,2}\b"), "a date"),
    (re.compile(r"\b\d{4}-\d{2}-\d{2}\b"), "a date"),
    (re.compile(r"\btoday\b", re.IGNORECASE), "'today'"),
    (re.compile(r"\b(?:this|which|it) replaced\b", re.IGNORECASE), "'replaced'"),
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
        # The tag must belong to one test, so that a reader of the test sees what it checks.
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
    """Names of every test function."""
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
    # One header on every page, so that a reader finds the same columns and this check can read them.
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


def link_failures(page):
    """Relative links of a page that name a missing file or anchor, because they strand the reader."""
    failures = []
    for target in LINK.findall(page.read_text()):
        if re.match(r"[a-z]+:", target):
            continue
        file, _, anchor = target.partition("#")
        path = (page.parent / file).resolve() if file else page.resolve()
        if not path.exists():
            failures.append(f"{page}: links to a missing file {file}")
        elif anchor and path.suffix == ".md" and anchor not in anchors(path):
            failures.append(f"{page}: links to a missing anchor {target}")
    return failures


def tracked_files(root):
    """The repository's tracked files, relative to its root, so ignored output such as build/ is never read."""
    listed = subprocess.run(["git", "-C", str(root), "ls-files"], capture_output=True, text=True, check=True).stdout
    return listed.splitlines()


def root_folders(root):
    """The repository's top-level folders that hold tracked files. Hidden folders hold tool configuration, and
    GitHub would show .github/README.md instead of the root README."""
    return sorted({root / line.split("/", 1)[0] for line in tracked_files(root) if "/" in line and not line.startswith(".")})


# The tracked files a repository root may hold: what tools and readers look for there by convention.
ROOT_FILES = {".gitignore", "AGENTS.md", "CHANGELOG.md", "LICENSE", "Package.swift", "README.md"}


def root_files(root):
    """The tracked files directly at the repository's root."""
    return sorted(line for line in tracked_files(root) if "/" not in line)


def check(root):
    failures = []

    # The root is the project's front page: source and scripts live in a folder named for what they are.
    for name in root_files(root):
        if name not in ROOT_FILES:
            failures.append(f"{root / name}: a file at the repository root that is not one of {', '.join(sorted(ROOT_FILES))}")
    docs = root / "docs"
    requirements = docs / "requirements"
    tests = root / "tests"
    index = requirements / "index.md"
    folders = root_folders(root)

    # A folder's README says what it holds and where to start, so that a reader browsing the repository is led.
    for folder in folders:
        if not (folder / "README.md").is_file():
            failures.append(f"{folder}: a root folder without README.md")
    folder_readmes = [folder / "README.md" for folder in folders if (folder / "README.md").is_file()]
    pages_read = sorted(set(docs.rglob("*.md")) | set(folder_readmes)) + [root / "README.md"]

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
        # A page missing from the system table cannot be found from the index.
        if code is None:
            failures.append(f"{page}: not listed in the system table of {index}")
        for number, rid, checked in requirement_rows(page, failures):
            where = f"{page}:{number}"
            # A number names one requirement forever, so it is well formed, uses its page's code and is unique.
            if not REQUIREMENT_ID.fullmatch(rid):
                failures.append(f"{where}: '{rid}' is not a requirement ID (three capitals, '-', a number)")
                continue
            if code and not rid.startswith(code + "-"):
                failures.append(f"{where}: {rid} does not use this page's code {code}")
            if rid in seen:
                failures.append(f"{where}: {rid} is also defined at {seen[rid]}")
            seen[rid] = where
            # Every requirement says what shows that it holds, or that nothing does yet.
            links = LINK.findall(checked)
            if not links and "Review:" not in checked and "Not checked yet" not in checked:
                failures.append(f"{where}: {rid} needs a Checked-by entry: a link, 'Review:' or 'Not checked yet'")
            # A linked test file must hold a test that checks this requirement.
            for target in links:
                path = (page.parent / target.partition("#")[0]).resolve()
                if path in named:
                    linked_tests.setdefault(rid, set()).add(path)
                    if rid not in named[path]:
                        failures.append(f"{where}: {rid} links {path.name}, but no test there names {rid}")

    # Tests own which requirement they check, so every tagged ID exists and its row links the file.
    for path, ids in sorted(named.items()):
        for rid in sorted(ids):
            if rid not in seen:
                failures.append(f"{path}: names {rid}, which no requirement page defines")
            elif path not in linked_tests.get(rid, set()):
                failures.append(f"{seen[rid]}: {rid} is named by {path.name}, which its Checked by does not link")

    # Requirement pages state the current requirement and its reason, never its history.
    for page in [index] + pages:
        for number, line in enumerate(page.read_text().splitlines(), 1):
            prose = CODE_SPAN.sub("", line)
            for pattern, what in HISTORY:
                match = pattern.search(prose)
                if match:
                    failures.append(f"{page}:{number}: history in a requirement page, {what}: '{match.group(0)}'")

    names = test_names(tests)
    for page in pages_read:
        failures.extend(link_failures(page))
        text = page.read_text()
        # A test function's name changes with the test and leaves the page stale, so pages link test files.
        for name in sorted(names):
            if re.search(r"\b" + re.escape(name) + r"\b", text):
                failures.append(f"{page}: names the test function {name}")
        # Table rules and pipes are not read, so only tokens with a letter or digit count as words.
        words = len(re.findall(r"\S*\w\S*", text))
        if words > MAXIMUM_WORDS:
            failures.append(f"{page}: {words} words, more than the limit of {MAXIMUM_WORDS}")

    # The build owns the oldest Python it accepts, and the installation guide states it to the person who
    # installs, so the two must say the same number.
    owner = re.search(r"^minimum_python=(\S+)$", (root / "scripts/build.sh").read_text(), re.MULTILINE)
    guide = docs / "installation.md"
    if not owner:
        failures.append(f"{root / 'scripts/build.sh'}: no line minimum_python=X.Y")
    elif f"Python {owner.group(1)} or newer" not in guide.read_text():
        failures.append(f"{guide}: does not state 'Python {owner.group(1)} or newer', the minimum in scripts/build.sh")

    # A page that nothing links is not read: guides are listed in the README, system pages in the index.
    # docs/README.md is the folder's own guide, found by opening the folder, so the README need not list it.
    readme = (root / "README.md").read_text()
    listed = {(root / target.partition("#")[0]).resolve() for target in LINK.findall(readme)}
    for page in sorted(path for path in docs.glob("*.md") if path.name != "README.md") + [index]:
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
