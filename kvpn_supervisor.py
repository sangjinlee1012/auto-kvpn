"""`kvpn auto`: keep the VPN up by signing in again whenever the tunnel ends.

The loop runs in the foreground of the terminal where you started it:
  - every 60 s it refreshes sudo without prompting; if sudo has lapsed it stops
    (it never asks for your password and never requests a code in that state);
  - while kvpn's tunnel runs, it only watches. OpenConnect itself retries a
    dropped transport for kvpn_tunnel.TRANSPORT_RETRY_SECONDS;
  - when the tunnel has ended (the ~10 h session limit, or a long outage), it
    waits until the gateway answers, waits 10 s more, then signs in with a
    fresh SMS code and starts a new tunnel.
It stops instead of retrying when a sign-in fails, after three sign-ins within
one hour, when another OpenConnect appears, or when `kvpn auto stop` or
`kvpn disconnect` asks it to.

Ctrl+C stops the loop but leaves the current tunnel up.

Files (beside kvpn_tunnel's): auto.json (phase shown by `kvpn status`),
auto.lock (only one supervisor), auto.stop (stop request).
"""
from collections import deque
import fcntl
import os
import socket
import subprocess
import time

from kvpn_tunnel import GATEWAY_HOST, TunnelError, open_private, process_identity, read_json, write_json

SUDO_REFRESH_SECONDS = 60
MAX_SIGN_INS_PER_HOUR = 3
WATCH_INTERVAL_SECONDS = 5
OFFLINE_RETRY_SECONDS = 30
SETTLE_SECONDS = 10


def sign_in_allowed(previous_sign_ins, now):
    """At most MAX_SIGN_INS_PER_HOUR in any rolling hour, even if each succeeded."""
    return sum(now - moment < 3600 for moment in previous_sign_ins) < MAX_SIGN_INS_PER_HOUR


def gateway_reachable():
    try:
        with socket.create_connection((GATEWAY_HOST, 443), timeout=5):
            return True
    except OSError:
        return False


def _write_phase(tunnel, phase, stop_reason=None):
    write_json(tunnel.directory / "auto.json",
               {"phase": phase, "pid": os.getpid(), "identity": process_identity(os.getpid()),
                "updated_at": time.time(), "stop_reason": stop_reason})


def supervisor_status(tunnel):
    """Return the supervisor's last phase and whether that process is still running."""
    try:
        value = read_json(tunnel.directory / "auto.json")
        identity = process_identity(value.get("pid"))
        value["running"] = bool(value.get("phase") != "stopped" and identity
                                and identity == value.get("identity"))
        return value
    except (OSError, ValueError, AttributeError, TunnelError):
        return {"running": False, "phase": "off"}


def request_stop(tunnel):
    os.close(open_private(tunnel.directory / "auto.stop", os.O_WRONLY | os.O_CREAT | os.O_TRUNC))


def _sleep_unless_stopped(seconds, stop_file):
    for _ in range(seconds):
        if stop_file.exists():
            return False
        time.sleep(1)
    return True


def supervise(tunnel, connect):
    """Run until stopped. connect(cancelled) signs in once and starts the tunnel."""
    lock = open_private(tunnel.directory / "auto.lock", os.O_RDWR | os.O_CREAT)
    holding_lock = False
    stop_reason = "Stop requested"
    try:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise TunnelError("kvpn auto is already running.") from None
        holding_lock = True
        stop_file = tunnel.directory / "auto.stop"
        stop_file.unlink(missing_ok=True)
        sign_ins = deque(maxlen=10)
        last_sudo_refresh = float("-inf")
        print("Automatic reconnection is on. Keep this terminal open.")
        print("Ctrl+C stops reconnection and keeps the VPN; `kvpn disconnect` stops both.")
        while not stop_file.exists():
            if time.monotonic() - last_sudo_refresh >= SUDO_REFRESH_SECONDS:
                refreshed = subprocess.run(["sudo", "-n", "-v"], stdout=subprocess.DEVNULL,
                                           stderr=subprocess.DEVNULL)
                if refreshed.returncode:
                    raise TunnelError("sudo authorization lapsed; automatic reconnection stopped "
                                      "before requesting a code. Run `kvpn auto` again.")
                last_sudo_refresh = time.monotonic()
            # A tunnel this supervisor started was disconnected on purpose: stop.
            if tunnel.load().get("disconnected_at") and sign_ins:
                break
            state = tunnel.status()
            if state["unmanaged_pids"]:
                raise TunnelError("Another OpenConnect process appeared; automatic reconnection stopped.")
            if state["managed"]:
                _write_phase(tunnel, "watching connection")
            else:
                if not gateway_reachable():
                    _write_phase(tunnel, "waiting for network")
                    if not _sleep_unless_stopped(OFFLINE_RETRY_SECONDS, stop_file):
                        return
                    continue
                if not sign_in_allowed(sign_ins, time.time()):
                    raise TunnelError("Three sign-ins within an hour; stopped to avoid an SMS loop.")
                _write_phase(tunnel, "waiting before reconnect")
                # Let the old tunnel's routes clean up and a stop request arrive.
                if not _sleep_unless_stopped(SETTLE_SECONDS, stop_file):
                    return
                with tunnel.lock():
                    if stop_file.exists():
                        return
                    tunnel.assert_no_tunnel()
                    sign_ins.append(time.time())
                    _write_phase(tunnel, "signing in with SMS")
                    # Any failure propagates and stops the loop: no repeated code requests.
                    connect(stop_file.exists)
                print(time.strftime("%H:%M") + "  VPN connected.")
                _write_phase(tunnel, "watching connection")
            if not _sleep_unless_stopped(WATCH_INTERVAL_SECONDS, stop_file):
                return
    except KeyboardInterrupt:
        stop_reason = "Interrupted; the tunnel was kept"
        raise
    except Exception:
        # The error text is shown in the terminal but not saved: it could hold details.
        stop_reason = "Failed; see the terminal where kvpn auto ran"
        raise
    finally:
        try:
            if holding_lock:
                _write_phase(tunnel, "stopped", stop_reason)
        finally:
            os.close(lock)
