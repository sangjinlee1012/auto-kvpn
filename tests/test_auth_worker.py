"""The sign-in worker: its code wait, its consent to replace another session, and the error events it emits."""
import io
import json
import time
import unittest
from types import SimpleNamespace
from unittest.mock import Mock, patch

import support
import auth_worker
from kvpn_gateway import (AccountRejected, CodeRequestRefused, CodeRequestReply, ExistingSessionError, GatewayError,
                          GatewaySecurityError, VerificationRejected)
from kvpn_sms import SMSError

# KAIST's reply to a code request that it accepts, as a stand-in portal answers it.
ACCEPTED = CodeRequestReply.read(200, '{"result": true}')

# The attempt's end in these tests: 300 s after the patched wall clock.
NOW = 1000.0
EXPIRES_AT = NOW + 300


def clock(*values):
    """A monotonic clock that returns `values` in turn, then keeps the last."""
    remaining = list(values)
    return lambda: remaining.pop(0) if len(remaining) > 1 else remaining[0]


def failure_event(error):
    """Run the worker until `error` stops its sign-in, and return the error event it emits."""
    request = {"username": "u", "password": "p", "realm": "KAIST Members", "expires_at": time.time() + 300,
               "delivery": "automatic-sms"}
    with patch.object(auth_worker.sys, "stdin", io.StringIO(json.dumps(request) + "\n")), \
         patch.object(auth_worker, "emit") as emit, patch.object(auth_worker, "sign_in", side_effect=error):
        auth_worker.main()
    return emit.call_args.args[0]


class FailureEventTests(unittest.TestCase):
    def test_each_failure_is_a_kind_and_a_reason_code_without_a_sentence(self):
        import ssl
        import urllib.error

        def http(status):
            return urllib.error.HTTPError("https://example.invalid", status, "private exception content", {}, None)

        for error, expected in [
                (AccountRejected("rejected"), {"kind": "account", "reason": "rejected"}),
                (VerificationRejected("missing"), {"kind": "verification", "reason": "missing"}),
                (GatewaySecurityError("redirect"), {"kind": "security", "reason": "redirect"}),
                (urllib.error.URLError(ssl.SSLCertVerificationError()), {"kind": "security", "reason": "certificate"}),
                (urllib.error.URLError("private exception content"), {"kind": "network", "reason": "unreachable"}),
                (OSError("private exception content"), {"kind": "network", "reason": "unreachable"}),
                (http(503), {"kind": "network", "reason": "http", "http_status": 503}),
                (http(404), {"kind": "protocol", "reason": "http", "http_status": 404}),
                (ExistingSessionError("kept"), {"kind": "session", "reason": "kept"}),
                (auth_worker.ReplacementExpired("expired"), {"kind": "replacement-expired"}),
                (auth_worker.CodeTimeout(SMSError("permission")), {"kind": "code", "reason": "permission"}),
                (CodeRequestRefused(), {"kind": "code-refused"}),
                (ValueError("private exception content"), {"kind": "unexpected", "error_type": "ValueError"})]:
            with self.subTest(expected=expected):
                self.assertEqual(failure_event(error), {"event": "error", **expected})

    def test_changed_page_is_not_reported_as_bad_credentials(self):
        self.assertEqual(failure_event(GatewayError("login-form")),
                         {"event": "error", "kind": "protocol", "reason": "login-form"})


class CodeWaitTests(unittest.TestCase):

    def test_automatic_code_uses_the_mark_before_requesting_sms(self):
        """KAIST's reply to the request is reported, redacted, before the code wait."""
        reader = Mock()
        reader.find_sender.return_value = "KAIST-SENDER"
        reader.mark.return_value = (42, 100)
        reader.fresh_code.return_value = "123456"
        sender = Mock(return_value=ACCEPTED)
        with patch.object(auth_worker, "SMSReader", return_value=reader), \
             patch.object(auth_worker, "emit") as emit, \
             patch.object(auth_worker.time, "time", return_value=NOW), \
             patch.object(auth_worker.select, "select", return_value=([], [], [])):
            code = auth_worker.obtain_code(sender, EXPIRES_AT)
        self.assertEqual(code, "123456")
        reader.fresh_code.assert_called_once_with("KAIST-SENDER", (42, 100))
        sender.assert_called_once_with("sms")
        reply = {"http_status": 200, "json": True, "length": 16,
                 "shape": {"object": [{"key": {"string": "result"}, "value": {"boolean": True}}]}}
        self.assertEqual([call.args[0] for call in emit.call_args_list],
                         [{"event": "requesting-code"}, {"event": "code-requested", "delivery": "sms", "reply": reply},
                          {"event": "code", "automatic": True, "deadline": EXPIRES_AT}, {"event": "code-read"}])

    def test_a_typed_code_counts_while_messages_is_read_and_wins_a_tie(self):
        """A code typed during automatic reading is sent, and no code-read follows it."""
        reader = Mock()
        reader.find_sender.return_value = "KAIST-SENDER"
        reader.mark.return_value = (42, 100)
        reader.fresh_code.return_value = "123456"
        incoming = io.StringIO('{"code":"654321"}\n')
        with patch.object(auth_worker, "SMSReader", return_value=reader), \
             patch.object(auth_worker, "emit") as emit, patch.object(auth_worker.sys, "stdin", incoming), \
             patch.object(auth_worker.time, "time", return_value=NOW), \
             patch.object(auth_worker.select, "select", return_value=([incoming], [], [])):
            self.assertEqual(auth_worker.obtain_code(Mock(return_value=ACCEPTED), EXPIRES_AT), "654321")
        reader.fresh_code.assert_not_called()
        self.assertNotIn({"event": "code-read"}, [call.args[0] for call in emit.call_args_list])

    def test_a_refused_request_ends_the_sign_in_after_reporting_the_reply(self):
        """No code wait follows a refusal, and the request is not repeated."""
        sender = Mock(return_value=CodeRequestReply.read(200, '{"result": false}'))
        with patch.object(auth_worker, "SMSReader"), patch.object(auth_worker, "emit") as emit:
            with self.assertRaises(CodeRequestRefused):
                auth_worker.obtain_code(sender, EXPIRES_AT)
        sender.assert_called_once_with("sms")
        self.assertEqual([call.args[0]["event"] for call in emit.call_args_list], ["requesting-code", "code-requested"])

    def test_uncertain_sms_delivery_is_reported_before_the_request_fails(self):
        events = []

        def send(delivery):
            self.assertEqual(delivery, "sms")
            self.assertEqual(events, [{"event": "requesting-code"}])
            raise OSError("Response lost after sending")

        with patch.object(auth_worker, "SMSReader"), \
             patch.object(auth_worker, "emit", side_effect=events.append):
            with self.assertRaises(OSError):
                auth_worker.obtain_code(send, EXPIRES_AT)

    def test_manual_code_works_without_messages_permission(self):
        reader = Mock()
        reader.find_sender.side_effect = SMSError("permission")
        incoming = io.StringIO('{"code":"654321"}\n')
        with patch.object(auth_worker, "SMSReader", return_value=reader), \
             patch.object(auth_worker, "emit") as emit, patch.object(auth_worker.sys, "stdin", incoming), \
             patch.object(auth_worker.time, "time", return_value=NOW), \
             patch.object(auth_worker.select, "select", return_value=([incoming], [], [])):
            self.assertEqual(auth_worker.obtain_code(Mock(return_value=ACCEPTED), EXPIRES_AT), "654321")
        # The app is told why reading failed, and until when a code is accepted, so it can offer the
        # matching setting. The app owns the sentence.
        self.assertEqual(emit.call_args.args[0], {"event": "code", "automatic": False, "reason": "permission",
                                                  "deadline": EXPIRES_AT})

    def test_a_typed_sms_code_never_opens_messages(self):
        """A person who chose to type the SMS code types it, and Messages is not read."""
        incoming = io.StringIO('{"code":"654321"}\n')
        with patch.object(auth_worker, "SMSReader") as reader, \
             patch.object(auth_worker, "emit") as emit, patch.object(auth_worker.sys, "stdin", incoming), \
             patch.object(auth_worker.time, "time", return_value=NOW), \
             patch.object(auth_worker.select, "select", return_value=([incoming], [], [])):
            sender = Mock(return_value=ACCEPTED)
            self.assertEqual(auth_worker.obtain_code(sender, EXPIRES_AT, "typed-sms"), "654321")
        reader.assert_not_called()
        sender.assert_called_once_with("sms")
        # No reason: nothing is wrong with Messages, the person chose to type.
        self.assertEqual(emit.call_args.args[0], {"event": "code", "automatic": False, "deadline": EXPIRES_AT})

    def test_an_email_code_asks_kaist_for_email_once_and_never_opens_messages(self):
        """The whole worker with the email delivery: one request for an email, a typed code, and no recipient
        in any event."""
        request = {"username": "u", "password": "p", "realm": "KAIST Members", "expires_at": EXPIRES_AT,
                   "delivery": "typed-email"}
        incoming = io.StringIO(json.dumps(request) + '\n{"code":"123456"}\n')
        send = Mock(return_value=CodeRequestReply.read(200, '{"email":"someone@example.invalid","result":true}'))
        events = []

        def sign_in(account, obtain_code, allow_replacement):
            self.assertEqual(obtain_code(send), "123456")
            return SimpleNamespace(dsid="synthetic-cookie", authenticated_at=NOW, max_session_seconds=36000)

        with patch.object(auth_worker, "SMSReader") as reader, patch.object(auth_worker.sys, "stdin", incoming), \
             patch.object(auth_worker, "sign_in", side_effect=sign_in), \
             patch.object(auth_worker, "emit", side_effect=events.append), \
             patch.object(auth_worker.time, "time", return_value=NOW), \
             patch.object(auth_worker.select, "select", return_value=([incoming], [], [])):
            auth_worker.main()
        send.assert_called_once_with("email")
        reader.assert_not_called()
        self.assertEqual([event["event"] for event in events], ["requesting-code", "code-requested", "code", "session"])
        self.assertEqual(events[1]["delivery"], "email")
        self.assertNotIn("example.invalid", json.dumps(events))
        self.assertEqual(events[2], {"event": "code", "automatic": False, "deadline": EXPIRES_AT})

    def test_an_unknown_delivery_requests_no_code(self):
        """The worker never falls back to another channel: a delivery it does not know ends before any request."""
        request = {"username": "u", "password": "p", "realm": "KAIST Members", "expires_at": time.time() + 300,
                   "delivery": "email"}
        with patch.object(auth_worker.sys, "stdin", io.StringIO(json.dumps(request) + "\n")), \
             patch.object(auth_worker, "emit") as emit, patch.object(auth_worker, "sign_in") as sign_in:
            auth_worker.main()
        sign_in.assert_not_called()
        self.assertEqual(emit.call_args.args[0], {"event": "error", "kind": "unexpected", "error_type": "ValueError"})

    def test_code_typed_after_two_minutes_is_accepted_until_the_attempts_end(self):
        """The code event carries the attempt's end, which the app shows."""
        # A code typed late in the wait still counts until the attempt's end, which the code event reports.
        reader = Mock()
        reader.find_sender.side_effect = SMSError("no-sender")
        incoming = io.StringIO('{"code":"654321"}\n')
        with patch.object(auth_worker, "SMSReader", return_value=reader), \
             patch.object(auth_worker, "emit") as emit, patch.object(auth_worker.sys, "stdin", incoming), \
             patch.object(auth_worker.time, "time", return_value=NOW), \
             patch.object(auth_worker.time, "monotonic", side_effect=clock(0, 250)), \
             patch.object(auth_worker.select, "select", return_value=([incoming], [], [])):
            self.assertEqual(auth_worker.obtain_code(Mock(return_value=ACCEPTED), EXPIRES_AT), "654321")
        self.assertEqual(emit.call_args.args[0]["deadline"], EXPIRES_AT)

    def test_no_code_is_accepted_after_the_attempts_end(self):
        incoming = io.StringIO('{"code":"654321"}\n')
        with patch.object(auth_worker, "SMSReader"), patch.object(auth_worker, "emit"), \
             patch.object(auth_worker.sys, "stdin", incoming), \
             patch.object(auth_worker.time, "time", return_value=NOW), \
             patch.object(auth_worker.time, "monotonic", side_effect=clock(0, 299, 300)), \
             patch.object(auth_worker.select, "select", return_value=([incoming], [], [])):
            with self.assertRaises(auth_worker.CodeTimeout):
                auth_worker.obtain_code(Mock(return_value=ACCEPTED), EXPIRES_AT)

    def test_code_is_read_once_access_is_granted_while_waiting(self):
        reader = Mock()
        reader.find_sender.side_effect = [SMSError("permission"), "KAIST-SENDER"]
        reader.fresh_code.return_value = "123456"
        with patch.object(auth_worker, "SMSReader", return_value=reader), \
             patch.object(auth_worker, "emit") as emit, \
             patch.object(auth_worker.time, "time", return_value=500.0), \
             patch.object(auth_worker.select, "select", return_value=([], [], [])):
            self.assertEqual(auth_worker.obtain_code(Mock(return_value=ACCEPTED), 800.0), "123456")
        # Texts older than the request cannot supply the code, although the mark came late.
        reader.fresh_code.assert_called_once_with("KAIST-SENDER", (0, 500))
        self.assertEqual(emit.call_args_list[-2].args[0], {"event": "code", "automatic": True, "deadline": 800.0})
        self.assertEqual(emit.call_args.args[0], {"event": "code-read"})

    def test_a_busy_messages_database_is_read_again_at_the_next_tick(self):
        """One query over its time budget does not end automatic reading for the attempt."""
        reader = Mock()
        reader.find_sender.return_value = "KAIST-SENDER"
        reader.mark.return_value = (10, 400)
        reader.fresh_code.side_effect = [SMSError("database"), "123456"]
        with patch.object(auth_worker, "SMSReader", return_value=reader), \
             patch.object(auth_worker, "emit") as emit, \
             patch.object(auth_worker.time, "time", return_value=500.0), \
             patch.object(auth_worker.time, "monotonic", side_effect=clock(0, *range(1, 20), 301)), \
             patch.object(auth_worker.select, "select", return_value=([], [], [])):
            self.assertEqual(auth_worker.obtain_code(Mock(return_value=ACCEPTED), 800.0), "123456")
        events = [call.args[0] for call in emit.call_args_list]
        self.assertIn({"event": "code", "automatic": False, "reason": "database", "deadline": 800.0}, events)
        self.assertEqual(events[-2:], [{"event": "code", "automatic": True, "deadline": 800.0}, {"event": "code-read"}])
        # Only texts after the request can supply the code once reading resumes.
        self.assertEqual(reader.fresh_code.call_args.args, ("KAIST-SENDER", (0, 500)))

    def test_timeout_keeps_the_reason_codes_were_not_read(self):
        reader = Mock()
        reader.find_sender.side_effect = SMSError("no-sender")
        with patch.object(auth_worker, "SMSReader", return_value=reader), patch.object(auth_worker, "emit"), \
             patch.object(auth_worker.time, "time", return_value=NOW), \
             patch.object(auth_worker.time, "monotonic", side_effect=clock(0, 301)):
            with self.assertRaises(auth_worker.CodeTimeout) as caught:
                auth_worker.obtain_code(Mock(return_value=ACCEPTED), EXPIRES_AT)
        self.assertEqual(caught.exception.reason, "no-sender")

    def test_timeout_does_not_request_another_sms(self):
        sender = Mock(return_value=ACCEPTED)
        with patch.object(auth_worker, "SMSReader"), patch.object(auth_worker, "emit"), \
             patch.object(auth_worker.time, "time", return_value=NOW), \
             patch.object(auth_worker.time, "monotonic", side_effect=clock(0, 301)):
            with self.assertRaises(auth_worker.CodeTimeout):
                auth_worker.obtain_code(sender, EXPIRES_AT)
        sender.assert_called_once_with("sms")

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
                     patch.object(auth_worker.time, "time", return_value=NOW), \
                     patch.object(auth_worker.time, "monotonic", side_effect=[0, 299, 299.5, 300, 300, 300]):
                    with self.assertRaises(auth_worker.CodeTimeout):
                        auth_worker.obtain_code(Mock(return_value=ACCEPTED), EXPIRES_AT)

    def test_closed_input_cancels_the_pending_code(self):
        incoming = io.StringIO("")
        with patch.object(auth_worker, "SMSReader"), patch.object(auth_worker, "emit"), \
             patch.object(auth_worker.sys, "stdin", incoming), \
             patch.object(auth_worker.time, "time", return_value=NOW), \
             patch.object(auth_worker.select, "select", return_value=([incoming], [], [])):
            with self.assertRaisesRegex(GatewayError, "^cancelled$"):
                auth_worker.obtain_code(Mock(return_value=ACCEPTED), EXPIRES_AT)


FIELDS = [{"type": {"string": "checkbox"}, "name": {"string": "postfixSID"}}]


class ExistingSessionTests(unittest.TestCase):
    def test_confirmation_resumes_one_verified_sign_in_without_another_sms(self):
        expiry = time.time() + 300
        request = {"username": "u", "password": "p", "realm": "KAIST Members", "expires_at": expiry,
                   "delivery": "automatic-sms"}
        incoming = io.StringIO(json.dumps(request) + '\n{"replace":true}\n')
        send = Mock()
        events = []

        def sign_in(account, obtain_code, allow_replacement):
            # The gateway asks for consent only after verification in this same call.
            self.assertEqual(obtain_code(send), "123456")
            self.assertTrue(allow_replacement(FIELDS))
            self.assertEqual(events[-1]["event"], "replacement")
            return SimpleNamespace(dsid="synthetic-cookie", authenticated_at=100, max_session_seconds=36000)

        def obtain_code(sender, expires_at, delivery):
            # A code is accepted until the attempt's end.
            self.assertEqual(expires_at, expiry)
            self.assertEqual(delivery, "automatic-sms")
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
        self.assertEqual(events[0]["fields"], FIELDS)

    def test_closed_pipe_leaves_the_other_session_alone(self):
        incoming = io.StringIO("")
        with patch.object(auth_worker.sys, "stdin", incoming), patch.object(auth_worker, "emit"), \
             patch.object(auth_worker.select, "select", return_value=([incoming], [], [])):
            with self.assertRaisesRegex(ExistingSessionError, "^cancelled$"):
                auth_worker.confirm_replacement(time.time() + 120, [])

    def test_expired_confirmation_leaves_the_other_session_alone(self):
        with patch.object(auth_worker, "emit") as emit, \
             patch.object(auth_worker.time, "monotonic", side_effect=[0, 121]):
            with self.assertRaises(auth_worker.ReplacementExpired):
                auth_worker.confirm_replacement(time.time() + 120, [])
        self.assertEqual(emit.call_args.args[0]["event"], "replacement")

    def test_confirmation_that_finishes_reading_at_expiry_is_not_accepted(self):
        incoming = io.StringIO('{"replace":true}\n')
        with patch.object(auth_worker.sys, "stdin", incoming), patch.object(auth_worker, "emit"), \
             patch.object(auth_worker.select, "select", return_value=([incoming], [], [])), \
             patch.object(auth_worker.time, "monotonic", side_effect=[0, 119, 119.5, 120, 120]):
            with self.assertRaises(ExistingSessionError):
                auth_worker.confirm_replacement(time.time() + 120, [])

    def test_only_an_explicit_boolean_confirmation_is_accepted(self):
        for message in ['{"replace":false}', '{"replace":1}', '{"replace":"true"}',
                        '{"replace":true,"command":"anything"}', '[]']:
            with self.subTest(message=message):
                incoming = io.StringIO(message + "\n")
                with patch.object(auth_worker.sys, "stdin", incoming), patch.object(auth_worker, "emit"), \
                     patch.object(auth_worker.select, "select", return_value=([incoming], [], [])):
                    with self.assertRaises(ExistingSessionError):
                        auth_worker.confirm_replacement(time.time() + 120, [])

    def test_startup_request_cannot_grant_replacement_consent(self):
        incoming = io.StringIO('{"username":"u","password":"p","realm":"KAIST Members","replace":true}\n')
        with patch.object(auth_worker.sys, "stdin", incoming), patch.object(auth_worker, "emit") as emit, \
             patch.object(auth_worker, "sign_in") as login:
            auth_worker.main()
        login.assert_not_called()
        self.assertEqual(emit.call_args.args[0]["event"], "error")


class ErrorKindTests(unittest.TestCase):
    def test_every_emitted_error_kind_is_in_the_shared_set(self):
        # The app reads ERROR_KINDS through WorkerCodeTests, so a kind missing from it has no sentence.
        self.assertEqual(support.string_literals("auth_worker.py", key="kind"), set(auth_worker.ERROR_KINDS))


if __name__ == "__main__":
    unittest.main()
