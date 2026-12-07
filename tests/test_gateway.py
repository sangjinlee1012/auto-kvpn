"""Gateway sign-in decisions, with every HTTP request replaced by a canned page."""
import io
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


class StepCodeTests(unittest.TestCase):
    def test_every_raised_step_code_is_in_the_shared_set(self):
        # The app reads GATEWAY_STEPS through WorkerCodeTests, so a code missing from it has no sentence.
        raised = (support.string_literals("kvpn_gateway.py", call="GatewayError")
                  | support.string_literals("auth_worker.py", call="GatewayError"))
        self.assertEqual(raised, set(gateway.GATEWAY_STEPS))

if __name__ == "__main__":
    unittest.main()
