"""Verification polling belongs to the short-lived authentication worker."""
import io
import json
import time
import unittest
from types import SimpleNamespace
from unittest.mock import Mock, patch

import support  # noqa: F401
import auth_worker
from kvpn_gateway import AccountRejected, ExistingSessionError, GatewayError, GatewaySecurityError, VerificationRejected
from kvpn_sms import SMSError


class CodeWaitTests(unittest.TestCase):
    def test_failure_kind_preserves_the_required_recovery(self):
        import ssl
        import urllib.error
        for error, expected in [(AccountRejected("Rejected"), "account"),
                                (VerificationRejected("Expired"), "verification"),
                                (GatewaySecurityError("Unsafe redirect"), "security"),
                                (urllib.error.URLError(ssl.SSLCertVerificationError()), "security"),
                                (OSError("private exception content"), "network")]:
            with self.subTest(expected=expected):
                request = {"username": "u", "password": "p", "realm": "KAIST Members", "expires_at": time.time() + 300}
                with patch.object(auth_worker.sys, "stdin", io.StringIO(json.dumps(request) + "\n")), \
                     patch.object(auth_worker, "emit") as emit, patch.object(auth_worker, "sign_in", side_effect=error):
                    auth_worker.main()
                self.assertEqual(emit.call_args.args[0]["kind"], expected)
                self.assertNotIn("private exception content", str(emit.call_args.args[0]))

    def test_changed_page_is_not_reported_as_bad_credentials(self):
        request = {"username": "u", "password": "p", "realm": "KAIST Members", "expires_at": time.time() + 300}
        incoming = io.StringIO(json.dumps(request) + "\n")
        with patch.object(auth_worker.sys, "stdin", incoming), patch.object(auth_worker, "emit") as emit, \
             patch.object(auth_worker, "sign_in", side_effect=GatewayError("No login form. No code was requested.")):
            auth_worker.main()
        self.assertEqual(emit.call_args.args[0]["kind"], "protocol")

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

    def test_uncertain_sms_delivery_is_reported_before_the_request_fails(self):
        events = []

        def send(delivery):
            self.assertEqual(delivery, "sms")
            self.assertEqual(events, [{"event": "sms-requested"}])
            raise OSError("Response lost after sending")

        with patch.object(auth_worker, "SMSReader"), \
             patch.object(auth_worker, "emit", side_effect=events.append):
            with self.assertRaises(OSError):
                auth_worker.obtain_code(send)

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
        self.assertNotIn("Enter this code by hand once.", str(caught.exception))
        self.assertIn("This sign-in has ended", str(caught.exception))
        self.assertIn("Retry Now", str(caught.exception))

    def test_timeout_does_not_request_another_sms(self):
        sender = Mock()
        with patch.object(auth_worker, "SMSReader"), patch.object(auth_worker, "emit"), \
             patch.object(auth_worker.time, "monotonic", side_effect=[0, 121]):
            with self.assertRaisesRegex(GatewayError, "two minutes"):
                auth_worker.obtain_code(sender)
        sender.assert_called_once_with("sms")

    def test_expired_code_keeps_the_permission_fix_without_inviting_stale_entry(self):
        error = auth_worker.CodeTimeout(SMSError("permission", "Turn on Full Disk Access or enter the code by hand."))
        self.assertIn("Full Disk Access", str(error))
        self.assertIn("Retry Now", str(error))
        self.assertNotIn("enter the code by hand", str(error))

    def test_code_that_finishes_reading_at_expiry_is_not_submitted(self):
        for manual in [False, True]:
            with self.subTest(manual=manual):
                reader = Mock()
                reader.fresh_code.return_value = "123456"
                incoming = io.StringIO('{"code":"123456"}\n')
                ready = [incoming] if manual else []
                with patch.object(auth_worker, "SMSReader", return_value=reader), patch.object(auth_worker, "emit"), \
                     patch.object(auth_worker.sys, "stdin", incoming), \
                     patch.object(auth_worker.select, "select", return_value=(ready, [], [])), \
                     patch.object(auth_worker.time, "monotonic", side_effect=[0, 119, 119.5, 120, 120, 120]):
                    with self.assertRaises(auth_worker.CodeTimeout):
                        auth_worker.obtain_code(Mock())

    def test_closed_input_cancels_the_pending_code(self):
        incoming = io.StringIO("")
        with patch.object(auth_worker, "SMSReader"), patch.object(auth_worker, "emit"), \
             patch.object(auth_worker.sys, "stdin", incoming), \
             patch.object(auth_worker.select, "select", return_value=([incoming], [], [])):
            with self.assertRaisesRegex(GatewayError, "cancelled"):
                auth_worker.obtain_code(Mock())



class ExistingSessionTests(unittest.TestCase):
    def test_confirmation_resumes_one_verified_sign_in_without_another_sms(self):
        expiry = time.time() + 300
        request = {"username": "u", "password": "p", "realm": "KAIST Members", "expires_at": expiry}
        incoming = io.StringIO(json.dumps(request) + '\n{"replace":true}\n')
        send = Mock()
        events = []

        def sign_in(account, obtain_code, allow_replacement):
            # The gateway asks for consent only after verification in this same call.
            self.assertEqual(obtain_code(send), "123456")
            self.assertTrue(allow_replacement())
            self.assertEqual(events[-1]["event"], "replacement")
            return SimpleNamespace(dsid="synthetic-cookie", authenticated_at=100, max_session_seconds=36000)

        def obtain_code(sender):
            sender("sms")
            return "123456"

        with patch.object(auth_worker.sys, "stdin", incoming), \
             patch.object(auth_worker.select, "select", return_value=([incoming], [], [])), \
             patch.object(auth_worker, "obtain_code", side_effect=obtain_code), \
             patch.object(auth_worker, "sign_in", side_effect=sign_in) as login, \
             patch.object(auth_worker, "emit", side_effect=events.append):
            auth_worker.main()
        login.assert_called_once()
        send.assert_called_once_with("sms")
        self.assertEqual([event["event"] for event in events], ["replacement", "session"])
        self.assertEqual(events[0]["expires_at"], expiry)

    def test_closed_pipe_leaves_the_other_session_alone(self):
        incoming = io.StringIO("")
        with patch.object(auth_worker.sys, "stdin", incoming), patch.object(auth_worker, "emit"), \
             patch.object(auth_worker.select, "select", return_value=([incoming], [], [])):
            with self.assertRaisesRegex(ExistingSessionError, "not replaced"):
                auth_worker.confirm_replacement(time.time() + 120)

    def test_expired_confirmation_leaves_the_other_session_alone(self):
        with patch.object(auth_worker, "emit") as emit, \
             patch.object(auth_worker.time, "monotonic", side_effect=[0, 121]):
            with self.assertRaisesRegex(auth_worker.ReplacementExpired, "confirmation expired"):
                auth_worker.confirm_replacement(time.time() + 120)
        self.assertEqual(emit.call_args.args[0]["event"], "replacement")

    def test_confirmation_that_finishes_reading_at_expiry_is_not_accepted(self):
        incoming = io.StringIO('{"replace":true}\n')
        with patch.object(auth_worker.sys, "stdin", incoming), patch.object(auth_worker, "emit"), \
             patch.object(auth_worker.select, "select", return_value=([incoming], [], [])), \
             patch.object(auth_worker.time, "monotonic", side_effect=[0, 119, 119.5, 120, 120]):
            with self.assertRaisesRegex(ExistingSessionError, "not replaced"):
                auth_worker.confirm_replacement(time.time() + 120)

    def test_only_an_explicit_boolean_confirmation_is_accepted(self):
        for message in ['{"replace":false}', '{"replace":1}', '{"replace":"true"}',
                        '{"replace":true,"command":"anything"}', '[]']:
            with self.subTest(message=message):
                incoming = io.StringIO(message + "\n")
                with patch.object(auth_worker.sys, "stdin", incoming), patch.object(auth_worker, "emit"), \
                     patch.object(auth_worker.select, "select", return_value=([incoming], [], [])):
                    with self.assertRaises(ExistingSessionError):
                        auth_worker.confirm_replacement(time.time() + 120)

    def test_startup_request_cannot_grant_replacement_consent(self):
        incoming = io.StringIO('{"username":"u","password":"p","realm":"KAIST Members","replace":true}\n')
        with patch.object(auth_worker.sys, "stdin", incoming), patch.object(auth_worker, "emit") as emit, \
             patch.object(auth_worker, "sign_in") as login:
            auth_worker.main()
        login.assert_not_called()
        self.assertEqual(emit.call_args.args[0]["event"], "error")

if __name__ == "__main__":
    unittest.main()
