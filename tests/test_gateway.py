"""Gateway sign-in decisions, with every HTTP request replaced by a canned page."""
import unittest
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
            with self.assertRaisesRegex(GatewayError, "No code was requested"):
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
                    with self.assertRaisesRegex(GatewayError, "destination"):
                        gateway._Gateway().open_sign_in_page()
                self.assertEqual(request.call_count, 1)

    def test_cross_origin_login_form_is_rejected(self):
        with patch.object(gateway, "_request", return_value=page(WELCOME, '<form action="https://other.test/login.cgi">')):
            with self.assertRaisesRegex(GatewayError, "login form destination"):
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
            with self.assertRaisesRegex(ExistingSessionError, "did not accept"):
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


class RequestDestinationTests(unittest.TestCase):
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


if __name__ == "__main__":
    unittest.main()
