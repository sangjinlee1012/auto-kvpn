"""The installer and the build script: the file replacement transaction in a temporary tree without root or
launchd, the version derived from git tags, and the installer's progress and color output."""
from pathlib import Path
import os
import pty
import select
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "scripts/install-system.sh"


class InstallationTests(unittest.TestCase):
    def transaction(self, mode, existing=True):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        root = Path(folder.name)
        stage = root / "stage"
        stage.mkdir()
        for path in (stage / "helper", stage / "AutoKVPN.app"):
            path.mkdir()
            (path / "identity").write_text("new")
        (stage / "helper.plist").write_text("new")
        if existing:
            for path in (root / "helper", root / "app"):
                path.mkdir()
                (path / "identity").write_text("old")
            (root / "service.plist").write_text("old")
        # Only launchd is substituted. The production transaction moves and restores real files.
        code = r'''
source "$1"
load_helper() {
    [[ $mode != recovery-fails ]] || return 1
    [[ $mode != bootstrap-fails || $(cat "$1") == old ]]
}
check_new_helper() { [[ $mode != readiness-fails ]]; }
mode=$2
# Functions have their own positional parameters, so retain the fixture values explicitly.
existing=$4
helper_loaded() { [[ $existing == yes ]]; }
order=$3/order
hand_over_session() { echo "hand over $1" >> "$order"; [[ $mode != hand-over-fails ]]; }
unload_helper() { echo unload >> "$order"; [[ $mode != unload-fails ]]; }
replace_installation "$3/stage" "$3/helper" "$3/app" "$3/service.plist"
'''
        result = subprocess.run(["/bin/bash", "-c", code, "installation-test", str(SCRIPT), mode,
                                 str(root), "yes" if existing else "no"], capture_output=True, text=True)
        return root, result

    def test_success_replaces_all_components_and_removes_backup(self):
        root, result = self.transaction("success")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((root / "helper/identity").read_text(), "new")
        self.assertEqual((root / "app/identity").read_text(), "new")
        self.assertEqual((root / "service.plist").read_text(), "new")
        self.assertFalse((root / "stage").exists())

    def test_the_old_helper_hands_its_session_over_before_it_is_stopped(self):
        """Checks PRG-10."""
        root, result = self.transaction("success")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((root / "order").read_text().splitlines(), [f"hand over {root / 'helper'}", "unload"])

    def test_an_old_helper_without_hand_over_does_not_stop_the_upgrade(self):
        root, result = self.transaction("hand-over-fails")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((root / "helper/identity").read_text(), "new")

    def test_bootstrap_failure_restores_previous_installation(self):
        """Checks INS-2."""
        root, result = self.transaction("bootstrap-fails")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual((root / "helper/identity").read_text(), "old")
        self.assertEqual((root / "app/identity").read_text(), "old")
        self.assertEqual((root / "service.plist").read_text(), "old")
        self.assertFalse((root / "stage").exists())
        self.assertIn("Previous installation restored", result.stderr)

    def test_failed_recovery_retains_stage_and_reports_it(self):
        root, result = self.transaction("recovery-fails")
        self.assertNotEqual(result.returncode, 0)
        self.assertTrue((root / "stage").is_dir())
        self.assertIn(str(root / "stage"), result.stderr)
        self.assertEqual((root / "app/identity").read_text(), "old")

    def test_loaded_but_unhealthy_helper_rolls_back(self):
        """Checks INS-2."""
        root, result = self.transaction("readiness-fails")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual((root / "helper/identity").read_text(), "old")
        self.assertEqual((root / "app/identity").read_text(), "old")

    def test_unload_failure_leaves_original_files_untouched(self):
        root, result = self.transaction("unload-fails")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual((root / "helper/identity").read_text(), "old")
        self.assertEqual((root / "app/identity").read_text(), "old")

    def test_failed_first_install_removes_only_new_components(self):
        root, result = self.transaction("bootstrap-fails", existing=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((root / "helper").exists())
        self.assertFalse((root / "app").exists())
        self.assertFalse((root / "service.plist").exists())


class ProductVersionTests(unittest.TestCase):
    """The build's version comes from `git describe` on vX.Y.Z tags, in a real temporary repository."""
    builder = SCRIPT.with_name("build.sh")

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        # A private identity and no user configuration, so the developer's git settings cannot change the result.
        self.env = dict(os.environ, GIT_CONFIG_GLOBAL="/dev/null", GIT_CONFIG_NOSYSTEM="1",
                        GIT_AUTHOR_NAME="Test", GIT_AUTHOR_EMAIL="test@example.invalid",
                        GIT_COMMITTER_NAME="Test", GIT_COMMITTER_EMAIL="test@example.invalid")

    def git(self, *arguments):
        return subprocess.run(["git", *arguments], cwd=self.root, env=self.env, check=True,
                              capture_output=True, text=True).stdout.strip()

    def commit(self, text):
        (self.root / "file").write_text(text)
        self.git("add", "file")
        self.git("commit", "-q", "-m", text)
        return self.git("rev-parse", "--short", "HEAD")

    def version(self):
        return subprocess.run(["/bin/bash", "-c", 'source "$1"; product_version', "version-test", str(self.builder)],
                              cwd=self.root, env=self.env, capture_output=True, text=True)

    def test_a_tagged_commit_is_its_version_and_later_commits_carry_build_metadata(self):
        self.git("init", "-q")
        first = self.commit("one")
        self.git("tag", "-a", "v1.2.3", "-m", "Release 1.2.3")
        self.assertEqual(self.version().stdout, "1.2.3\n")
        (self.root / "file").write_text("changed")
        self.assertEqual(self.version().stdout, f"1.2.3+0.g{first}.dirty\n")
        second = self.commit("two")
        self.assertEqual(self.version().stdout, f"1.2.3+1.g{second}\n")
        # The build compiles whole folders, so an untracked file changes the source too. An ignored one does not.
        (self.root / ".gitignore").write_text("build/\n")
        self.git("add", ".gitignore")
        third = self.commit("three")
        (self.root / "build").mkdir()
        (self.root / "build/output").write_text("x")
        self.assertEqual(self.version().stdout, f"1.2.3+2.g{third}\n")
        (self.root / "untracked.swift").write_text("x")
        self.assertEqual(self.version().stdout, f"1.2.3+2.g{third}.dirty\n")

    def test_a_build_without_a_version_tag_fails_and_says_how_to_fix_it(self):
        result = self.version()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("build from a git clone", result.stderr)
        self.git("init", "-q")
        self.commit("one")
        result = self.version()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("git fetch --tags", result.stderr)
        self.git("tag", "v1.2")
        result = self.version()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("not of the form vX.Y.Z", result.stderr)
        self.assertEqual(result.stdout, "")


class BuildInterpreterTests(unittest.TestCase):
    """The build records only a python3 that can run the sign-in worker, checked with stand-in interpreters."""
    builder = SCRIPT.with_name("build.sh")

    def find(self, reported=None):
        """Runs find_python with a PATH holding only a stand-in python3 that reports `reported` as its version,
        or no python3 at all when `reported` is None."""
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        directory = Path(folder.name)
        if reported is not None:
            interpreter = directory / "python3"
            interpreter.write_text(f"#!/bin/sh\necho {reported}\n")
            interpreter.chmod(0o755)
        return subprocess.run(["/bin/bash", "-c", 'source "$1"; find_python && printf "%s\\n" "$python"',
                               "python-test", str(self.builder)],
                              env=dict(os.environ, PATH=str(directory)), capture_output=True, text=True)

    def test_a_new_enough_interpreter_is_recorded(self):
        for reported in ("3.10.0", "3.14.6", "4.0.0"):
            result = self.find(reported)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertTrue(result.stdout.strip().endswith("/python3"), result.stdout)

    def test_an_old_or_missing_interpreter_fails_the_build_and_names_the_fix(self):
        result = self.find("3.9.6")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, "")
        self.assertIn("python3 is Python 3.9.6", result.stderr)
        self.assertIn("needs Python 3.10 or newer", result.stderr)
        self.assertIn("brew install python", result.stderr)
        self.assertIn("Homebrew's bin before /usr/bin", result.stderr)
        result = self.find("not a version")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("did not report its version", result.stderr)
        result = self.find()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("No python3 is on PATH", result.stderr)


class UserInstallerTests(unittest.TestCase):
    """Test the user-side installer helpers without running installation or sudo."""
    installer = SCRIPT.with_name("install.sh")

    def test_installation_notice_creates_a_private_empty_directory(self):
        with tempfile.TemporaryDirectory() as folder:
            marker = Path(folder) / "Application Support" / "installation-complete"
            command = ["/bin/bash", "-c", 'source "$1"; prepare_installation_notice "$2"',
                       "notice-test", str(self.installer), str(marker)]
            for _ in range(2):
                result = subprocess.run(command, capture_output=True, text=True)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(marker.stat().st_mode & 0o777, 0o700)
                self.assertEqual(list(marker.iterdir()), [])
            marker.rmdir()
            marker.symlink_to(marker.parent, target_is_directory=True)
            result = subprocess.run(command, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)

    def output(self, *, terminal=False, no_color=False, term="xterm-256color"):
        env = dict(os.environ, TERM=term)
        env.pop("NO_COLOR", None)
        if no_color:
            env["NO_COLOR"] = "1"
        command = ["/bin/bash", "-c", 'source "$1"; terminal_line 1 32 "Done"', "output-test", str(self.installer)]
        if not terminal:
            return subprocess.check_output(command, env=env)
        reader, writer = pty.openpty()
        try:
            child = subprocess.Popen(command, stdout=writer, stderr=subprocess.PIPE, env=env)
            chunks = []
            # Keep the slave open until the line is read. macOS can discard unread PTY output on close.
            while select.select([reader], [], [], 5)[0]:
                chunks.append(os.read(reader, 4096))
                if b"\n" in chunks[-1]:
                    break
            child.wait(timeout=5)
            self.assertEqual(child.returncode, 0)
            child.stderr.close()
            return b"".join(chunks)
        finally:
            os.close(reader)
            if writer >= 0:
                os.close(writer)

    def test_color_is_optional_and_redirected_output_is_plain(self):
        self.assertIn(b"\x1b[32m", self.output(terminal=True))
        for output in (self.output(), self.output(terminal=True, no_color=True), self.output(terminal=True, term="dumb")):
            self.assertIn(b"Done", output)
            self.assertNotIn(b"\x1b", output)

    def test_failed_stage_preserves_diagnostic_and_exit_failure(self):
        """Checks INS-1."""
        with tempfile.TemporaryDirectory() as folder:
            log = Path(folder) / "install.log"
            code = """source "$1"; log=$2; progress_fd=1; start_progress 1
run_step 'Test signing' /bin/bash -c 'echo "synthetic build failure"; exit 7'
"""
            result = subprocess.run(["/bin/bash", "-c", code, "stage-test", str(self.installer), str(log)], capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("Failed: Test signing", result.stderr)
            self.assertIn("synthetic build failure", result.stderr)
            self.assertEqual(log.read_text(), "synthetic build failure\n")
            self.assertNotIn("100%", result.stdout)

    def test_build_milestones_advance_only_after_success(self):
        """Checks INS-1."""
        code = r'''
source "$1"
progress_fd=1
prepare_build() { :; }
compile_app() {
    if [[ $second_can_build == yes ]]; then return 0; fi
    echo 'synthetic compiler diagnostic' >&2
    return 7
}
compile_command() { :; }
compile_helper() { :; }
package_app() { :; }
bundle_runtime() { :; }
sign_build() { :; }
verify_build() { :; }
second_can_build=$2
build_local
'''
        command = ["/bin/bash", "-c", code, "progress-test", str(self.installer)]
        completed = subprocess.run([*command, "yes"], capture_output=True, text=True)
        failed = subprocess.run([*command, "no"], capture_output=True, text=True)

        self.assertEqual(completed.returncode, 0, completed.stderr)
        self.assertIn("12%  Compiling menu app · 1/8 operations complete", completed.stdout)
        self.assertIn("87%  Checking packaged runtime · 7/8 operations complete", completed.stdout)
        self.assertIn("100%  Complete", completed.stdout)
        self.assertEqual(failed.returncode, 7)
        self.assertIn("Failed: Compiling menu app", failed.stderr)
        self.assertIn("synthetic compiler diagnostic", failed.stderr)
        self.assertNotIn("Compiling command", failed.stdout)
        self.assertNotIn("100%", failed.stdout)
        self.assertNotIn("\x1b", completed.stdout)
