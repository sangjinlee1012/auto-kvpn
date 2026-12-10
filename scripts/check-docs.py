#!/usr/bin/env python3
"""Check the documentation rules that a program can judge.

docs/developer/development.md lists these rules under "Documentation check". Each check below states its reason.
Rules that only a reader can judge, such as whether a page explains rather than restates code,
are left to review.

Usage: python3 scripts/check-docs.py [repository root]. Prints each failure and exits 1 if there
is any.
"""
import re
import subprocess
import sys
from pathlib import Path

# A signal, not a target: a page this long, about 20 minutes at 200 words a minute, usually holds more than one
# subject or more than one kind of page (how-to and reference, say), and is split by subject, not trimmed.
MAXIMUM_WORDS = 4000

LINK = re.compile(r"\[[^\]]*\]\(([^)\s]+)\)")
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


# The arc42 template's chapters, version 9.1.3-EN, with their official titles: the fixed structure is what lets a
# reader find a subject in the architecture.
ARC42_CHAPTERS = [
    ("01-introduction-and-goals.md", "1. Introduction and Goals"),
    ("02-architecture-constraints.md", "2. Architecture Constraints"),
    ("03-context-and-scope.md", "3. Context and Scope"),
    ("04-solution-strategy.md", "4. Solution Strategy"),
    ("05-building-block-view.md", "5. Building Block View"),
    ("06-runtime-view.md", "6. Runtime View"),
    ("07-deployment-view.md", "7. Deployment View"),
    ("08-cross-cutting-concepts.md", "8. Cross-cutting Concepts"),
    ("09-architecture-decisions.md", "9. Architecture Decisions"),
    ("10-quality-requirements.md", "10. Quality Requirements"),
    ("11-risks-and-technical-debts.md", "11. Risks and Technical Debts"),
    ("12-glossary.md", "12. Glossary"),
]

# The sections the template fixes by name within a chapter, in its order. Other chapters' sections are the
# project's own: runtime scenarios, concepts and the like.
ARC42_SECTIONS = {
    "01-introduction-and-goals.md": ["Requirements Overview", "Quality Goals", "Stakeholders"],
    "03-context-and-scope.md": ["Business Context", "Technical Context"],
    "05-building-block-view.md": ["Whitebox Overall System", "Level 2"],
    "07-deployment-view.md": ["Infrastructure Level 1", "Infrastructure Level 2"],
    "10-quality-requirements.md": ["Quality Requirements Overview", "Quality Scenarios"],
}

# The statuses a decision record may have, as record 0000 states them.
DECISION_STATUS = re.compile(r"^(proposed|accepted|rejected|deprecated|superseded by \[(\d{4})\]\((\d{4}-[a-z0-9-]+\.md)\))$")
# The sections every record has, in MADR's order.
DECISION_SECTIONS = ["Context and Problem Statement", "Considered Options", "Decision Outcome"]


def decision_failures(architecture):
    """What breaks the rules of record 0000 in decisions/, and chapter 9 differing from the records."""
    folder = architecture / "decisions"
    failures = []
    rows = []
    numbers = []
    for path in sorted(folder.glob("*.md")):
        if path.name == "README.md":
            continue
        name = re.fullmatch(r"(\d{4})-[a-z0-9-]+\.md", path.name)
        if not name:
            failures.append(f"{path}: a record's name is NNNN-title-with-dashes.md")
            continue
        numbers.append(int(name.group(1)))
        text = path.read_text()
        front = re.match(r"---\nstatus: (.+)\ndate: (\d{4}-\d{2}-\d{2})\n---\n", text)
        title = re.search(r"^# (.+)$", text, re.MULTILINE)
        if not front or not title:
            failures.append(f"{path}: a record starts with front matter 'status:' and 'date: YYYY-MM-DD', then '# Title'")
            continue
        status = DECISION_STATUS.match(front.group(1))
        if not status:
            failures.append(f"{path}: status '{front.group(1)}' is not one that record 0000 allows")
        elif status.group(3) and (not (folder / status.group(3)).is_file() or status.group(2) != status.group(3)[:4]):
            failures.append(f"{path}: superseded by a record that does not exist: {status.group(3)}")
        sections = [s for s in re.findall(r"^## (.+)$", text, re.MULTILINE) if s in DECISION_SECTIONS]
        if sections != DECISION_SECTIONS:
            failures.append(f"{path}: the sections are {sections}, not MADR's {DECISION_SECTIONS}")
        reconstructed = ", reconstructed" if "\nReconstructed on " in text else ""
        status_text = front.group(1)[:1].upper() + front.group(1)[1:]
        rows.append(f"| {name.group(1)} | [{title.group(1)}](decisions/{path.name}) | {status_text}{reconstructed} | {front.group(2)} |")
    if sorted(numbers) != list(range(len(numbers))):
        failures.append(f"{folder}: the numbers are {sorted(numbers)}, not 0000 onward without a gap or repeat")
    chapter = architecture / "09-architecture-decisions.md"
    listed = [line for line in chapter.read_text().splitlines() if re.match(r"\| \d{4} \|", line)]
    if listed != rows:
        expected = "\n".join(rows)
        failures.append(f"{chapter}: the table does not match the records. Its rows should be:\n{expected}")
    return failures


def reachable(start):
    """Every Markdown page that a chain of relative links reaches from `start`."""
    seen = set()
    pending = [start.resolve()]
    while pending:
        page = pending.pop()
        if page in seen or page.suffix != ".md" or not page.is_file():
            continue
        seen.add(page)
        for target in LINK.findall(page.read_text()):
            file = target.partition("#")[0]
            if file and not re.match(r"[a-z]+:", file):
                path = (page.parent / file).resolve()
                pending.append(path / "README.md" if path.is_dir() else path)
    return seen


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
    tests = root / "tests"
    folders = root_folders(root)

    # A folder's README says what it holds and where to start, so that a reader browsing the repository is led.
    for folder in folders:
        if not (folder / "README.md").is_file():
            failures.append(f"{folder}: a root folder without README.md")
    folder_readmes = [folder / "README.md" for folder in folders if (folder / "README.md").is_file()]
    pages_read = sorted(set(docs.rglob("*.md")) | set(folder_readmes)) + [root / "README.md"]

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
            failures.append(f"{page}: {words} words, more than the limit of {MAXIMUM_WORDS}. Split it by subject, "
                            "one page per purpose, rather than trimming it")

    # The architecture is the arc42 template's twelve chapters, each titled as the template names it.
    architecture = docs / "architecture"
    chapters = sorted(path.name for path in architecture.glob("[0-9][0-9]-*.md"))
    if chapters != [name for name, _ in ARC42_CHAPTERS]:
        failures.append(f"{architecture}: the chapters are {chapters}, not the twelve arc42 chapters")
    for name, title in ARC42_CHAPTERS:
        path = architecture / name
        if path.is_file() and path.read_text().splitlines()[:1] != [f"# {title}"]:
            failures.append(f"{path}: the first line must be '# {title}', the chapter's arc42 title")
        sections = ARC42_SECTIONS.get(name)
        if sections and path.is_file():
            found = re.findall(r"^## (.+)$", path.read_text(), re.MULTILINE)
            if found != sections:
                failures.append(f"{path}: the sections are {found}, not the template's {sections}")

    # Record 0000 owns how decision records are named, numbered and marked, and chapter 9 lists them.
    failures.extend(decision_failures(architecture))

    # The build owns the oldest Python it accepts, and the installation guide states it to the person who
    # installs, so the two must say the same number.
    owner = re.search(r"^minimum_python=(\S+)$", (root / "scripts/build.sh").read_text(), re.MULTILINE)
    guide = docs / "user" / "installation.md"
    if not owner:
        failures.append(f"{root / 'scripts/build.sh'}: no line minimum_python=X.Y")
    elif f"Python {owner.group(1)} or newer" not in guide.read_text():
        failures.append(f"{guide}: does not state 'Python {owner.group(1)} or newer', the minimum in scripts/build.sh")

    # The compatibility page owns which release was last tested, and the README's status line repeats it for the
    # visitor, so the two must name the same release.
    compatibility = docs / "user" / "compatibility.md"
    tested = re.search(r"^Last updated for release \*\*(\S+)\*\*\.$", compatibility.read_text(), re.MULTILINE)
    readme = root / "README.md"
    if not tested:
        failures.append(f"{compatibility}: no line 'Last updated for release **X.Y.Z**.'")
    elif f"Release {tested.group(1)} is tested" not in readme.read_text():
        failures.append(f"{readme}: the status line does not name release {tested.group(1)}, as {compatibility.name} does")

    # A page that no chain of links reaches from the README is not read. Folder READMEs are found by opening the
    # folder, so they need no link.
    found = reachable(readme)
    for page in sorted(docs.rglob("*.md")):
        if page.resolve() not in found and page.name != "README.md":
            failures.append(f"{page}: no chain of links from README.md reaches it")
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
