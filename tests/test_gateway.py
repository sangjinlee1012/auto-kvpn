"""Gateway sign-in decisions, with every HTTP request replaced by a canned page."""
import io
import json
import unittest
import urllib.error
from unittest.mock import Mock, patch

import support
import kvpn_gateway as gateway
from kvpn_gateway import Account, ExistingSessionError, GatewayError

WELCOME = gateway.GATEWAY + "/dana-na/auth/url_test/welcome.cgi"
LOGIN_FORM = '<form action="login.cgi" method="POST"></form>'
NOTICE = '''<form action="welcome.cgi" method="POST">
<input type="hidden" name="state" value="synthetic&amp;value">
<input type="submit" name="sn-preauth-proceed" value="Proceed">
<input type="submit" name="sn-preauth-decline" value="Decline"></form>'''
# Stand-ins for Ivanti's page about another session, built from what OpenConnect's parser accepts. KAIST's own
# page has not been observed, so these show how a form is answered, not that KAIST accepts the answer.
CONFIRM_URL = gateway.GATEWAY + "/dana-na/auth/url_test/welcome.cgi?p=user-confirm"
CONFIRM_LISTED = '''<form name="frmConfirmation" action="/dana-na/auth/url_form/login.cgi" method="POST"><table>
<tr><td><input type="checkbox" name="postfixSID" value="SECRET-first"></td></tr>
<tr><td><input type="checkbox" name="postfixSID" value="SECRET-second"></td></tr></table>
<input type="submit" name="btnContinue" value="Continue">
<input type="submit" name="btnCancel" value="Cancel">
<input type="hidden" name="FormDataStr" value="SECRET&amp;state"></form>'''
CONFIRM_PLAIN = '''<form name="frmConfirmation" action="login.cgi" method="POST">
<input type="submit" name="btnContinue" value="Continue the session">
<input type="hidden" name="FormDataStr" value="state"></form>'''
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

    def answer(self, *pages, allow=True, cookie="synthetic-dsid"):
        """Submit the login against these pages in turn. Returns the session, each POST and the reported fields."""
        session = self.gateway_at_login()
        reported = []
        self.posts = []
        replies = iter(pages)

        def request(opener, url, form=None, referer=None, headers=()):
            self.posts.append((url, form))
            return page(*next(replies))

        def allow_replacement(fields):
            reported.append(fields)
            return allow

        with patch.object(gateway, "_request", side_effect=request), \
             patch.object(gateway, "_cookie", return_value=cookie):
            result = session.submit_login(ACCOUNT, "token", allow_replacement)
        return result, self.posts, reported

    def test_other_session_is_kept_when_replacement_is_refused(self):
        with self.assertRaisesRegex(ExistingSessionError, "^kept$"):
            self.answer((CONFIRM_URL, CONFIRM_LISTED), allow=False)
        self.assertEqual(len(self.posts), 1)

    def test_replacement_selects_the_first_listed_session_and_posts_to_the_forms_address(self):
        result, posts, reported = self.answer((CONFIRM_URL, CONFIRM_LISTED), (gateway.GATEWAY + "/home", ""))
        self.assertEqual(result, "synthetic-dsid")
        self.assertEqual(posts[1:], [(gateway.GATEWAY + "/dana-na/auth/url_form/login.cgi", {
            "postfixSID": "SECRET-first", "FormDataStr": "SECRET&state", "btnContinue": "Continue"})])
        # The values can be session identifiers, so only types and names are reported.
        self.assertNotIn("SECRET", json.dumps(reported))
        self.assertEqual([(field["type"]["string"], field["name"]["string"]) for field in reported[0]],
                         [("checkbox", "postfixSID"), ("checkbox", "postfixSID"), ("submit", "btnContinue"),
                          ("submit", "btnCancel"), ("hidden", "FormDataStr")])

    def test_replacement_without_listed_sessions_sends_the_hidden_fields_and_the_button(self):
        _, posts, _ = self.answer((CONFIRM_URL, CONFIRM_PLAIN), (gateway.GATEWAY + "/home", ""))
        self.assertEqual(posts[1:], [(gateway.GATEWAY + "/dana-na/auth/url_test/login.cgi",
                                      {"FormDataStr": "state", "btnContinue": "Continue the session"})])

    def test_rejected_replacement_is_not_retried(self):
        with self.assertRaisesRegex(ExistingSessionError, "^not-accepted$"):
            self.answer((CONFIRM_URL, CONFIRM_LISTED), (CONFIRM_URL, CONFIRM_LISTED))
        self.assertEqual(len(self.posts), 2)

    def test_a_confirmation_page_it_cannot_answer_stops_before_consent(self):
        for body in ("", CONFIRM_PLAIN.replace("btnContinue", "btnOther"), CONFIRM_PLAIN.replace("POST", "GET"),
                     CONFIRM_PLAIN.replace('action="login.cgi"', 'action="https://other.test/login.cgi"')):
            with self.subTest(body=body):
                asked = Mock(return_value=True)
                session = self.gateway_at_login()
                with patch.object(gateway, "_request", return_value=page(CONFIRM_URL, body)) as request:
                    with self.assertRaisesRegex(GatewayError, "^confirmation-form$"):
                        session.submit_login(ACCOUNT, "token", asked)
                asked.assert_not_called()
                self.assertEqual(request.call_count, 1)

    def test_reported_fields_are_redacted_and_bounded(self):
        inputs = '<input type="hidden" name="id20261212" value="x">' * 100
        form = gateway._read_forms("<form>" + inputs + "</form>")[0]
        fields = gateway.form_fields(form)
        self.assertEqual(len(fields), gateway.REPORTED_FIELDS)
        self.assertEqual(fields[0], {"type": {"string": "hidden"}, "name": {"hidden": 10}})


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
        with patch.object(gateway, "_request", side_effect=GatewayError("large-page")):
            self.assertIsNone(gateway._Gateway().max_session_seconds())

    def test_optional_metadata_does_not_suppress_a_security_failure(self):
        with patch.object(gateway, "_request", side_effect=gateway.GatewaySecurityError("redirect")):
            with self.assertRaises(gateway.GatewaySecurityError):
                gateway._Gateway().max_session_seconds()


class RequestDestinationTests(unittest.TestCase):
    def test_manual_redirect_requests_preserve_http_service_failures(self):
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
        response = io.BytesIO(b"a" * (gateway.MAXIMUM_PAGE_BYTES + 500))
        response.geturl = lambda: gateway.GATEWAY
        response.getcode = lambda: 200
        response.headers = {}
        opener = Mock()
        opener.open.return_value = response
        with self.assertRaisesRegex(GatewayError, "^large-page$"):
            gateway._request(opener, gateway.GATEWAY)

    def test_untrusted_destination_is_rejected_before_the_request(self):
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
        reply = self.request_code('{"result": true, "message": "sent", "count": 1, "rate": 0.5, "data": null}')
        self.assertEqual(reply.event(), {"http_status": 200, "json": True, "length": 74, "shape": {"object": [
            {"key": {"string": "result"}, "value": {"boolean": True}},
            {"key": {"string": "message"}, "value": {"string": "sent"}},
            {"key": {"string": "count"}, "value": {"integer": 1}},
            {"key": {"string": "rate"}, "value": {"number": True}},
            {"key": {"string": "data"}, "value": {"null": True}}]}})

    def test_a_reply_that_is_not_json_keeps_only_its_status_and_length(self):
        reply = self.request_code("<html><body>synthetic page</body></html>", status=302)
        self.assertEqual(reply.event(), {"http_status": 302, "json": False, "length": 40, "shape": None})

    def test_phone_numbers_codes_and_tokens_keep_only_their_length(self):
        """No phone number, code or token is kept, also as a key or an integer."""
        body = json.dumps({"phone": "010-0000-0000", "otp": "000000", "pin": 100000,
                           "token": "x" * 41, "01000000000": True, "list": ["Sent to 010-0000-0000"]})
        shape = json.dumps(self.request_code(body).event())
        for secret in ("010-0000-0000", "000000", "100000", "x" * 41, "01000000000"):
            self.assertNotIn(secret, shape)
        self.assertIn('{"key": {"string": "phone"}, "value": {"hidden": 13}}', shape)
        self.assertIn('{"key": {"hidden": 11}, "value": {"boolean": true}}', shape)
        self.assertIn('{"key": {"string": "pin"}, "value": {"number": true}}', shape)

    def test_an_email_address_keeps_only_its_length(self):
        """The reply to a request for an email code may name the recipient, also masked or as a key."""
        body = json.dumps({"email": "ab***@example.invalid", "c@example.invalid": True})
        shape = json.dumps(self.request_code(body).event())
        self.assertNotIn("example.invalid", shape)
        self.assertIn('{"key": {"string": "email"}, "value": {"hidden": 21}}', shape)

    def test_only_an_unambiguous_reply_is_a_refusal(self):
        """An explicit false flag or a present error refuses. Every other reply proceeds."""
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
        """The event stays far below the 16 KiB line the app reads, also for non-ASCII texts."""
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
