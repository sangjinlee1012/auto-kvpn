"""`kvpn doctor`: local checks only. It never signs in, requests a code or changes the VPN."""
import shutil

import kvpn_credentials
from kvpn_sms import SMSError, SMSReader
from kvpn_supervisor import supervisor_status
from kvpn_tunnel import TunnelError


def run_checks(tunnel, sms_sender=None):
    """Return a list of (name, level, detail); level is 'ok', 'info', 'warning' or 'error'."""
    results = []
    found = shutil.which("openconnect")
    results.append(("OpenConnect", "ok" if found else "error",
                    found or "missing: brew install openconnect"))
    try:
        state = tunnel.status()
        results.append(("VPN", "ok" if state["status"] == "connected" else "info", state["status"]))
        if state["unmanaged_pids"]:
            results.append(("Other OpenConnect", "warning",
                            "PIDs %s not started by kvpn" % state["unmanaged_pids"]))
    except (TunnelError, OSError, ValueError) as error:
        results.append(("VPN", "error", str(error)))
    supervisor = supervisor_status(tunnel)
    results.append(("Auto reconnect", "ok" if supervisor["running"] else "info",
                    supervisor["phase"] if supervisor["running"] else "off"))
    account = kvpn_credentials.load()
    results.append(("Saved account", "ok" if account else "info",
                    "%s (%s)" % (account.username, account.realm) if account
                    else "none yet: sign in once with `kvpn connect`"))
    reader = SMSReader()
    try:
        reader.check_access()
    except SMSError as error:
        results.append(("Messages access", "error", str(error)))
        return results
    results.append(("Messages access", "ok", "readable"))
    try:
        results.append(("Code sender", "ok", sms_sender or reader.find_sender()))
    except SMSError as error:
        results.append(("Code sender", "warning", str(error)))
    return results
