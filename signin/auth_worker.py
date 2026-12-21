"""One unprivileged sign-in. Secrets travel only over inherited private pipes."""
import json
from pathlib import Path
import select
import ssl
import sys
import time
import urllib.error

sys.path.insert(0, str(Path(__file__).resolve().parent))
from kvpn_gateway import (Account, AccountRejected, CodeRequestRefused, ExistingSessionError, GatewayError,
                          GatewaySecurityError, REALMS, VerificationRejected, sign_in)
from kvpn_sms import SMSReader, SMSError

# The kinds of the worker's error event. The app's WorkerErrorKind has the same set, which WorkerCodeTests
# in tests/WorkerCodeTests.swift checks in both directions.
ERROR_KINDS = ("replacement-expired", "session", "code", "code-refused", "account", "verification", "security",
               "protocol", "network", "unexpected")

# Causes that can clear while a code is pending, so Messages is tried again at each tick: the person can fix
# `permission` and `no-messages`, and a `database` query over its time budget, a busy Messages, may finish next
# time. With `no-sender` the code is typed by hand.
RECOVERABLE = {"permission", "no-messages", "database"}


def emit(value):
    """Send one event to the app as a JSON line on standard output."""
    print(json.dumps(value), flush=True)


# How the code of a sign-in arrives: the worker's `delivery` request field. The app's CodeDelivery has the same
# set, which WorkerCodeTests in tests/WorkerCodeTests.swift checks in both directions. The value says what KAIST
# is asked to send (CHANNELS) and whether Messages is read for it: only "automatic-sms" reads Messages.
DELIVERIES = ("automatic-sms", "typed-sms", "typed-email")
CHANNELS = {"automatic-sms": "sms", "typed-sms": "sms", "typed-email": "email"}


def obtain_code(send, expires_at, delivery="automatic-sms"):
    """Request one code from KAIST and return it, read from Messages or typed in the app.

    `delivery` is one of DELIVERIES. Only with "automatic-sms" is Messages opened. With the two typed
    deliveries only a typed code counts, and "typed-email" asks KAIST for an email instead of a text.

    A code is accepted until the attempt's end, `expires_at` in Unix seconds, so a text that
    arrives late still completes the sign-in. When Messages cannot be read, the code event
    carries the reason code, so the app can say exactly what to fix. The app owns the sentences.
    A code can be typed while Messages is read. The first code wins, a typed one in a tie, and a
    code read from Messages is announced with `code-read`, so the app sends no typed code after it.
    """
    automatic = delivery == "automatic-sms"
    reader = SMSReader() if automatic else None
    sender = None
    mark = None
    problem = None
    requested_at = int(time.time())
    if reader is not None:
        try:
            sender = reader.find_sender()
            mark = reader.mark()
        except SMSError as error:
            sender = None
            problem = error
    # Delivery can succeed even if its HTTP response is lost. Do not automatically repeat it.
    emit({"event": "requesting-code"})
    reply = send(CHANNELS[delivery])
    # KAIST's reply, redacted, so that the app keeps it with the sign-in's Activity row.
    emit({"event": "code-requested", "delivery": CHANNELS[delivery], "reply": reply.event()})
    if reply.refused:
        raise CodeRequestRefused()
    emit(code_event(problem, expires_at) if automatic else typed_code_event(expires_at))
    # The wait uses the remaining sign-in budget, like the replacement confirmation.
    deadline = time.monotonic() + (expires_at - time.time())
    while (remaining := deadline - time.monotonic()) > 0:
        ready, _, _ = select.select([sys.stdin], [], [], min(2, remaining))
        if time.monotonic() >= deadline:
            break
        if ready:
            line = sys.stdin.readline(1024)
            if not line:
                raise GatewayError("cancelled")
            value = json.loads(line).get("code", "")
            if (isinstance(value, str) and len(value) == 6 and value.isascii() and value.isdigit()
                    and time.monotonic() < deadline):
                return value
        if sender is None and problem is not None and problem.reason in RECOVERABLE:
            # The cause may clear while the code is pending, for example when the person turns on Full
            # Disk Access. Only texts dated after the request can then supply the code.
            try:
                sender = reader.find_sender()
                mark = (0, requested_at)
                problem = None
                emit(code_event(None, expires_at))
            except SMSError as error:
                if error.reason != problem.reason:
                    problem = error
                    emit(code_event(problem, expires_at))
        if sender is not None:
            try:
                code = reader.fresh_code(sender, mark)
                if code and time.monotonic() < deadline:
                    emit({"event": "code-read"})
                    return code
            except SMSError as error:
                sender = None
                problem = error
                emit(code_event(problem, expires_at))
    raise CodeTimeout(problem)


class CodeTimeout(GatewayError):
    """No code before the attempt's end. `reason` keeps why automatic reading was unavailable, or None."""

    def __init__(self, problem):
        self.reason = problem.reason if problem is not None else None
        super().__init__("code-timeout")


def code_event(problem, expires_at):
    """The code prompt: whether the code is read automatically, why not, and until when a code is accepted."""
    if problem is None:
        return {"event": "code", "automatic": True, "deadline": expires_at}
    return {"event": "code", "automatic": False, "reason": problem.reason, "deadline": expires_at}


def typed_code_event(expires_at):
    """The code prompt of a typed delivery: only a typed code counts, and no reason applies."""
    return {"event": "code", "automatic": False, "deadline": expires_at}


class ReplacementExpired(ExistingSessionError):
    """The verified exchange expired before the user confirmed replacement."""


def confirm_replacement(expires_at, fields):
    """Keep this verified HTTPS sign-in alive while the app asks for explicit consent.

    Consent applies to this pending gateway confirmation only. Closing the pipe or
    reaching the deadline ends the attempt without replacing another session.
    `fields` is the form's redacted fields, for the app's diagnostic messages.
    """
    # The replacement wait uses the remaining sign-in budget rather than starting a shorter clock.
    deadline = time.monotonic() + (expires_at - time.time())
    emit({"event": "replacement", "expires_at": expires_at, "fields": fields})
    while (remaining := deadline - time.monotonic()) > 0:
        ready, _, _ = select.select([sys.stdin], [], [], min(2, remaining))
        if time.monotonic() >= deadline:
            break
        if ready:
            line = sys.stdin.readline(1024)
            if not line:
                raise ExistingSessionError("cancelled")
            value = json.loads(line)
            if (isinstance(value, dict) and set(value) == {"replace"} and value["replace"] is True
                    and time.monotonic() < deadline):
                return True
    raise ReplacementExpired("expired")


def main():
    """Run one sign-in from the account request on standard input, and report each step and its end on standard
    output, one JSON event per line."""
    try:
        value = json.loads(sys.stdin.readline(16_384))
        if not isinstance(value, dict) or set(value) != {"username", "password", "realm", "expires_at", "delivery"}:
            raise ValueError("Invalid account request")
        username = value["username"]
        password = value["password"]
        realm = value["realm"]
        expires_at = value["expires_at"]
        delivery = value["delivery"]
        if not isinstance(username, str) or not isinstance(password, str) or realm not in REALMS:
            raise ValueError("Invalid account")
        if delivery not in DELIVERIES:
            raise ValueError("Invalid code delivery")
        if type(expires_at) not in (int, float) or not 0 < expires_at - time.time() < float("inf"):
            raise ValueError("Invalid sign-in deadline")
        session = sign_in(Account(username, password, realm), lambda send: obtain_code(send, expires_at, delivery),
                          allow_replacement=lambda fields: confirm_replacement(expires_at, fields))
        emit({"event": "session", "cookie": session.dsid, "authenticated_at": session.authenticated_at,
              "lifetime": min(session.max_session_seconds or 36000, 36000),
              "estimated": session.max_session_seconds is None})
    # Each error carries a kind and a fixed reason code, never a sentence or page content. The app owns
    # every sentence (macos/App/Problem.swift, SignInFailure(workerError:)).
    except ReplacementExpired:
        emit({"event": "error", "kind": "replacement-expired"})
    except ExistingSessionError as error:
        emit({"event": "error", "kind": "session", "reason": str(error)})
    except CodeRequestRefused:
        emit({"event": "error", "kind": "code-refused"})
    except CodeTimeout as error:
        emit({"event": "error", "kind": "code", "reason": error.reason})
    except AccountRejected as error:
        emit({"event": "error", "kind": "account", "reason": str(error)})
    except VerificationRejected as error:
        emit({"event": "error", "kind": "verification", "reason": str(error)})
    except GatewaySecurityError as error:
        emit({"event": "error", "kind": "security", "reason": str(error)})
    except GatewayError as error:
        emit({"event": "error", "kind": "protocol", "reason": str(error)})
    except urllib.error.HTTPError as error:
        retryable = error.code >= 500 or error.code in (408, 429)
        emit({"event": "error", "kind": "network" if retryable else "protocol", "reason": "http",
              "http_status": error.code})
    except (urllib.error.URLError, ssl.SSLCertVerificationError) as error:
        certificate = isinstance(getattr(error, "reason", error), ssl.SSLCertVerificationError)
        emit({"event": "error", "kind": "security", "reason": "certificate"} if certificate
             else {"event": "error", "kind": "network", "reason": "unreachable"})
    except OSError:
        emit({"event": "error", "kind": "network", "reason": "unreachable"})
    except Exception as error:
        # Only the exception type is reported: its text could contain page content.
        emit({"event": "error", "kind": "unexpected", "error_type": type(error).__name__})


if __name__ == "__main__":
    main()
