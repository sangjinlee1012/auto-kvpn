"""Start, identify and stop the OpenConnect process that carries the VPN tunnel.

OpenConnect needs root to create the tunnel interface (utun) and change routes,
so it runs through sudo. kvpn never stores your Mac password and adds no sudo
rule: sudo asks for the password in your terminal and remembers it for a few
minutes (kvpn_supervisor keeps that alive while `kvpn auto` runs).

Files in ~/Library/Application Support/kvpn/ (directory 0700, files 0600):
  state.json      the tunnel kvpn started: PID, start time, exact command, sign-in time
  connection.log  OpenConnect output for the latest connection, secrets removed
  operation.lock  held while a connect or disconnect is in progress
  auto.*          the supervisor's status, lock and stop request (kvpn_supervisor)

kvpn only signals a process it can prove it started: same PID, same start time,
owned by root, and the exact recorded command line. Any other OpenConnect
process is reported as "unmanaged" and left alone.

Run as a script with --scrub-daemon, this file is the log filter that removes
secrets from OpenConnect's output before it reaches connection.log.
"""
import contextlib
import fcntl
import json
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
import time

GATEWAY_HOST = "kvpn.kaist.ac.kr"
# How long OpenConnect keeps retrying a dropped transport with the same session
# before it exits (after which kvpn_supervisor signs in again).
TRANSPORT_RETRY_SECONDS = 300
# Shown when the gateway did not report its own limit.
ASSUMED_SESSION_SECONDS = 10 * 3600
STARTUP_WAIT_SECONDS = 90


class TunnelError(Exception):
    pass


def redact(text):
    """Remove credentials, cookies, tokens and URL query values from text."""
    text = re.sub(r"(?im)(\b(?:authorization|proxy-authorization|cookie|set-cookie)\s*:)\s*[^\r\n]+",
                  r"\1 [redacted]", text)
    text = re.sub(r"([?&][A-Za-z0-9_.%~-]+=)[^\s&#\"']*", r"\1[redacted]", text)
    text = re.sub(r"(?i)((?:DSID|password(?:#2)?|j_password|otp|token|cookie)\s*[:=]\s*)[^\s,;]+",
                  r"\1[redacted]", text)
    return text


# --------------------------------------------------------------------------
# Private files
# --------------------------------------------------------------------------
def private_directory(path):
    path = Path(path)
    path.mkdir(parents=True, exist_ok=True, mode=0o700)
    info = path.lstat()
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid():
        raise TunnelError("Unsafe kvpn directory (wrong owner or a symlink): %s" % path)
    path.chmod(0o700)
    return path


def open_private(path, flags):
    """Open a file that must be a regular, single-link file owned by you; force mode 0600."""
    descriptor = os.open(path, flags | os.O_NOFOLLOW, 0o600)
    info = os.fstat(descriptor)
    if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_nlink != 1:
        os.close(descriptor)
        raise TunnelError("Unsafe kvpn file: %s" % path)
    os.fchmod(descriptor, 0o600)
    return descriptor


def write_json(path, value):
    """Replace a JSON file atomically (write a sibling, then rename over it)."""
    temporary = path.with_suffix(".new")
    with os.fdopen(open_private(temporary, os.O_WRONLY | os.O_CREAT | os.O_TRUNC), "w") as file:
        json.dump(value, file, indent=2)
        file.write("\n")
    os.replace(temporary, path)


def read_json(path):
    with os.fdopen(open_private(path, os.O_RDONLY)) as file:
        return json.load(file)


# --------------------------------------------------------------------------
# Processes
# --------------------------------------------------------------------------
def process_identity(pid):
    """Return {pid, started, uid, command} for a running process, or None."""
    if not isinstance(pid, int) or pid <= 1:
        return None
    result = subprocess.run(["/bin/ps", "-ww", "-p", str(pid), "-o", "lstart=", "-o", "uid=",
                             "-o", "command="], capture_output=True, text=True,
                            env=dict(os.environ, LC_ALL="C"))
    line = result.stdout.strip()
    # lstart is always 24 characters, e.g. "Sat Nov 28 16:07:01 2026".
    if result.returncode or len(line) < 25:
        return None
    fields = line[24:].strip().split(None, 1)
    if len(fields) != 2 or not fields[0].isdigit():
        return None
    return {"pid": pid, "started": line[:24], "uid": int(fields[0]), "command": fields[1]}


def openconnect_pids():
    result = subprocess.run(["/bin/ps", "-ww", "-axo", "pid=,comm="], capture_output=True, text=True,
                            check=True, env=dict(os.environ, LC_ALL="C"))
    pids = []
    for line in result.stdout.splitlines():
        fields = line.strip().split(None, 1)
        if len(fields) == 2 and Path(fields[1]).name == "openconnect":
            pids.append(int(fields[0]))
    return pids


def phase_from_log(text):
    """Return (phase, tunnel address) as far as OpenConnect's log tells."""
    phase = "starting"
    address = None
    for line in text.splitlines():
        lower = line.lower()
        match = re.search(r"Configured as ([0-9.]+)", line)
        if match:
            address = match[1]
            phase = "tunnel configured"
        if "esp session established" in lower:
            phase = "connected"
        if "reconnect" in lower and any(word in lower for word in ("attempt", "failed", "sleep", "retry")):
            phase = "reconnecting"
        if any(words in lower for words in ("session expired", "cookie was rejected",
                                            "cookie is no longer valid")):
            phase = "session expired"
        elif any(words in lower for words in ("user cancelled", "user canceled")):
            phase = "disconnected"
    return phase, address


# --------------------------------------------------------------------------
# The managed tunnel
# --------------------------------------------------------------------------
class Tunnel:
    def __init__(self, directory=None):
        self.directory = private_directory(directory or Path.home() / "Library/Application Support/kvpn")
        self.state_path = self.directory / "state.json"
        self.log_path = self.directory / "connection.log"

    @contextlib.contextmanager
    def lock(self):
        """Hold the operation lock, so two connects or disconnects never overlap."""
        descriptor = open_private(self.directory / "operation.lock", os.O_RDWR | os.O_CREAT)
        try:
            try:
                fcntl.flock(descriptor, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                raise TunnelError("Another kvpn connect or disconnect is in progress.") from None
            yield
        finally:
            os.close(descriptor)

    def load(self):
        try:
            value = read_json(self.state_path)
        except FileNotFoundError:
            return {}
        except (ValueError, TypeError):
            raise TunnelError("Invalid kvpn state file; refusing to control any process.") from None
        valid = (isinstance(value, dict) and (not value or (
            isinstance(value.get("binary"), str) and isinstance(value.get("expected_command"), str)
            and (value.get("pid") is None or (type(value["pid"]) is int and value["pid"] > 1))
            and isinstance(value.get("authenticated_at"), (int, float)))))
        if not valid:
            raise TunnelError("Invalid kvpn state file; refusing to control any process.")
        return value

    def save(self, state):
        write_json(self.state_path, state)

    def logs(self):
        try:
            with os.fdopen(open_private(self.log_path, os.O_RDONLY), "rb") as file:
                file.seek(max(0, os.fstat(file.fileno()).st_size - 100000))
                return redact(file.read().decode("utf-8", "replace"))
        except FileNotFoundError:
            return ""

    def owned_process(self, state):
        """Return the tunnel process kvpn started, or None if it is gone or unprovable."""
        if not state or state.get("disconnected_at"):
            return None
        if state.get("pid") is None or state.get("startup_pending"):
            self._adopt_started_process(state)
        current = process_identity(state.get("pid"))
        if not current or current["started"] != state.get("process_started"):
            return None
        if current["uid"] != 0 or current["command"] != state.get("expected_command"):
            return None
        return current

    def _adopt_started_process(self, state):
        # OpenConnect forks into the background and logs the new PID. Accept that
        # PID only if the process started within two minutes of our launch.
        log = self.logs()
        candidates = (re.findall(r"Continuing in background; pid (\d+)", log)
                      or re.findall(r"KVPN startup pid (\d+)", log))
        candidate = process_identity(int(candidates[-1])) if candidates else None
        if not candidate:
            return
        try:
            started = time.mktime(time.strptime(candidate["started"], "%a %b %d %H:%M:%S %Y"))
        except ValueError:
            return
        launched = state.get("launch_started_at", state.get("authenticated_at", float("inf")))
        if launched - 2 <= started <= launched + 120:
            state.update(pid=candidate["pid"], process_started=candidate["started"])

    def assert_no_tunnel(self):
        if openconnect_pids():
            raise TunnelError("An OpenConnect tunnel is already running; no sign-in was attempted. "
                              "See `kvpn status`.")

    def status(self):
        state = self.load()
        tunnel = self.owned_process(state)
        unmanaged = [pid for pid in openconnect_pids() if not tunnel or pid != tunnel["pid"]]
        phase, address = phase_from_log(self.logs())
        if tunnel:
            status = phase
        elif unmanaged:
            status = "unmanaged connection"
        elif state and phase == "session expired":
            status = phase
        else:
            status = "disconnected"
        result = {"status": status, "managed": bool(tunnel), "pid": tunnel["pid"] if tunnel else None,
                  "unmanaged_pids": unmanaged}
        if not tunnel:
            return result
        if address:
            interfaces = subprocess.run(["/sbin/ifconfig"], capture_output=True, text=True,
                                        env=dict(os.environ, LC_ALL="C")).stdout
            result["vpn_address"] = address
            result["interface_present"] = bool(re.search(r"\binet " + re.escape(address) + r"\b", interfaces))
            if not result["interface_present"] and phase in ("connected", "tunnel configured"):
                result["status"] = "process running; tunnel interface missing"
        signed_in = state["authenticated_at"]
        limit = state.get("max_session_seconds")
        result.update(authenticated_at=signed_in,
                      session_limit_source="gateway" if limit else "assumed",
                      expires_at=signed_in + (limit or ASSUMED_SESSION_SECONDS))
        result["remaining_seconds"] = max(0, int(result["expires_at"] - time.time()))
        return result

    def launch(self, session, unattended):
        """Start OpenConnect in the background with the session cookie; return when it is up.

        unattended=True (the supervisor) never lets sudo prompt for a password.
        """
        self.assert_no_tunnel()
        binary = shutil.which("openconnect")
        if not binary:
            raise TunnelError("OpenConnect is not installed (brew install openconnect).")
        # Refresh sudo now, on this terminal, after the sign-in that may have taken a while.
        subprocess.run(["sudo", "-n", "-v"] if unattended else ["sudo", "-v"], check=True)
        command = [binary, "--protocol=nc", "--cookie-on-stdin", "--non-inter",
                   "--reconnect-timeout=%d" % TRANSPORT_RETRY_SECONDS,
                   "--background", "--timestamp", GATEWAY_HOST]
        state = {"binary": binary, "expected_command": " ".join(command),
                 "authenticated_at": session.authenticated_at, "launch_started_at": time.time(),
                 "max_session_seconds": session.max_session_seconds,
                 "startup_pending": True, "pid": None, "process_started": None}
        log_descriptor = open_private(self.log_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC)
        self.save(state)
        started = False
        try:
            with os.fdopen(log_descriptor, "wb") as log:
                # sudo must run attached to this terminal to use its remembered
                # password. This small root-side wrapper then starts OpenConnect in
                # its own session, so closing the terminal does not end the tunnel.
                detach = ("import subprocess,sys,signal; signal.signal(signal.SIGINT,signal.SIG_IGN); "
                          "signal.signal(signal.SIGHUP,signal.SIG_IGN); "
                          "p=subprocess.Popen(sys.argv[1:],start_new_session=True); "
                          "print('KVPN startup pid',p.pid,flush=True); raise SystemExit(p.wait())")
                starter = subprocess.Popen(["sudo", "-n", sys.executable, "-I", "-c", detach] + command,
                                           stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                           stderr=subprocess.STDOUT, env=dict(os.environ, LC_ALL="C"))
                started = True
                # A detached, unprivileged filter copies OpenConnect's output into
                # the log with secrets removed; raw output is never stored.
                scrubber = subprocess.Popen([sys.executable, "-u", str(Path(__file__).resolve()),
                                             "--scrub-daemon"], stdin=starter.stdout, stdout=log,
                                            stderr=subprocess.DEVNULL, start_new_session=True)
                scrubber.wait(timeout=5)
                if scrubber.returncode:
                    raise TunnelError("The log filter did not start. Check `kvpn status` before retrying.")
                starter.stdout.close()
                starter.stdout = None
                # The cookie goes only through this pipe: never argv, files or logs.
                starter.communicate(("DSID=" + session.dsid + "\n").encode(), timeout=STARTUP_WAIT_SECONDS)
        except KeyboardInterrupt:
            if started:
                raise TunnelError("Interrupted while the tunnel was starting; it may still come up. "
                                  "Check `kvpn status`, and use `kvpn disconnect` if needed.") from None
            raise
        except subprocess.TimeoutExpired:
            raise TunnelError("The tunnel was still starting after %d seconds. Check `kvpn status` "
                              "and `kvpn logs` before retrying." % STARTUP_WAIT_SECONDS) from None
        if starter.returncode:
            raise TunnelError("OpenConnect failed to start. See `kvpn logs`.")
        for _ in range(20):
            if self.owned_process(state):
                state["startup_pending"] = False
                self.save(state)
                return
            time.sleep(0.1)
        raise TunnelError("The tunnel start was not confirmed. Check `kvpn status` and `kvpn logs`; "
                          "do not start another tunnel.")

    def disconnect(self):
        """Stop the managed tunnel with SIGTERM; OpenConnect restores routes and DNS itself."""
        state = self.load()
        if not self.owned_process(state):
            if openconnect_pids():
                raise TunnelError("The running OpenConnect was not started by kvpn; stop it where it "
                                  "was started.")
            print("No kvpn tunnel is running.")
            return
        subprocess.run(["sudo", "-v"], check=True)
        # Prove the identity again after the password prompt; never signal a reused PID.
        if not self.owned_process(state):
            raise TunnelError("The tunnel process changed while waiting for sudo; nothing was signalled.")
        signalled = set()
        absent_checks = 0
        for _ in range(100):
            current = self.owned_process(state)
            if current:
                absent_checks = 0
                if current["pid"] not in signalled:
                    result = subprocess.run(["sudo", "-n", "/bin/kill", "-TERM", str(current["pid"])],
                                            capture_output=True, text=True)
                    if result.returncode == 0:
                        signalled.add(current["pid"])
                    else:
                        still_there = process_identity(current["pid"])
                        if still_there and still_there["started"] == current["started"]:
                            raise TunnelError("Could not stop the tunnel: " + redact(result.stderr.strip()))
                        # The startup process exited as OpenConnect moved to the background.
            else:
                absent_checks += 1
                if absent_checks >= 5:
                    state.update(disconnected_at=time.time(), startup_pending=False)
                    self.save(state)
                    print("VPN disconnected.")
                    return
            time.sleep(0.1)
        raise TunnelError("The tunnel is still stopping; no forced kill was sent. Check `kvpn status`.")


if __name__ == "__main__" and sys.argv[1:] in (["--scrub"], ["--scrub-daemon"]):
    if sys.argv[1] == "--scrub-daemon":
        # Detach twice so the filter outlives the terminal that started kvpn.
        if os.fork():
            sys.exit(0)
        os.setsid()
        if os.fork():
            os._exit(0)
    for line in sys.stdin:
        print(redact(line), end="", flush=True)
