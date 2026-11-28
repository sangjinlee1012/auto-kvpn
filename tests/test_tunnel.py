"""Tunnel process ownership, private files, log scrubbing and a full fake start/stop."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

import support  # noqa: F401
import kvpn_gateway
import kvpn_tunnel as tunnel_module
from kvpn_tunnel import Tunnel, TunnelError


class TunnelTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.base = Path(temporary.name)
        self.tunnel = Tunnel(self.base / "runtime")
        self.state = {"pid": 98765, "process_started": "Mon Oct  5 11:00:00 2026",
                      "binary": "/opt/homebrew/bin/openconnect",
                      "expected_command": "/opt/homebrew/bin/openconnect --protocol=nc kvpn.kaist.ac.kr",
                      "authenticated_at": time.time() - 60, "max_session_seconds": None}
        self.process = {"pid": 98765, "started": self.state["process_started"], "uid": 0,
                        "command": self.state["expected_command"]}

    def test_files_are_private_and_symlinks_refused(self):
        self.tunnel.save(self.state)
        self.assertEqual(self.tunnel.state_path.stat().st_mode & 0o777, 0o600)
        self.assertEqual(self.tunnel.directory.stat().st_mode & 0o777, 0o700)
        self.tunnel.state_path.unlink()
        victim = self.base / "victim"
        victim.write_text("unchanged")
        self.tunnel.state_path.symlink_to(victim)
        with self.assertRaises(OSError):
            self.tunnel.load()
        self.assertEqual(victim.read_text(), "unchanged")

    def test_invalid_state_is_refused(self):
        for value in ([], "bad", 123, {"pid": "123"}):
            with self.subTest(value=value):
                self.tunnel.state_path.write_text(json.dumps(value))
                with self.assertRaisesRegex(TunnelError, "Invalid kvpn state"):
                    self.tunnel.load()

    def test_lock_excludes_another_process(self):
        code = "import kvpn_tunnel as t, sys\nwith t.Tunnel(sys.argv[1]).lock(): pass"
        with self.tunnel.lock():
            result = subprocess.run([sys.executable, "-c", code, str(self.tunnel.directory)],
                                    cwd=support.ROOT, capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("in progress", result.stderr)

    def test_process_is_owned_only_with_matching_identity(self):
        with patch.object(tunnel_module, "process_identity", return_value=self.process):
            self.assertIsNotNone(self.tunnel.owned_process(self.state))
        for changed in ({"started": "other"}, {"uid": 501}, {"command": "/bin/sleep 100"}):
            with self.subTest(changed=changed), \
                 patch.object(tunnel_module, "process_identity", return_value=dict(self.process, **changed)):
                self.assertIsNone(self.tunnel.owned_process(self.state))

    def test_startup_pid_is_adopted_only_near_launch_time(self):
        started = time.mktime(time.strptime(self.process["started"], "%a %b %d %H:%M:%S %Y"))
        log = "Continuing in background; pid 98765"
        for launched, owned in ((started, True), (started + 3600, False)):
            state = dict(self.state, pid=None, process_started=None, launch_started_at=launched)
            with self.subTest(owned=owned), patch.object(self.tunnel, "logs", return_value=log), \
                 patch.object(tunnel_module, "process_identity", return_value=self.process):
                self.assertEqual(self.tunnel.owned_process(state) is not None, owned)

    def test_disconnected_state_is_never_owned(self):
        with patch.object(tunnel_module, "process_identity", return_value=self.process):
            self.assertIsNone(self.tunnel.owned_process(dict(self.state, disconnected_at=time.time())))

    def test_unmanaged_openconnect_is_never_signalled(self):
        with patch.object(tunnel_module, "openconnect_pids", return_value=[98765]), \
             patch.object(tunnel_module.subprocess, "run") as run:
            with self.assertRaisesRegex(TunnelError, "not started by kvpn"):
                self.tunnel.disconnect()
        run.assert_not_called()

    def test_disconnect_rechecks_identity_after_sudo(self):
        with patch.object(self.tunnel, "load", return_value=self.state), \
             patch.object(self.tunnel, "owned_process", side_effect=[self.process, None]), \
             patch.object(tunnel_module.subprocess, "run") as run:
            with self.assertRaisesRegex(TunnelError, "changed"):
                self.tunnel.disconnect()
        self.assertEqual(run.call_args.args[0], ["sudo", "-v"])

    def test_status_uses_gateway_limit_when_known(self):
        state = dict(self.state, max_session_seconds=36000)
        with patch.object(self.tunnel, "load", return_value=state), \
             patch.object(self.tunnel, "owned_process", return_value=self.process), \
             patch.object(tunnel_module, "openconnect_pids", return_value=[98765]):
            status = self.tunnel.status()
        self.assertEqual(status["session_limit_source"], "gateway")
        self.assertAlmostEqual(status["remaining_seconds"], 35940, delta=2)

    def test_log_phase(self):
        phase, address = tunnel_module.phase_from_log(
            "Configured as 172.25.1.2, SSL\nESP session established\nServer terminated (session expired)")
        self.assertEqual((phase, address), ("session expired", "172.25.1.2"))

    def test_scrubber_removes_secrets(self):
        source = ("url https://kvpn.test/cb?code=SECRET&x=TOKEN DSID=COOKIE password=PASSWORD\n"
                  "Authorization: Bearer BEARER\n")
        result = subprocess.run([sys.executable, str(Path(tunnel_module.__file__)), "--scrub"],
                                input=source, text=True, capture_output=True)
        for secret in ("SECRET", "TOKEN", "COOKIE", "PASSWORD", "BEARER"):
            self.assertNotIn(secret, result.stdout)

    def test_failed_sudo_leaves_no_state(self):
        session = kvpn_gateway.GatewaySession("SYNTHETIC", time.time(), None)
        with patch.object(self.tunnel, "assert_no_tunnel"), \
             patch.object(tunnel_module.shutil, "which", return_value="/opt/homebrew/bin/openconnect"), \
             patch.object(tunnel_module.subprocess, "run",
                          side_effect=subprocess.CalledProcessError(1, ["sudo", "-v"])):
            with self.assertRaises(subprocess.CalledProcessError):
                self.tunnel.launch(session, unattended=False)
        self.assertFalse(self.tunnel.state_path.exists())

    def test_fake_openconnect_starts_detached_and_stops(self):
        # Only sudo and OpenConnect are fakes; forking, pipes, the log scrubber,
        # state capture and SIGTERM shutdown are real.
        # Like OpenConnect --background: the parent reports the child's PID and exits.
        fake = self.base / "openconnect"
        fake.write_text("""#!/usr/bin/env python3
import os, sys, time, signal
if not sys.stdin.readline().startswith('DSID='): sys.exit(4)
child = os.fork()
if child:
    print('Continuing in background; pid %d' % child, flush=True)
    sys.exit(0)
signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
print('Configured as 172.25.1.2, SSL connected', flush=True)
print('ESP session established with server', flush=True)
print('Authorization: Bearer SYNTHETIC_SECRET', flush=True)
time.sleep(20)
""")
        fake.chmod(0o700)
        sudo = self.base / "sudo"
        sudo.write_text("""#!/usr/bin/env python3
import os, sys
args = sys.argv[1:]
if args in (['-v'], ['-n', '-v']): sys.exit(0)
if args and args[0] == '-n': args = args[1:]
os.execvp(args[0], args)
""")
        sudo.chmod(0o700)
        real_identity = tunnel_module.process_identity

        def identity(pid):
            found = real_identity(pid)
            if found and str(fake) in found["command"]:
                found["command"] = found["command"][found["command"].index(str(fake)):]
                found["uid"] = 0  # stands in for the root-owned process
            return found

        def running():
            pid = self.tunnel.load().get("pid")
            return [pid] if pid and identity(pid) else []

        session = kvpn_gateway.GatewaySession("SYNTHETIC_COOKIE", time.time(), 36000)
        pid = None
        with patch.dict(os.environ, {"PATH": str(self.base) + os.pathsep + os.environ["PATH"]}), \
             patch.object(tunnel_module.shutil, "which", return_value=str(fake)), \
             patch.object(tunnel_module, "process_identity", side_effect=identity), \
             patch.object(tunnel_module, "openconnect_pids", side_effect=running):
            try:
                self.tunnel.launch(session, unattended=True)
                pid = self.tunnel.load()["pid"]
                self.assertNotEqual(os.getsid(pid), os.getsid(0))
                time.sleep(0.2)
                log = self.tunnel.log_path.read_text()
                self.assertNotIn("SYNTHETIC_SECRET", log)
                self.assertNotIn("SYNTHETIC_COOKIE", log)
                with self.assertRaises(TunnelError):
                    self.tunnel.assert_no_tunnel()
                self.tunnel.disconnect()
                self.assertIsNone(identity(pid))
            finally:
                if pid and real_identity(pid):
                    os.kill(pid, 15)


if __name__ == "__main__":
    unittest.main()
