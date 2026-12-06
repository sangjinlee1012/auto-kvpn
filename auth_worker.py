"""One unprivileged sign-in. Secrets travel only over inherited private pipes."""
import json
from pathlib import Path
import select
import ssl
import sys
import time
import urllib.error

sys.path.insert(0, str(Path(__file__).resolve().parent))
from kvpn_gateway import (Account, AccountRejected, ExistingSessionError, GatewayError,
                          GatewaySecurityError, REALMS, VerificationRejected, sign_in)
from kvpn_sms import SMSReader, SMSError

CODE_WAIT_SECONDS = 120
# Causes the person can fix while a code is pending. The others need a code typed by hand.
RECOVERABLE = {"permission", "no-messages"}


def emit(value):
    print(json.dumps(value), flush=True)


def obtain_code(send):
    """Request the SMS and return its code, read from Messages or typed in the app.

    When Messages cannot be read, the code event carries the reason and its explanation,
    so the app can say exactly what to fix instead of only "unavailable".
    """
    reader = SMSReader()
    sender = None
    mark = None
    problem = None
    requested_at = int(time.time())
    try:
        sender = reader.find_sender()
        mark = reader.mark()
    except SMSError as error:
        sender = None
        problem = error
    # Delivery can succeed even if its HTTP response is lost. Do not automatically repeat it.
    emit({"event": "sms-requested"})
    send("sms")
    emit(code_event(problem))
    deadline = time.monotonic() + CODE_WAIT_SECONDS
    while (remaining := deadline - time.monotonic()) > 0:
        ready, _, _ = select.select([sys.stdin], [], [], min(2, remaining))
        if time.monotonic() >= deadline:
            break
        if ready:
            line = sys.stdin.readline(1024)
            if not line:
                raise GatewayError("Sign-in cancelled.")
            value = json.loads(line).get("code", "")
            if (isinstance(value, str) and len(value) == 6 and value.isascii() and value.isdigit()
                    and time.monotonic() < deadline):
                return value
        if sender is None and problem is not None and problem.reason in RECOVERABLE:
            # The person may fix the cause while the code is pending, for example by turning on
            # Full Disk Access. Only texts dated after the request can then supply the code.
            try:
                sender = reader.find_sender()
                mark = (0, requested_at)
                problem = None
                emit(code_event(None))
            except SMSError as error:
                if error.reason != problem.reason or str(error) != str(problem):
                    problem = error
                    emit(code_event(problem))
        if sender is not None:
            try:
                code = reader.fresh_code(sender, mark)
                if code and time.monotonic() < deadline:
                    return code
            except SMSError as error:
                sender = None
                problem = error
                emit(code_event(problem))
    raise CodeTimeout(problem)


class CodeTimeout(GatewayError):
    """No code within the wait. Keeps the reason automatic reading was unavailable."""

    def __init__(self, problem):
        message = "SMS verification timed out after two minutes. This sign-in has ended."
        if problem is not None and problem.reason == "permission":
            message += " For automatic SMS entry, allow Auto KVPN in Full Disk Access."
        elif problem is not None and problem.reason == "no-messages":
            message += " For automatic SMS entry, enable Text Message Forwarding to this Mac."
        message += " Choose Retry Now to request a new code, or Disconnect to stop."
        super().__init__(message)
        self.reason = problem.reason if problem is not None else None


def code_event(problem):
    if problem is None:
        return {"event": "code", "automatic": True}
    return {"event": "code", "automatic": False, "reason": problem.reason, "message": str(problem)}


class ReplacementExpired(ExistingSessionError):
    """The verified exchange expired before the user confirmed replacement."""


def confirm_replacement(expires_at):
    """Keep this verified HTTPS sign-in alive while the app asks for explicit consent.

    Consent applies to this pending gateway confirmation only. Closing the pipe or
    reaching the deadline ends the attempt without replacing another session.
    """
    # The replacement wait uses the remaining sign-in budget rather than starting a shorter clock.
    deadline = time.monotonic() + (expires_at - time.time())
    emit({"event": "replacement", "expires_at": expires_at})
    while (remaining := deadline - time.monotonic()) > 0:
        ready, _, _ = select.select([sys.stdin], [], [], min(2, remaining))
        if time.monotonic() >= deadline:
            break
        if ready:
            line = sys.stdin.readline(1024)
            if not line:
                raise ExistingSessionError("Sign-in cancelled. The other session was not replaced.")
            value = json.loads(line)
            if (isinstance(value, dict) and set(value) == {"replace"} and value["replace"] is True
                    and time.monotonic() < deadline):
                return True
    raise ReplacementExpired("Session confirmation expired. The other session was not replaced.")


def main():
    try:
        value = json.loads(sys.stdin.readline(16_384))
        if not isinstance(value, dict) or set(value) != {"username", "password", "realm", "expires_at"}:
            raise ValueError("Invalid account request")
        username = value["username"]
        password = value["password"]
        realm = value["realm"]
        expires_at = value["expires_at"]
        if not isinstance(username, str) or not isinstance(password, str) or realm not in REALMS:
            raise ValueError("Invalid account")
        if type(expires_at) not in (int, float) or not 0 < expires_at - time.time() < float("inf"):
            raise ValueError("Invalid sign-in deadline")
        session = sign_in(Account(username, password, realm), obtain_code,
                          allow_replacement=lambda: confirm_replacement(expires_at))
        emit({"event": "session", "cookie": session.dsid, "authenticated_at": session.authenticated_at,
              "lifetime": min(session.max_session_seconds or 36000, 36000),
              "estimated": session.max_session_seconds is None})
    except ReplacementExpired as error:
        emit({"event": "error", "kind": "replacement-expired", "message": str(error)})
    except ExistingSessionError as error:
        emit({"event": "error", "kind": "session", "message": str(error)})
    except CodeTimeout as error:
        emit({"event": "error", "kind": "code", "reason": error.reason, "message": str(error)})
    except AccountRejected as error:
        emit({"event": "error", "kind": "account", "message": str(error)})
    except VerificationRejected as error:
        emit({"event": "error", "kind": "verification", "message": str(error)})
    except GatewaySecurityError as error:
        emit({"event": "error", "kind": "security", "message": str(error)})
    except GatewayError as error:
        # GatewayError messages contain no supplied credentials. Avoid arbitrary exception text.
        emit({"event": "error", "kind": "protocol", "message": str(error) + " Choose Retry Now. If it repeats, report it or use Ivanti."})
    except urllib.error.HTTPError as error:
        retryable = error.code >= 500 or error.code in (408, 429)
        emit({"event": "error", "kind": "network" if retryable else "protocol",
              "message": "The sign-in service returned HTTP %d." % error.code})
    except (urllib.error.URLError, ssl.SSLCertVerificationError) as error:
        certificate = isinstance(getattr(error, "reason", error), ssl.SSLCertVerificationError)
        emit({"event": "error", "kind": "security" if certificate else "network",
              "message": "The sign-in server certificate could not be verified. Check this Mac's date and network. "
                         "Certificate verification stays enabled. Choose Retry Now after correcting the problem."
                         if certificate else "The sign-in service could not be reached."})
    except OSError:
        emit({"event": "error", "kind": "network", "message": "The sign-in service could not be reached."})
    except Exception as error:
        # Only the exception type is reported: its text could contain page content.
        emit({"event": "error", "kind": "unexpected",
              "message": "Sign-in stopped on an unexpected %s. Choose Retry Now. If it repeats, the KAIST "
                         "sign-in page may have changed." % type(error).__name__})


if __name__ == "__main__":
    main()
