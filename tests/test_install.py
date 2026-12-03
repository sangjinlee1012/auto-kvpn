"""Exercise the actual file replacement transaction in a temporary tree, without root or launchd."""
from pathlib import Path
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
unload_helper() { [[ $mode != unload-fails ]]; }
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

    def test_bootstrap_failure_restores_previous_installation(self):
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
