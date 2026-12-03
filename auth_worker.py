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


def emit(value):
    print(json.dumps(value), flush=True)


def obtain_code(send):
    reader = SMSReader()
    sender = None
    mark = None
    try:
        sender = reader.find_sender()
        mark = reader.mark()
    except SMSError:
        pass
    send("sms")
    emit({"event": "code", "automatic": sender is not None})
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
        if sender is not None:
            try:
                code = reader.fresh_code(sender, mark)
                if code:
                    return code
            except SMSError:
                sender = None
                emit({"event": "code", "automatic": False})
    raise GatewayError("No verification code arrived within two minutes.")


def main():
    try:
        value = json.loads(sys.stdin.readline(16_384))
        username = value["username"]
        password = value["password"]
        realm = value["realm"]
        if not isinstance(username, str) or not isinstance(password, str) or realm not in REALMS:
            raise ValueError("Invalid account")
        session = sign_in(Account(username, password, realm), obtain_code, allow_replacement=lambda: False)
        emit({"event": "session", "cookie": session.dsid, "authenticated_at": session.authenticated_at,
              "lifetime": min(session.max_session_seconds or 36000, 36000),
              "estimated": session.max_session_seconds is None})
    except ExistingSessionError:
        emit({"event": "error", "kind": "account", "message": "Another session is active. Disconnect it before retrying."})
    except GatewayError as error:
        # GatewayError messages contain no supplied credentials. Avoid arbitrary exception text.
        emit({"event": "error", "kind": "account", "message": str(error)})
    except OSError:
        emit({"event": "error", "kind": "network", "message": "The sign-in service could not be reached."})
    except Exception:
        emit({"event": "error", "kind": "account", "message": "Sign-in could not be completed. Check account settings."})


if __name__ == "__main__":
    main()
