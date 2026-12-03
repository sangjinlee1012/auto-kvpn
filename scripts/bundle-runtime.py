"""Bundle local OpenConnect and its dylibs so the installed root runtime is immutable."""
from pathlib import Path
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[1]
DESTINATION = ROOT / "build/helper/runtime"


def dependencies(path):
    output = subprocess.check_output(["/usr/bin/otool", "-L", str(path)], text=True)
    return [line.strip().split(" (", 1)[0] for line in output.splitlines()[1:]]


def main():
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
                subprocess.run(["/usr/bin/install_name_tool", "-id", "@loader_path/" + target.name, str(target)], check=True)
            else:
                subprocess.run(["/usr/bin/install_name_tool", "-change", dependency,
                                "@loader_path/" + copied[resolved].name, str(target)], check=True)
        subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", str(target)], check=True)
    result = subprocess.run([str(DESTINATION / "openconnect"), "--version"], capture_output=True, text=True, check=True)
    (ROOT / "build/runtime-version.txt").write_text(result.stdout + result.stderr)
    print("Bundled", len(copied), "local runtime files.")


if __name__ == "__main__":
    main()
