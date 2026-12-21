"""Sign in to the KAIST VPN gateway over HTTPS and obtain a session cookie.

KAIST's VPN is an Ivanti Connect Secure gateway (kvpn.kaist.ac.kr) whose second
factor is handled by a separate AirCUVE "2Auth" portal (kvpnportal.kaist.ac.kr).
A browser sign-in performs the steps below; this module performs the same
requests without a browser and without running any page JavaScript:

  1. GET  gateway /                      Ivanti sign-in page (and login form URL)
  2. GET  portal  /view/redirectVPN      portal session + correlation code
  3. GET  portal  /view/onepassCheck     primes the one-time-code context
     GET  portal  /oauth/authorize       registers the OAuth request to return to
  4. POST portal  /api/portal            asks the portal to send an SMS or email code
  5. POST portal  /j_spring_security_check.do   submits the code
  6. GET  portal  /vpn/<client id>?code  OAuth result page holding the second-factor token
  7. POST gateway login.cgi              ID + password + realm + token -> DSID cookie

The DSID cookie is the gateway session. OpenConnect uses it to build the tunnel
(through the installed helper). The flow follows the requests a browser makes, as the
upstream projects choidjkaist/kvpn and predict-woo/kaist-openconnect documented, so a
change to KAIST's pages can break it. Every unexpected page stops the sign-in with an
error instead of guessing.

Only two hosts are ever contacted: GATEWAY and PORTAL.
"""
from dataclasses import dataclass
from html.parser import HTMLParser
import http.cookiejar
import json
import re
import ssl
import time
import urllib.parse
import urllib.error
import urllib.request

GATEWAY = "https://kvpn.kaist.ac.kr"
PORTAL = "https://kvpnportal.kaist.ac.kr:8443"
# Identifiers of the VPN application registered with the 2Auth portal, taken
# from the gateway's own sign-in script.
PORTAL_CLIENT_ID = "rmwb8juiS8oJ5XVK"
PORTAL_APP_NAME = "vpn2auth"
REALMS = ("KAIST Members", "Visitors", "Graduates")
# KAIST is UTC+9; the gateway's login form sends the offset in minutes.
KAIST_TIMEZONE_OFFSET_MINUTES = "540"
BROWSER_USER_AGENT = ("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 "
                      "(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36")
SESSION_LIMIT_ENDPOINT = GATEWAY + "/api/v1/enduser/landing-page"
REQUEST_TIMEOUT_SECONDS = 30
MAXIMUM_PAGE_BYTES = 1_048_576
REDIRECT_STATUSES = (301, 302, 303, 307, 308)


# The reason codes of GatewayError, one per sign-in step. The app's GatewayStep has the same set, which
# WorkerCodeTests in tests/WorkerCodeTests.swift checks in both directions.
GATEWAY_STEPS = ("notice-ambiguous", "notice-destination", "notice-redirect", "login-form", "login-destination",
                 "confirmation-form", "session-cookie", "portal-code", "verification-response", "oauth-status", "oauth-token",
                 "large-page", "cancelled")


class GatewayError(Exception):
    """The sign-in stopped. The message is a fixed reason code from GATEWAY_STEPS naming the step, never a
    sentence or page content. The app owns every sentence (macos/App/Problem.swift, GatewayStep)."""


class AccountRejected(GatewayError):
    """The service explicitly rejected the account sign-in, not merely an unexpected page. Reason: rejected."""


class VerificationRejected(GatewayError):
    """The one-time code was rejected or absent. This says nothing about the saved password. Reason: missing."""


class GatewaySecurityError(GatewayError):
    """A response would cross the trusted authentication boundary. Reasons: redirect, destination."""


class ExistingSessionError(GatewayError):
    """The account already has a gateway session and it was not replaced. Reasons: kept (replacement not
    allowed), not-accepted (the gateway refused it), cancelled (the app closed the confirmation)."""


class CodeRequestRefused(GatewayError):
    """KAIST's reply to the code request says unambiguously that it sends no code (CodeRequestReply.refused)."""

    def __init__(self):
        super().__init__("code-refused")


# How much of KAIST's reply to a code request is kept. The reply is kept so that a text that never came can
# be traced to what KAIST answered, but KAIST's replies are not documented and may hold the phone number, the
# email address, the code or a token, which never leave the worker. So only the reply's shape is kept: key
# names, booleans, nulls, integers of at most three digits, and strings short enough, without a run of digits
# long enough to be one of those and without an at sign. A longer string, or one with such a run or sign, keeps
# only its length. A key is a string too, because a reply could be keyed by a phone number.
REPLY_TEXT_CHARACTERS = 40
REPLY_DIGIT_RUN = re.compile(r"[0-9]{4}")
# The shape's length as the worker prints it, in characters, and its nesting depth, so that the event stays
# far below the 16 KiB the app reads per line. Printed JSON escapes each non-ASCII character as six characters,
# so a count of values alone would not bound it.
REPLY_SHAPE_CHARACTERS = 4096
REPLY_SHAPE_DEPTH = 6
# What KAIST answers when it sends no code has not been observed, so only these unambiguous signs count as a
# refusal: one of the flags with the value false, or one of the error keys with a value.
REFUSAL_FLAGS = ("result", "success", "ok")
REFUSAL_ERRORS = ("error", "errorCode", "error_code")


@dataclass(frozen=True)
class CodeRequestReply:
    """KAIST's reply to a code request (step 4), redacted. The body itself is never kept or logged.

    http_status is below 400, because _request raises on an HTTP error. length is the body's length in
    characters. shape is the redacted body (redact_reply) when it parsed as JSON, else None. refused says
    whether the body is an unambiguous refusal, read from the body before redaction.
    """
    http_status: int
    json: bool
    length: int
    shape: object
    refused: bool

    @classmethod
    def read(cls, status, body):
        try:
            value = json.loads(body)
        except ValueError:
            return cls(status, False, len(body), None, False)
        return cls(status, True, len(body), redact_reply(value), _refuses(value))

    def event(self):
        """The reply as the worker reports it to the app. A refusal is reported by the error that follows."""
        return {"http_status": self.http_status, "json": self.json, "length": self.length, "shape": self.shape}


def _refuses(value):
    if not isinstance(value, dict):
        return False
    if any(value.get(key) is False for key in REFUSAL_FLAGS):
        return True
    # An empty value is no error, and neither is zero, which many services send as the code of success.
    return any(value.get(key) not in (None, "", [], {}, False, 0, "0") for key in REFUSAL_ERRORS)


def _redact_text(string):
    """A text as {"string": s}, or {"hidden": length} when it could hold a phone number, an email address, a
    code or a token."""
    if len(string) <= REPLY_TEXT_CHARACTERS and not REPLY_DIGIT_RUN.search(string) and "@" not in string:
        return {"string": string}
    return {"hidden": len(string)}


def redact_reply(value):
    """The shape of a parsed JSON reply, as tagged values the app decodes (ReplyShape in the app):
    {"object": [{"key": text, "value": shape}]}, {"array": [shape]}, {"boolean": b}, {"null": true},
    {"integer": n} for at most three digits, {"number": true} for another number, whose value is not kept,
    a text, and {"omitted": n} for n values past the limits, which in an object is a field without a key.
    A text, also a key, is {"string": s} or {"hidden": length}. Values past REPLY_SHAPE_CHARACTERS are omitted,
    so the printed shape exceeds it by at most one value.
    """
    budget = [REPLY_SHAPE_CHARACTERS]

    def spend(node):
        # The node as printed, and the ", " that separates it from the next.
        budget[0] -= len(json.dumps(node)) + 2
        return node

    def text(string):
        return spend(_redact_text(string))

    def shape(item, depth):
        if not isinstance(item, (dict, list)):
            return leaf(item)
        # The container's own brackets and kind name, about 16 characters.
        budget[0] -= 16
        if depth >= REPLY_SHAPE_DEPTH:
            return {"omitted": 1}
        if isinstance(item, dict):
            fields = []
            for key, child in item.items():
                if budget[0] <= 0:
                    fields.append({"value": {"omitted": len(item) - len(fields)}})
                    break
                # The field's own "key" and "value" names, about 24 characters.
                budget[0] -= 24
                fields.append({"key": text(key), "value": shape(child, depth + 1)})
            return {"object": fields}
        if isinstance(item, list):
            values = []
            for child in item:
                if budget[0] <= 0:
                    values.append({"omitted": len(item) - len(values)})
                    break
                values.append(shape(child, depth + 1))
            return {"array": values}

    def leaf(item):
        if isinstance(item, bool):
            return spend({"boolean": item})
        if item is None:
            return spend({"null": True})
        # An integer of four or more digits could be a code or a phone number, as a string could.
        if isinstance(item, int) and -1000 < item < 1000:
            return spend({"integer": item})
        if isinstance(item, (int, float)):
            return spend({"number": True})
        return text(item)

    return shape(value, 0)


@dataclass(frozen=True)
class Account:
    """The KAIST account of one sign-in. The password lives only in this worker's memory."""
    username: str
    password: str
    realm: str


@dataclass(frozen=True)
class GatewaySession:
    """Result of a successful sign-in.

    dsid is a secret: it is only ever passed to OpenConnect through a pipe.
    max_session_seconds is the gateway's reported maximum session length
    (about 10 hours at KAIST), or None when the gateway did not report it.
    """
    dsid: str
    authenticated_at: float
    max_session_seconds: int | None


# --------------------------------------------------------------------------
# HTTP helpers
# --------------------------------------------------------------------------
def _trusted_url(url):
    parts = urllib.parse.urlsplit(url)
    return (parts.scheme == "https" and parts.username is None and parts.password is None
            and any(_same_origin(url, origin) for origin in (GATEWAY, PORTAL)))


class _TrustedRedirects(urllib.request.HTTPRedirectHandler):
    """Never forward authentication outside the two HTTPS service origins."""

    def redirect_request(self, request, response, code, message, headers, new_url):
        if not _trusted_url(new_url):
            raise GatewaySecurityError("redirect")
        return super().redirect_request(request, response, code, message, headers, new_url)


class _ReturnRedirects(urllib.request.HTTPErrorProcessor):
    """Return 3xx/4xx responses unchanged so a redirect chain can be walked by hand."""

    def http_response(self, request, response):
        return response

    https_response = http_response


def _opener(cookies, follow_redirects=True):
    handlers = [_TrustedRedirects(), urllib.request.HTTPCookieProcessor(cookies),
                urllib.request.HTTPSHandler(context=ssl.create_default_context())]
    if not follow_redirects:
        handlers.append(_ReturnRedirects)
    opener = urllib.request.build_opener(*handlers)
    opener.addheaders = [("User-Agent", BROWSER_USER_AGENT)]
    return opener


def _request(opener, url, form=None, referer=None, headers=()):
    """Send one GET (form is None) or form POST; return (final URL, status, headers, body)."""
    if not _trusted_url(url):
        raise GatewaySecurityError("destination")
    body = urllib.parse.urlencode(form).encode() if form is not None else None
    request = urllib.request.Request(url, data=body)
    if form is not None:
        request.add_header("Content-Type", "application/x-www-form-urlencoded")
    if referer:
        request.add_header("Referer", referer)
    for name, value in headers:
        request.add_header(name, value)
    try:
        with opener.open(request, timeout=REQUEST_TIMEOUT_SECONDS) as response:
            status = response.getcode()
            # Manual redirect traversal must retain HTTP failure classification too.
            if status >= 400:
                raise urllib.error.HTTPError(response.geturl(), status, "Authentication service error", response.headers, None)
            data = response.read(MAXIMUM_PAGE_BYTES + 1)
            if len(data) > MAXIMUM_PAGE_BYTES:
                raise GatewayError("large-page")
            return response.geturl(), status, response.headers, data.decode("utf-8", "replace")
    except urllib.error.HTTPError as error:
        # HTTPError also owns a response stream. Only its status is used by callers.
        error.close()
        raise


def _same_origin(url, origin):
    return urllib.parse.urlsplit(url)[:2] == urllib.parse.urlsplit(origin)[:2]


def _cookie(cookies, name):
    return next((cookie.value for cookie in cookies if cookie.name == name), None)


class _FormReader(HTMLParser):
    """Collect each form's name, action, method and hidden, submit and checkbox inputs (no JavaScript).

    Of several checkboxes with one name, `checkbox` keeps the first. `inputs` lists every input's type and name
    in page order.
    """

    def __init__(self):
        super().__init__()
        self.forms = []
        self._current = None

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if tag == "form":
            self._current = {"name": attrs.get("name"),
                             "action": attrs.get("action") or "",
                             "method": (attrs.get("method") or "get").lower(),
                             "hidden": {}, "submit": {}, "checkbox": {}, "inputs": []}
            self.forms.append(self._current)
        elif tag == "input" and self._current is not None and "disabled" not in attrs:
            kind = (attrs.get("type") or "text").lower()
            name = attrs.get("name")
            if name:
                self._current["inputs"].append((kind, name))
            if name and kind in ("hidden", "submit"):
                self._current[kind][name] = attrs.get("value") or ""
            elif name and kind == "checkbox":
                # A browser sends "on" for a selected checkbox without a value.
                self._current["checkbox"].setdefault(name, attrs.get("value", "on") or "")

    def handle_endtag(self, tag):
        if tag == "form":
            self._current = None


def _read_forms(html):
    reader = _FormReader()
    reader.feed(html)
    return reader.forms


# Ivanti's page for an account that already has a session: the form's name and its continue button, as
# OpenConnect's auth-juniper.c knows them. KAIST's own page has not been observed.
CONFIRMATION_FORM = "frmConfirmation"
CONTINUE_BUTTON = "btnContinue"
# Enough for the form's own fields and several listed sessions. The count bounds the worker's event.
REPORTED_FIELDS = 40


def _confirmation_form(page_url, body):
    """The form that replaces the other session. A page without one stops the sign-in before consent is asked."""
    form = next((form for form in _read_forms(body) if form["name"] == CONFIRMATION_FORM), None)
    if (form is None or CONTINUE_BUTTON not in form["submit"] or form["method"] != "post"
            or not _same_origin(urllib.parse.urljoin(page_url, form["action"]), GATEWAY)):
        raise GatewayError("confirmation-form")
    return form


def form_fields(form):
    """Each input's type and name, never its value, which can be a session identifier. Both are redacted like a
    text of KAIST's reply to a code request."""
    return [{"type": _redact_text(kind), "name": _redact_text(name)} for kind, name in form["inputs"][:REPORTED_FIELDS]]


# --------------------------------------------------------------------------
# Ivanti gateway: steps 1 and 7
# --------------------------------------------------------------------------
class _Gateway:
    def __init__(self):
        self.cookies = http.cookiejar.CookieJar()
        self.opener = _opener(self.cookies)
        self.welcome_url = None
        self.login_url = None

    def open_sign_in_page(self):
        """Step 1. Return the sign-in page URL, which the portal needs as its 'parent'."""
        url, _, _, html = _request(self.opener, GATEWAY + "/")
        # The gateway sometimes shows a notice page with a "Proceed" button before
        # the login form. Accept exactly one such notice, and only if its form
        # posts back to the gateway's own welcome page.
        notices = [form for form in _read_forms(html) if "sn-preauth-proceed" in form["submit"]]
        if len(notices) > 1:
            raise GatewayError("notice-ambiguous")
        if notices:
            notice = notices[0]
            action = urllib.parse.urljoin(url, notice["action"])
            if (notice["method"] != "post" or not _same_origin(action, GATEWAY)
                    or not re.fullmatch(r"/dana-na/auth/(?:url_[^/]+/)?welcome\.cgi",
                                        urllib.parse.urlsplit(action).path)):
                raise GatewayError("notice-destination")
            form = dict(notice["hidden"])
            form["sn-preauth-proceed"] = notice["submit"]["sn-preauth-proceed"]
            url, _, _, html = _request(self.opener, action, form, referer=url)
            if not _same_origin(url, GATEWAY):
                raise GatewayError("notice-redirect")
        match = (re.search(r'action=["\']([^"\']*login\.cgi)["\']', html, re.I)
                 or re.search(r'(/dana-na/auth/url_[^/"\']+/login\.cgi)', html))
        if not match:
            raise GatewayError("login-form")
        self.welcome_url = url
        self.login_url = urllib.parse.urljoin(url, match.group(1))
        if not _same_origin(self.login_url, GATEWAY):
            raise GatewayError("login-destination")
        return self.welcome_url

    def submit_login(self, account, second_factor_token, allow_replacement):
        """Step 7. Submit both factors and return the DSID cookie."""
        url, _, _, body = _request(self.opener, self.login_url, {
            "tz_offset": KAIST_TIMEZONE_OFFSET_MINUTES,
            "username": account.username,
            "password": account.password,
            "realm": account.realm,
            "password#2": second_factor_token,
        }, referer=self.welcome_url)
        if "p=failed" in url or "p=locked" in url:
            raise AccountRejected("rejected")
        if self._is_existing_session_page(url, body):
            # The account already has a live session (another device, or an old
            # tunnel). Continuing replaces it, which disconnects that session.
            form = _confirmation_form(url, body)
            if not allow_replacement(form_fields(form)):
                raise ExistingSessionError("kept")
            url, body = self._confirm_replacement(url, form)
            if self._is_existing_session_page(url, body):
                raise ExistingSessionError("not-accepted")
        dsid = _cookie(self.cookies, "DSID")
        if not dsid:
            raise GatewayError("session-cookie")
        return dsid

    @staticmethod
    def _is_existing_session_page(url, body):
        return ("p=user-confirm" in url
                or any(form["name"] == CONFIRMATION_FORM for form in _read_forms(body)))

    def _confirm_replacement(self, page_url, form):
        """Press the confirmation page's continue button, as a browser would with the first listed session selected.

        The page can list the open sessions as checkboxes that share one name. Continuing without a selected one
        replaces nothing, so the first of each name is sent, as OpenConnect's auth-juniper.c does.
        """
        fields = {**form["checkbox"], **form["hidden"], CONTINUE_BUTTON: form["submit"][CONTINUE_BUTTON]}
        url, _, _, body = _request(self.opener, urllib.parse.urljoin(page_url, form["action"]), fields, referer=page_url)
        return url, body

    def max_session_seconds(self):
        """Ask the gateway for its maximum session length; None if unavailable."""
        try:
            url, _, _, body = _request(self.opener, SESSION_LIMIT_ENDPOINT)
            if url != SESSION_LIMIT_ENDPOINT:
                return None
            limit = json.loads(body).get("DSmaxTimeout")
        except GatewaySecurityError:
            raise
        except (OSError, ValueError, AttributeError, GatewayError):
            return None
        if type(limit) is not int or not 0 < limit <= 366 * 86400:
            return None
        return limit


# --------------------------------------------------------------------------
# AirCUVE 2Auth portal: steps 2 to 6
# --------------------------------------------------------------------------
class _Portal:
    def __init__(self, sign_in_page_url):
        self.cookies = http.cookiejar.CookieJar()
        self.opener = _opener(self.cookies)
        self.manual_redirects = _opener(self.cookies, follow_redirects=False)
        self.parent = sign_in_page_url

    def open_session(self, username):
        """Steps 2-3: create the portal session and its one-time-code context."""
        redirect_url = PORTAL + "/view/redirectVPN?" + urllib.parse.urlencode({
            "user_name": username,
            "time": int(time.time() * 1000),
            "parent": self.parent,
            "client_id": PORTAL_CLIENT_ID,
            "app_name": PORTAL_APP_NAME,
        })
        _, _, _, html = _request(self.opener, redirect_url, referer=self.parent)
        match = re.search(r'name=["\']code["\'][^>]*value=[\'"]([^\'"]+)[\'"]', html)
        if not match:
            raise GatewayError("portal-code")
        check_url = PORTAL + "/view/onepassCheck?" + urllib.parse.urlencode({
            "user_name": username, "code": match.group(1), "parent": self.parent,
        })
        _request(self.opener, check_url, referer=redirect_url)
        # Registering the OAuth request first makes the portal return to the
        # OAuth flow (step 6) after the code is accepted, instead of its home page.
        authorize_url = PORTAL + "/oauth/authorize?" + urllib.parse.urlencode({
            "client_id": PORTAL_CLIENT_ID,
            "redirect_uri": PORTAL + "/vpn/" + PORTAL_CLIENT_ID,
            "response_type": "code",
            "scope": "qr",
            "app_name": PORTAL_APP_NAME,
            "user_name": username,
            "parent": self.parent,
        })
        _request(self.opener, authorize_url, referer=check_url)

    def send_code(self, username, delivery):
        """Step 4: ask the portal to send a one-time code; delivery is 'sms' or 'email'. Returns KAIST's reply,
        redacted (CodeRequestReply)."""
        _, status, _, body = _request(self.opener, PORTAL + "/api/portal", {
            "cmd": "AuthPortal.twoAuthSend",
            "send_type": delivery,
            "user_name": username,
        }, referer=self.parent)
        return CodeRequestReply.read(status, body)

    def submit_code(self, username, code):
        """Steps 5-6: submit the code, follow the OAuth redirects, return the second-factor token."""
        main_menu = PORTAL + "/view/mainMenu"
        frame_headers = (("Sec-Fetch-Dest", "iframe"), ("Sec-Fetch-Mode", "navigate"),
                         ("Sec-Fetch-Site", "same-origin"))
        _, status, headers, _ = _request(self.manual_redirects, PORTAL + "/j_spring_security_check.do", {
            "j_username": username,
            "j_password": code,
            "otp_flag": "1",
        }, referer=main_menu, headers=frame_headers)
        if status not in REDIRECT_STATUSES:
            raise GatewayError("verification-response")
        location = urllib.parse.urljoin(PORTAL + "/", headers.get("Location"))
        body = ""
        for _ in range(6):
            _, status, headers, body = _request(self.manual_redirects, location,
                                                referer=main_menu, headers=frame_headers)
            if status not in REDIRECT_STATUSES:
                break
            location = urllib.parse.urljoin(location, headers.get("Location"))
        if status != 200:
            raise GatewayError("oauth-status")
        match = re.search(r'var\s+message\s*=\s*["\']([^"\']+)["\']', body)
        if not match:
            raise GatewayError("oauth-token")
        return match.group(1)


# --------------------------------------------------------------------------
# The complete sign-in
# --------------------------------------------------------------------------
def sign_in(account, obtain_code, allow_replacement):
    """Run steps 1-7 and return a GatewaySession.

    obtain_code(send) must call send('sms') or send('email') exactly once and
    return the six-digit code that then arrives; it may first record what it
    needs to recognise a fresh message (see kvpn_sms). send returns KAIST's
    reply to the request as a CodeRequestReply.
    allow_replacement(fields) is asked only if another session of the account is
    active, and returns True to replace it. fields is the confirmation form's
    redacted fields (form_fields).
    """
    gateway = _Gateway()
    portal = _Portal(gateway.open_sign_in_page())
    portal.open_session(account.username)
    code = obtain_code(lambda delivery: portal.send_code(account.username, delivery))
    if not code:
        raise VerificationRejected("missing")
    token = portal.submit_code(account.username, code)
    dsid = gateway.submit_login(account, token, allow_replacement)
    authenticated_at = time.time()
    return GatewaySession(dsid, authenticated_at, gateway.max_session_seconds())
