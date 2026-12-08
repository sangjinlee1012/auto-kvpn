"""The packaged OpenConnect runtime under its sandbox profile: it loads, runs its network hook, and can neither read
user configuration nor start other programs. scripts/build.sh runs these after packaging, without root or VPN access."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

import support


@unittest.skipUnless(os.environ.get("AUTO_KVPN_TEST_BUILT_RUNTIME") == "1", "run by scripts/build.sh after packaging")
class RuntimeTests(unittest.TestCase):
    root = support.ROOT / "build/helper"

    def run_sandbox(self, command):
        return subprocess.run(["/usr/bin/sandbox-exec", "-D", "ROOT=" + str(self.root),
                               "-f", str(self.root / "Transport.sb"), *command],
                              capture_output=True, text=True, timeout=10)

    def test_bundled_transport_loads(self):
        result = self.run_sandbox([str(self.root / "runtime/openconnect"), "--version"])
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("OpenConnect version", result.stdout + result.stderr)

    def test_user_configuration_cannot_be_read(self):
        """Checks PRG-6."""
        with tempfile.TemporaryDirectory(dir=support.ROOT / "build") as directory:
            fixture = Path(directory) / "untrusted.conf"
            fixture.write_text("synthetic configuration\n")
            result = self.run_sandbox(["/bin/sh", "-c", 'IFS= read -r value < "$1"', "fixture", str(fixture)])
        # The shell must start and then be refused the read, not fail before reading anything.
        self.assertNotIn("as variant for /bin/sh", result.stderr)
        self.assertIn("Operation not permitted", result.stderr)
        self.assertNotIn("synthetic configuration", result.stdout + result.stderr)

    def test_network_hook_can_start(self):
        # OpenConnect runs the hook as `/bin/sh -c "<helper> --network-hook"`. Outside the installed
        # service the helper refuses to run, which proves the sandbox let the shell start it.
        hook = str(self.root / "AutoKVPNHelper") + " --network-hook"
        result = self.run_sandbox(["/bin/sh", "-c", hook])
        self.assertIn("requires its installed system service", result.stderr)

    def test_unapproved_executable_cannot_run(self):
        """Checks PRG-6."""
        result = self.run_sandbox(["/usr/bin/true"])
        self.assertNotEqual(result.returncode, 0)


if __name__ == "__main__":
    unittest.main()
