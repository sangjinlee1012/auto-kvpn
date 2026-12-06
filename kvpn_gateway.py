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
(through the installed helper). The flow was reverse-engineered from the live service by the
upstream projects, so a change to KAIST's pages can break it; every unexpected
page stops the sign-in with an error instead of guessing.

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


class GatewayError(Exception):
    """The sign-in stopped; the message says at which step and why."""


class AccountRejected(GatewayError):
    """The service explicitly rejected the account sign-in, not merely an unexpected page."""


class VerificationRejected(GatewayError):
    """The one-time code was rejected. This says nothing about the saved password."""


class GatewaySecurityError(GatewayError):
    """A response would cross the trusted authentication boundary."""


class ExistingSessionError(GatewayError):
    """The account already has a gateway session and replacing it was not allowed."""


@dataclass(frozen=True)
class Account:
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
            raise GatewaySecurityError("Unexpected authentication redirect destination. Sign-in was stopped safely.")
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
        raise GatewaySecurityError("Unexpected authentication request destination. Sign-in was stopped safely.")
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
                raise GatewayError("The sign-in service returned an unexpectedly large page. Sign-in was stopped.")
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
    """Collect each form's action, method and hidden/submit inputs (no JavaScript)."""

    def __init__(self):
        super().__init__()
        self.forms = []
        self._current = None

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if tag == "form":
            self._current = {"action": attrs.get("action", ""),
                             "method": attrs.get("method", "get").lower(),
                             "hidden": {}, "submit": {}}
            self.forms.append(self._current)
        elif tag == "input" and self._current is not None and "disabled" not in attrs:
            kind = attrs.get("type", "").lower()
            name = attrs.get("name")
            if name and kind in ("hidden", "submit"):
                self._current[kind][name] = attrs.get("value", "")

    def handle_endtag(self, tag):
        if tag == "form":
            self._current = None


def _read_forms(html):
    reader = _FormReader()
    reader.feed(html)
    return reader.forms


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
            raise GatewayError("Ambiguous gateway notice page; stopped before sign-in.")
        if notices:
            notice = notices[0]
            action = urllib.parse.urljoin(url, notice["action"])
            if (notice["method"] != "post" or not _same_origin(action, GATEWAY)
                    or not re.fullmatch(r"/dana-na/auth/(?:url_[^/]+/)?welcome\.cgi",
                                        urllib.parse.urlsplit(action).path)):
                raise GatewayError("Unexpected gateway notice destination; stopped before sign-in.")
            form = dict(notice["hidden"])
            form["sn-preauth-proceed"] = notice["submit"]["sn-preauth-proceed"]
            url, _, _, html = _request(self.opener, action, form, referer=url)
            if not _same_origin(url, GATEWAY):
                raise GatewayError("Unexpected redirect after the gateway notice; stopped before sign-in.")
        match = (re.search(r'action=["\']([^"\']*login\.cgi)["\']', html, re.I)
                 or re.search(r'(/dana-na/auth/url_[^/"\']+/login\.cgi)', html))
        if not match:
            raise GatewayError("The gateway did not show a login form (maintenance, a notice, or a "
                               "changed page). No code was requested.")
        self.welcome_url = url
        self.login_url = urllib.parse.urljoin(url, match.group(1))
        if not _same_origin(self.login_url, GATEWAY):
            raise GatewayError("Unexpected login form destination; stopped before sign-in.")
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
            raise AccountRejected("The gateway rejected the login: wrong password, a locked account, "
                               "or the sign-in took too long.")
        if self._is_existing_session_page(url, body):
            # The account already has a live session (another device, or an old
            # tunnel). Continuing replaces it, which disconnects that session.
            if not allow_replacement():
                raise ExistingSessionError("Another session of this account is active; it was kept "
                                           "and this sign-in was cancelled.")
            url, body = self._confirm_replacement(url, body)
            if self._is_existing_session_page(url, body):
                raise ExistingSessionError("The gateway did not accept replacing the other session.")
        dsid = _cookie(self.cookies, "DSID")
        if not dsid:
            raise GatewayError("The login did not return a session cookie. The sign-in page may have changed.")
        return dsid

    @staticmethod
    def _is_existing_session_page(url, body):
        return "p=user-confirm" in url or 'name="frmConfirmation"' in body

    def _confirm_replacement(self, page_url, body):
        """Press 'Continue the session' on the confirmation page, as a browser would."""
        form = {}
        button = ("btnContinue", "Continue the session")
        for tag in re.findall(r"<input\b[^>]*>", body, re.I):
            name = re.search(r'name=["\']([^"\']+)["\']', tag, re.I)
            value = re.search(r'value=["\']([^"\']*)["\']', tag, re.I)
            kind = re.search(r'type=["\']([^"\']+)["\']', tag, re.I)
            if not name:
                continue
            kind = kind.group(1).lower() if kind else "text"
            if kind == "hidden":
                form[name.group(1)] = value.group(1) if value else ""
            elif kind == "submit" and name.group(1).lower() == "btncontinue":
                button = (name.group(1), value.group(1) if value else "Continue")
        form[button[0]] = button[1]
        url, _, _, body = _request(self.opener, self.login_url, form, referer=page_url)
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
            raise GatewayError("The 2-factor portal returned no correlation code "
                               "(is this KAIST ID registered for 2-factor sign-in?).")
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
        """Step 4: ask the portal to send a one-time code; delivery is 'sms' or 'email'."""
        _request(self.opener, PORTAL + "/api/portal", {
            "cmd": "AuthPortal.twoAuthSend",
            "send_type": delivery,
            "user_name": username,
        }, referer=self.parent)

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
            raise GatewayError("The verification service did not return the expected sign-in response.")
        location = urllib.parse.urljoin(PORTAL + "/", headers.get("Location"))
        body = ""
        for _ in range(6):
            _, status, headers, body = _request(self.manual_redirects, location,
                                                referer=main_menu, headers=frame_headers)
            if status not in REDIRECT_STATUSES:
                break
            location = urllib.parse.urljoin(location, headers.get("Location"))
        if status != 200:
            raise GatewayError("The OAuth result page returned HTTP %s." % status)
        match = re.search(r'var\s+message\s*=\s*["\']([^"\']+)["\']', body)
        if not match:
            raise GatewayError("The code was accepted, but the OAuth page held no second-factor token.")
        return match.group(1)


# --------------------------------------------------------------------------
# The complete sign-in
# --------------------------------------------------------------------------
def sign_in(account, obtain_code, allow_replacement):
    """Run steps 1-7 and return a GatewaySession.

    obtain_code(send) must call send('sms') or send('email') exactly once and
    return the six-digit code that then arrives; it may first record what it
    needs to recognise a fresh message (see kvpn_sms).
    allow_replacement() is asked only if another session of the account is
    active, and returns True to replace it.
    """
    gateway = _Gateway()
    portal = _Portal(gateway.open_sign_in_page())
    portal.open_session(account.username)
    code = obtain_code(lambda delivery: portal.send_code(account.username, delivery))
    if not code:
        raise VerificationRejected("No verification code was entered. Choose Retry Now to request a new code.")
    token = portal.submit_code(account.username, code)
    dsid = gateway.submit_login(account, token, allow_replacement)
    authenticated_at = time.time()
    return GatewaySession(dsid, authenticated_at, gateway.max_session_seconds())
