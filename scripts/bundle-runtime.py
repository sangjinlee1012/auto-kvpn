"""Copy Homebrew's OpenConnect and its whole chain of dynamic libraries into build/helper/runtime, point their load
paths at that private folder and sign the copies, so the installed root runtime is immutable.

Usage: python3 scripts/bundle-runtime.py, run by scripts/build.sh. Fails on a relative dependency or two libraries
with one name.
"""
from pathlib import Path
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
DESTINATION = ROOT / "build/helper/runtime"

# Changing a load path voids the library's signature, and signing replaces the old one. Both tools say so
# for every library. The copy is signed right after, so those notices are expected and are not shown.
EXPECTED_NOTICES = ("will invalidate the code signature", "replacing existing signature")


def quietly(command):
    """Run `command`, showing its output except the expected signature notices, and fail when it fails."""
    result = subprocess.run(command, capture_output=True, text=True)
    for line in (result.stdout + result.stderr).splitlines():
        if not any(notice in line for notice in EXPECTED_NOTICES):
            print(line, file=sys.stderr)
    result.check_returncode()


def dependencies(path):
    """The load paths of the dynamic libraries the binary at `path` names, as otool lists them."""
    output = subprocess.check_output(["/usr/bin/otool", "-L", str(path)], text=True)
    return [line.strip().split(" (", 1)[0] for line in output.splitlines()[1:]]


def main():
    """Copy the runtime, rewrite its load paths, sign it and record its version in build/runtime-version.txt."""
    binary = shutil.which("openconnect")
    if not binary:
        raise SystemExit("Install OpenConnect with Homebrew first: brew install openconnect")
    if DESTINATION.exists():
        shutil.rmtree(DESTINATION)
    DESTINATION.mkdir(parents=True)
    pending = [Path(binary).resolve()]
    copied = {}
    while pending:
        source = pending.pop()
        name = "openconnect" if source == Path(binary).resolve() else source.name
        if source in copied:
            continue
        target = DESTINATION / name
        if target.exists():
            raise SystemExit("Runtime contains conflicting library names: " + name)
        shutil.copy2(source, target)
        target.chmod(0o755)
        copied[source] = target
        for dependency in dependencies(source):
            if dependency.startswith(("/usr/lib/", "/System/Library/")):
                continue
            if not dependency.startswith("/"):
                raise SystemExit("Unsupported non-absolute runtime dependency: " + dependency)
            resolved = Path(dependency).resolve()
            if resolved != source:
                pending.append(resolved)
    for source, target in copied.items():
        for dependency in dependencies(source):
            if dependency.startswith(("/usr/lib/", "/System/Library/")):
                continue
            resolved = Path(dependency).resolve()
            if resolved == source:
                quietly(["/usr/bin/install_name_tool", "-id", "@loader_path/" + target.name, str(target)])
            else:
                quietly(["/usr/bin/install_name_tool", "-change", dependency,
                         "@loader_path/" + copied[resolved].name, str(target)])
        quietly(["/usr/bin/codesign", "--force", "--sign", "-", str(target)])
    result = subprocess.run([str(DESTINATION / "openconnect"), "--version"], capture_output=True, text=True, check=True)
    (ROOT / "build/runtime-version.txt").write_text(result.stdout + result.stderr)
    print("Bundled", len(copied), "local runtime files.")


if __name__ == "__main__":
    main()
