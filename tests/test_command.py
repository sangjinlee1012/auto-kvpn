"""The `kvpn` command: argument handling, ordering of checks, and a full mocked SMS sign-in."""
from contextlib import redirect_stderr, redirect_stdout
import io
import json
import time
import unittest
from unittest.mock import Mock, patch

import support
import kvpn_gateway as gateway
from kvpn_gateway import Account
from kvpn_sms import SMSError

kvpn = support.load_command()


class CommandTests(unittest.TestCase):
    def test_unknown_commands_never_connect(self):
        for typo in ("satus", "of", "", "connectt"):
            with self.subTest(typo=typo), redirect_stderr(io.StringIO()), \
                 patch.object(kvpn, "Tunnel") as tunnel:
                with self.assertRaises(SystemExit) as stopped:
                    kvpn.main([typo] if typo else [])
                self.assertEqual(stopped.exception.code, 2)
                tunnel.assert_not_called()

    def test_auto_without_messages_access_stops_before_account_and_sudo(self):
        with patch.object(kvpn, "Tunnel"), patch.object(kvpn.shutil, "which", return_value="/x/openconnect"), \
             patch.object(kvpn, "supervisor_status", return_value={"running": False}), \
             patch.object(kvpn.sys.stdin, "isatty", return_value=True), \
             patch.object(kvpn.SMSReader, "check_access", side_effect=SMSError("blocked")), \
             patch.object(kvpn.kvpn_credentials, "load") as load, \
             patch.object(kvpn.subprocess, "run") as run:
            with self.assertRaises(SMSError):
                kvpn.main(["auto"])
        load.assert_not_called()
        run.assert_not_called()

    def test_auto_already_running_touches_nothing(self):
        with patch.object(kvpn, "Tunnel"), patch.object(kvpn, "supervisor_status", return_value={"running": True}), \
             patch.object(kvpn, "SMSReader") as reader, patch.object(kvpn.subprocess, "run") as run, \
             redirect_stdout(io.StringIO()):
            kvpn.main(["auto"])
        reader.assert_not_called()
        run.assert_not_called()

    def test_disconnect_stops_reconnection_first(self):
        events = []
        with patch.object(kvpn, "Tunnel") as tunnel, \
             patch.object(kvpn, "request_stop", side_effect=lambda _: events.append("stop")):
            tunnel.return_value.disconnect.side_effect = lambda: events.append("disconnect")
            kvpn.main(["disconnect"])
        self.assertEqual(events, ["stop", "disconnect"])

    def test_status_json_is_machine_readable(self):
        with patch.object(kvpn, "Tunnel") as tunnel, \
             patch.object(kvpn, "supervisor_status", return_value={"running": False, "phase": "off"}), \
             redirect_stdout(io.StringIO()) as output:
            tunnel.return_value.status.return_value = {"status": "disconnected", "unmanaged_pids": []}
            kvpn.main(["status", "--json"])
        self.assertEqual(json.loads(output.getvalue())["status"], "disconnected")

    def test_connect_reads_sms_when_messages_is_readable(self):
        with patch.object(kvpn.SMSReader, "check_access"), \
             patch.object(kvpn.SMSReader, "find_sender", return_value="KAIST-SENDER"), \
             patch.object(kvpn.SMSReader, "mark", return_value=(0, time.time())), \
             patch.object(kvpn.SMSReader, "wait_for_code", return_value="123456"), \
             patch("builtins.input") as prompt, redirect_stdout(io.StringIO()):
            send = Mock()
            self.assertEqual(kvpn.sms_code_source()(send), "123456")
        send.assert_called_once_with("sms")
        prompt.assert_not_called()

    def test_connect_falls_back_to_typing_the_sms_code(self):
        with patch.object(kvpn.SMSReader, "check_access", side_effect=SMSError("blocked")), \
             patch("builtins.input", return_value="123456"), redirect_stdout(io.StringIO()):
            send = Mock()
            self.assertEqual(kvpn.sms_code_source()(send), "123456")
        send.assert_called_once_with("sms")

    def test_unattended_sign_in_reads_code_and_never_prints_secrets(self):
        reader = Mock()
        reader.mark.return_value = (0, time.time())
        reader.wait_for_code.return_value = "654321"
        tunnel = Mock()
        account = Account("user", "synthetic-password", "KAIST Members")
        with patch.object(gateway._Gateway, "open_sign_in_page", return_value=gateway.GATEWAY + "/"), \
             patch.object(gateway._Gateway, "submit_login", return_value="synthetic-dsid") as submit, \
             patch.object(gateway._Gateway, "max_session_seconds", return_value=36000), \
             patch.object(gateway._Portal, "open_session"), \
             patch.object(gateway._Portal, "send_code") as send, \
             patch.object(gateway._Portal, "submit_code", return_value="synthetic-token") as submit_code, \
             patch("builtins.input") as prompt, redirect_stdout(io.StringIO()) as output:
            obtain = kvpn.code_from_messages(reader, "KAIST-SENDER", lambda: False)
            session = kvpn.connect_once(tunnel, account, obtain, unattended=True)
        prompt.assert_not_called()
        send.assert_called_once_with("user", "sms")
        submit_code.assert_called_once_with("user", "654321")
        self.assertFalse(submit.call_args.args[2]())  # never replaces another session
        self.assertEqual(session.dsid, "synthetic-dsid")
        self.assertEqual(session.max_session_seconds, 36000)
        tunnel.launch.assert_called_once_with(session, unattended=True)
        for secret in ("654321", "synthetic-password", "synthetic-token", "synthetic-dsid"):
            self.assertNotIn(secret, output.getvalue())


if __name__ == "__main__":
    unittest.main()
