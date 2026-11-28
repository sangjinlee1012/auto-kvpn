"""The `auto` loop's stopping rules, with sudo, network and sign-in replaced."""
from pathlib import Path
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

import support  # noqa: F401
import kvpn_supervisor as supervisor
from kvpn_sms import SMSError
from kvpn_tunnel import Tunnel, TunnelError

SUDO_OK = SimpleNamespace(returncode=0, stdout="", stderr="")


class SupervisorTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.tunnel = Tunnel(Path(temporary.name) / "runtime")
        self.tunnel.load = Mock(return_value={})
        self.tunnel.assert_no_tunnel = Mock()

    def tunnel_running(self, running):
        self.tunnel.status = Mock(return_value={"managed": running, "unmanaged_pids": []})

    def stop_on_sleep(self):
        return patch.object(supervisor.time, "sleep", side_effect=lambda _: supervisor.request_stop(self.tunnel))

    def test_rolling_hour_limit(self):
        self.assertFalse(supervisor.sign_in_allowed([1, 2, 3], 4))
        self.assertTrue(supervisor.sign_in_allowed([1, 2, 3], 3604))

    def test_running_tunnel_is_only_watched(self):
        self.tunnel_running(True)
        connect = Mock()
        with patch.object(supervisor.subprocess, "run", return_value=SUDO_OK), self.stop_on_sleep():
            supervisor.supervise(self.tunnel, connect)
        connect.assert_not_called()
        self.assertEqual(supervisor.supervisor_status(self.tunnel)["phase"], "stopped")

    def test_failed_sign_in_stops_after_one_attempt(self):
        self.tunnel_running(False)
        connect = Mock(side_effect=SMSError("timeout"))
        with patch.object(supervisor.subprocess, "run", return_value=SUDO_OK), \
             patch.object(supervisor.time, "sleep"), \
             patch.object(supervisor, "gateway_reachable", return_value=True):
            with self.assertRaises(SMSError):
                supervisor.supervise(self.tunnel, connect)
        self.assertEqual(connect.call_count, 1)

    def test_lapsed_sudo_stops_before_sign_in(self):
        connect = Mock()
        with patch.object(supervisor.subprocess, "run", return_value=SimpleNamespace(returncode=1, stdout="", stderr="")):
            with self.assertRaisesRegex(TunnelError, "sudo"):
                supervisor.supervise(self.tunnel, connect)
        connect.assert_not_called()

    def test_offline_waits_without_requesting_a_code(self):
        self.tunnel_running(False)
        connect = Mock()
        with patch.object(supervisor.subprocess, "run", return_value=SUDO_OK), \
             patch.object(supervisor, "gateway_reachable", return_value=False), self.stop_on_sleep():
            supervisor.supervise(self.tunnel, connect)
        connect.assert_not_called()

    def test_only_one_supervisor(self):
        import fcntl
        import os
        from kvpn_tunnel import open_private
        lock = open_private(self.tunnel.directory / "auto.lock", os.O_RDWR | os.O_CREAT)
        self.addCleanup(os.close, lock)
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        with self.assertRaisesRegex(TunnelError, "already running"):
            supervisor.supervise(self.tunnel, Mock())


if __name__ == "__main__":
    unittest.main()
