"""Verification polling belongs to the short-lived authentication worker."""
import io
import unittest
from unittest.mock import Mock, patch

import support  # noqa: F401
import auth_worker
from kvpn_gateway import GatewayError
from kvpn_sms import SMSError


class CodeWaitTests(unittest.TestCase):
    def test_automatic_code_uses_the_mark_before_requesting_sms(self):
        reader = Mock()
        reader.find_sender.return_value = "KAIST-SENDER"
        reader.mark.return_value = (42, 100)
        reader.fresh_code.return_value = "123456"
        sender = Mock()
        with patch.object(auth_worker, "SMSReader", return_value=reader), \
             patch.object(auth_worker, "emit") as emit, \
             patch.object(auth_worker.select, "select", return_value=([], [], [])):
            code = auth_worker.obtain_code(sender)
        self.assertEqual(code, "123456")
        reader.fresh_code.assert_called_once_with("KAIST-SENDER", (42, 100))
        sender.assert_called_once_with("sms")
        self.assertEqual(emit.call_args.args[0], {"event": "code", "automatic": True})

    def test_manual_code_works_without_messages_permission(self):
        reader = Mock()
        reader.find_sender.side_effect = SMSError("permission", "Turn on Auto KVPN in Full Disk Access.")
        incoming = io.StringIO('{"code":"654321"}\n')
        with patch.object(auth_worker, "SMSReader", return_value=reader), \
             patch.object(auth_worker, "emit") as emit, patch.object(auth_worker.sys, "stdin", incoming), \
             patch.object(auth_worker.select, "select", return_value=([incoming], [], [])):
            self.assertEqual(auth_worker.obtain_code(Mock()), "654321")
        # The app is told why reading failed, so it can offer the matching setting.
        self.assertEqual(emit.call_args.args[0], {"event": "code", "automatic": False, "reason": "permission",
                                                  "message": "Turn on Auto KVPN in Full Disk Access."})

    def test_code_is_read_once_access_is_granted_while_waiting(self):
        reader = Mock()
        reader.find_sender.side_effect = [SMSError("permission", "Turn on Full Disk Access."), "KAIST-SENDER"]
        reader.fresh_code.return_value = "123456"
        with patch.object(auth_worker, "SMSReader", return_value=reader), \
             patch.object(auth_worker, "emit") as emit, \
             patch.object(auth_worker.time, "time", return_value=500.0), \
             patch.object(auth_worker.select, "select", return_value=([], [], [])):
            self.assertEqual(auth_worker.obtain_code(Mock()), "123456")
        # Texts older than the request cannot supply the code, although the mark came late.
        reader.fresh_code.assert_called_once_with("KAIST-SENDER", (0, 500))
        self.assertEqual(emit.call_args.args[0], {"event": "code", "automatic": True})

    def test_timeout_keeps_the_reason_codes_were_not_read(self):
        reader = Mock()
        reader.find_sender.side_effect = SMSError("no-sender", "Enter this code by hand once.")
        with patch.object(auth_worker, "SMSReader", return_value=reader), patch.object(auth_worker, "emit"), \
             patch.object(auth_worker.time, "monotonic", side_effect=[0, 121]):
            with self.assertRaises(auth_worker.CodeTimeout) as caught:
                auth_worker.obtain_code(Mock())
        self.assertEqual(caught.exception.reason, "no-sender")
        self.assertIn("Enter this code by hand once.", str(caught.exception))

    def test_timeout_does_not_request_another_sms(self):
        sender = Mock()
        with patch.object(auth_worker, "SMSReader"), patch.object(auth_worker, "emit"), \
             patch.object(auth_worker.time, "monotonic", side_effect=[0, 121]):
            with self.assertRaisesRegex(GatewayError, "two minutes"):
                auth_worker.obtain_code(sender)
        sender.assert_called_once_with("sms")

    def test_closed_input_cancels_the_pending_code(self):
        incoming = io.StringIO("")
        with patch.object(auth_worker, "SMSReader"), patch.object(auth_worker, "emit"), \
             patch.object(auth_worker.sys, "stdin", incoming), \
             patch.object(auth_worker.select, "select", return_value=([incoming], [], [])):
            with self.assertRaisesRegex(GatewayError, "cancelled"):
                auth_worker.obtain_code(Mock())


if __name__ == "__main__":
    unittest.main()
