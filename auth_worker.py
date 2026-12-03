"""One unprivileged sign-in. Secrets travel only over inherited private pipes."""
import json
from pathlib import Path
import select
import sys
import time

sys.path.insert(0, str(Path(__file__).resolve().parent))
from kvpn_gateway import Account, ExistingSessionError, GatewayError, REALMS, sign_in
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
    send("sms")
    emit(code_event(problem))
    deadline = time.monotonic() + CODE_WAIT_SECONDS
    while time.monotonic() < deadline:
        ready, _, _ = select.select([sys.stdin], [], [], 2)
        if ready:
            line = sys.stdin.readline(1024)
            if not line:
                raise GatewayError("Sign-in cancelled.")
            value = json.loads(line).get("code", "")
            if isinstance(value, str) and len(value) == 6 and value.isascii() and value.isdigit():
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
                if code:
                    return code
            except SMSError as error:
                sender = None
                problem = error
                emit(code_event(problem))
    raise CodeTimeout(problem)


class CodeTimeout(GatewayError):
    """No code within the wait. Keeps the reason automatic reading was unavailable."""

    def __init__(self, problem):
        message = "No verification code arrived within two minutes."
        if problem is not None:
            message += " " + str(problem)
        super().__init__(message)
        self.reason = problem.reason if problem is not None else None


def code_event(problem):
    if problem is None:
        return {"event": "code", "automatic": True}
    return {"event": "code", "automatic": False, "reason": problem.reason, "message": str(problem)}


def main():
    replace = False
    try:
        value = json.loads(sys.stdin.readline(16_384))
        username = value["username"]
        password = value["password"]
        realm = value["realm"]
        # One explicit Replace Other Session action permits ending an existing gateway session.
        # Saved expiry times never establish who owns the session now.
        replace = value.get("replace", False)
        if not isinstance(username, str) or not isinstance(password, str) or realm not in REALMS \
                or not isinstance(replace, bool):
            raise ValueError("Invalid account")
        session = sign_in(Account(username, password, realm), obtain_code, allow_replacement=lambda: replace)
        emit({"event": "session", "cookie": session.dsid, "authenticated_at": session.authenticated_at,
              "lifetime": min(session.max_session_seconds or 36000, 36000),
              "estimated": session.max_session_seconds is None})
    except ExistingSessionError as error:
        message = str(error) if replace else (
            "Another session of your KAIST account is active, on another device or left open by an earlier "
            "connection. KAIST allows one. Choose Replace Other Session to end it and connect here.")
        emit({"event": "error", "kind": "session", "message": message})
    except CodeTimeout as error:
        emit({"event": "error", "kind": "code", "reason": error.reason, "message": str(error)})
    except GatewayError as error:
        # GatewayError messages contain no supplied credentials. Avoid arbitrary exception text.
        emit({"event": "error", "kind": "account", "message": str(error)})
    except OSError:
        emit({"event": "error", "kind": "network", "message": "The sign-in service could not be reached."})
    except Exception as error:
        # Only the exception type is reported: its text could contain page content.
        emit({"event": "error", "kind": "unexpected",
              "message": "Sign-in stopped on an unexpected %s. Choose Retry Now. If it repeats, the KAIST "
                         "sign-in page may have changed." % type(error).__name__})


if __name__ == "__main__":
    main()
