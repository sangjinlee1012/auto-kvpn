"""Gateway sign-in decisions, with every HTTP request replaced by a canned page."""
import io
import json
import unittest
import urllib.error
from unittest.mock import patch

import support  # noqa: F401  (sets the import path)
import kvpn_gateway as gateway
from kvpn_gateway import Account, ExistingSessionError, GatewayError

WELCOME = gateway.GATEWAY + "/dana-na/auth/url_test/welcome.cgi"
LOGIN_FORM = '<form action="login.cgi" method="POST"></form>'
NOTICE = '''<form action="welcome.cgi" method="POST">
<input type="hidden" name="state" value="synthetic&amp;value">
<input type="submit" name="sn-preauth-proceed" value="Proceed">
<input type="submit" name="sn-preauth-decline" value="Decline"></form>'''
ACCOUNT = Account("user", "synthetic-password", "KAIST Members")


def page(url, body):
    return url, 200, {}, body


class SignInPageTests(unittest.TestCase):
    def open_page(self, first, second=LOGIN_FORM):
        session = gateway._Gateway()
        with patch.object(gateway, "_request", side_effect=[page(WELCOME, first), page(WELCOME, second)]) as request:
            session.open_sign_in_page()
        return session, request

    def test_login_form_found_without_notice(self):
        session, request = self.open_page(LOGIN_FORM)
        self.assertEqual(session.login_url, WELCOME.replace("welcome.cgi", "login.cgi"))
        self.assertEqual(request.call_count, 1)

    def test_notice_is_acknowledged_once_with_its_hidden_fields(self):
        session, request = self.open_page(NOTICE)
        self.assertEqual(request.call_count, 2)
        self.assertEqual(request.call_args_list[1].args[2],
                         {"state": "synthetic&value", "sn-preauth-proceed": "Proceed"})

    def test_unknown_page_stops_before_any_post(self):
        with patch.object(gateway, "_request", return_value=page(WELCOME, "<h1>Maintenance</h1>")) as request:
            with self.assertRaisesRegex(GatewayError, "^login-form$"):
                gateway._Gateway().open_sign_in_page()
        self.assertEqual(request.call_count, 1)

    def test_repeated_notice_is_not_followed_again(self):
        with patch.object(gateway, "_request", return_value=page(WELCOME, NOTICE)) as request:
            with self.assertRaises(GatewayError):
                gateway._Gateway().open_sign_in_page()
        self.assertEqual(request.call_count, 2)

    def test_notice_pointing_elsewhere_is_not_submitted(self):
        for action in ("https://other.test/welcome.cgi", "/logout.cgi"):
            with self.subTest(action=action):
                body = NOTICE.replace('action="welcome.cgi"', 'action="%s"' % action)
                with patch.object(gateway, "_request", return_value=page(WELCOME, body)) as request:
                    with self.assertRaisesRegex(GatewayError, "^notice-destination$"):
                        gateway._Gateway().open_sign_in_page()
                self.assertEqual(request.call_count, 1)

    def test_cross_origin_login_form_is_rejected(self):
        with patch.object(gateway, "_request", return_value=page(WELCOME, '<form action="https://other.test/login.cgi">')):
            with self.assertRaisesRegex(GatewayError, "^login-destination$"):
                gateway._Gateway().open_sign_in_page()


class ExistingSessionTests(unittest.TestCase):
    def gateway_at_login(self):
        session = gateway._Gateway()
        session.login_url = gateway.GATEWAY + "/login.cgi"
        session.welcome_url = gateway.GATEWAY + "/"
        return session

    def test_other_session_is_kept_when_replacement_is_refused(self):
        session = self.gateway_at_login()
        with patch.object(gateway, "_request", return_value=page(gateway.GATEWAY + "/?p=user-confirm", "")):
            with self.assertRaisesRegex(ExistingSessionError, "kept"):
                session.submit_login(ACCOUNT, "token", allow_replacement=lambda: False)

    def test_replacement_confirms_once(self):
        session = self.gateway_at_login()
        with patch.object(gateway, "_request", return_value=page(gateway.GATEWAY + "/?p=user-confirm", "")), \
             patch.object(session, "_confirm_replacement", return_value=(gateway.GATEWAY + "/home", "")) as confirm, \
             patch.object(gateway, "_cookie", return_value="synthetic-dsid"):
            self.assertEqual(session.submit_login(ACCOUNT, "token", allow_replacement=lambda: True), "synthetic-dsid")
        confirm.assert_called_once()

    def test_rejected_replacement_is_not_retried(self):
        session = self.gateway_at_login()
        confirm_page = (gateway.GATEWAY + "/?p=user-confirm", "")
        with patch.object(gateway, "_request", return_value=page(*confirm_page)), \
             patch.object(session, "_confirm_replacement", return_value=confirm_page) as confirm:
            with self.assertRaisesRegex(ExistingSessionError, "^not-accepted$"):
                session.submit_login(ACCOUNT, "token", allow_replacement=lambda: True)
        confirm.assert_called_once()


class SessionLimitTests(unittest.TestCase):
    def limit(self, value):
        body = '{"DSmaxTimeout": %s, "xsauth": "SECRET"}' % value
        with patch.object(gateway, "_request", return_value=page(gateway.SESSION_LIMIT_ENDPOINT, body)):
            return gateway._Gateway().max_session_seconds()

    def test_valid_limit_is_returned(self):
        self.assertEqual(self.limit("36000"), 36000)

    def test_invalid_limits_are_ignored(self):
        for value in ("0", "-1", '"36000"', "true", "99999999"):
            with self.subTest(value=value):
                self.assertIsNone(self.limit(value))

    def test_optional_session_metadata_failure_does_not_discard_a_valid_sign_in(self):
        with patch.object(gateway, "_request", side_effect=GatewayError("Unexpectedly large metadata page")):
            self.assertIsNone(gateway._Gateway().max_session_seconds())

    def test_optional_metadata_does_not_suppress_a_security_failure(self):
        with patch.object(gateway, "_request", side_effect=gateway.GatewaySecurityError("Unsafe redirect")):
            with self.assertRaises(gateway.GatewaySecurityError):
                gateway._Gateway().max_session_seconds()


class RequestDestinationTests(unittest.TestCase):
    def test_manual_redirect_requests_preserve_http_service_failures(self):
        from unittest.mock import Mock
        for status in (403, 429, 503):
            with self.subTest(status=status):
                response = io.BytesIO(b"Service unavailable")
                response.geturl = lambda: gateway.PORTAL
                response.getcode = lambda: status
                response.headers = {}
                opener = Mock()
                opener.open.return_value = response
                with self.assertRaises(urllib.error.HTTPError) as caught:
                    gateway._request(opener, gateway.PORTAL)
                self.assertEqual(caught.exception.code, status)
                self.assertTrue(caught.exception.closed)
                self.assertTrue(response.closed)

    def test_oversized_authentication_page_is_rejected_with_bounded_read(self):
        from unittest.mock import Mock
        response = io.BytesIO(b"a" * (gateway.MAXIMUM_PAGE_BYTES + 500))
        response.geturl = lambda: gateway.GATEWAY
        response.getcode = lambda: 200
        response.headers = {}
        opener = Mock()
        opener.open.return_value = response
        with self.assertRaisesRegex(GatewayError, "^large-page$"):
            gateway._request(opener, gateway.GATEWAY)

    def test_untrusted_destination_is_rejected_before_the_request(self):
        from unittest.mock import Mock
        for url in ("http://kvpn.kaist.ac.kr/login", "https://other.test/login",
                    "https://kvpn.kaist.ac.kr@other.test/login"):
            with self.subTest(url=url):
                opener = Mock()
                with self.assertRaises(GatewayError):
                    gateway._request(opener, url, {"password": "synthetic"})
                opener.open.assert_not_called()

    def test_redirect_to_another_origin_is_refused(self):
        with self.assertRaises(GatewayError):
            gateway._TrustedRedirects().redirect_request(None, None, 302, "", {}, "https://other.test/")


class CodeRequestReplyTests(unittest.TestCase):
    """KAIST's reply to the code request, from a stand-in portal. Only its redacted shape leaves the worker."""

    def request_code(self, body, status=200):
        portal = gateway._Portal(WELCOME)
        with patch.object(gateway, "_request", return_value=(gateway.PORTAL + "/api/portal", status, {}, body)) as request:
            reply = portal.send_code("user", "sms")
        self.assertEqual(request.call_args.args[2]["cmd"], "AuthPortal.twoAuthSend")
        return reply

    def test_an_accepted_reply_keeps_its_keys_flags_and_short_texts(self):
        """Checks SGN-10."""
        reply = self.request_code('{"result": true, "message": "sent", "count": 1, "rate": 0.5, "data": null}')
        self.assertEqual(reply.event(), {"http_status": 200, "json": True, "length": 74, "shape": {"object": [
            {"key": {"string": "result"}, "value": {"boolean": True}},
            {"key": {"string": "message"}, "value": {"string": "sent"}},
            {"key": {"string": "count"}, "value": {"integer": 1}},
            {"key": {"string": "rate"}, "value": {"number": True}},
            {"key": {"string": "data"}, "value": {"null": True}}]}})

    def test_a_reply_that_is_not_json_keeps_only_its_status_and_length(self):
        """Checks SGN-10."""
        reply = self.request_code("<html><body>synthetic page</body></html>", status=302)
        self.assertEqual(reply.event(), {"http_status": 302, "json": False, "length": 40, "shape": None})

    def test_phone_numbers_codes_and_tokens_keep_only_their_length(self):
        """Checks SGN-10: no phone number, code or token is kept, also as a key or an integer."""
        body = json.dumps({"phone": "010-0000-0000", "otp": "000000", "pin": 100000,
                           "token": "x" * 41, "01000000000": True, "list": ["Sent to 010-0000-0000"]})
        shape = json.dumps(self.request_code(body).event())
        for secret in ("010-0000-0000", "000000", "100000", "x" * 41, "01000000000"):
            self.assertNotIn(secret, shape)
        self.assertIn('{"key": {"string": "phone"}, "value": {"hidden": 13}}', shape)
        self.assertIn('{"key": {"hidden": 11}, "value": {"boolean": true}}', shape)
        self.assertIn('{"key": {"string": "pin"}, "value": {"number": true}}', shape)

    def test_only_an_unambiguous_reply_is_a_refusal(self):
        """Checks SGN-11: an explicit false flag or a present error refuses. Every other reply proceeds."""
        for body, refused in [('{"result": false}', True), ('{"success": false, "message": "synthetic"}', True),
                              ('{"ok": false}', True), ('{"error": "synthetic"}', True), ('{"errorCode": "E01"}', True),
                              ('{"error_code": 7}', True), ('{"result": true}', False), ('{"result": "fail"}', False),
                              ('{"errorCode": 0}', False), ('{"errorCode": "0"}', False), ('{"error": ""}', False),
                              ('{"error": null}', False), ('{"data": {"result": false}}', False), ("[false]", False),
                              ("", False), ("<html>synthetic</html>", False)]:
            with self.subTest(body=body):
                self.assertEqual(self.request_code(body).refused, refused)
                self.assertNotIn("refused", self.request_code(body).event())

    def test_a_large_reply_is_bounded(self):
        """Checks SGN-10: the event stays far below the 16 KiB line the app reads, also for non-ASCII texts."""
        for body in ({"items": list(range(5000)), "more": True},
                     {"메시지%d" % number: "인증번호를 보냈습니다" for number in range(500)}):
            with self.subTest(first=next(iter(body))):
                shape = gateway.redact_reply(body)
                self.assertLess(len(json.dumps(shape)), gateway.REPLY_SHAPE_CHARACTERS + 512)
                self.assertIn("omitted", json.dumps(shape["object"][-1]) + json.dumps(shape["object"][0]))
        deepest = gateway.redact_reply([[[[[[[["synthetic"]]]]]]]])
        for _ in range(6):
            deepest = deepest["array"][0]
        self.assertEqual(deepest, {"omitted": 1})


class StepCodeTests(unittest.TestCase):
    def test_every_raised_step_code_is_in_the_shared_set(self):
        # The app reads GATEWAY_STEPS through WorkerCodeTests, so a code missing from it has no sentence.
        raised = (support.string_literals("kvpn_gateway.py", call="GatewayError")
                  | support.string_literals("auth_worker.py", call="GatewayError"))
        self.assertEqual(raised, set(gateway.GATEWAY_STEPS))

if __name__ == "__main__":
    unittest.main()
