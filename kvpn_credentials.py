"""Saved KAIST account: password in the macOS Keychain, ID and realm in a private file.

Where each piece lives:
  password      login Keychain, generic password with service "kvpn" and the KAIST ID
                as account (visible in Keychain Access under the name "kvpn")
  ID and realm  ~/.config/kvpn/config.json, mode 0600 (readable only by you)

The password is never written to a file. It is passed to the `security` tool
through standard input, so it never appears in a process listing.
"""
import json
import os
from pathlib import Path
import subprocess

from kvpn_gateway import Account, REALMS

KEYCHAIN_SERVICE = "kvpn"


class CredentialError(Exception):
    pass


def config_path():
    base = os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config")
    return Path(base) / "kvpn" / "config.json"


def _quote_for_security(text):
    return '"' + text.replace("\\", "\\\\").replace('"', '\\"') + '"'


def _keychain_store(username, password):
    # `security -i` reads its command from stdin, keeping the password out of argv.
    command = "add-generic-password -U -a %s -s %s -w %s\n" % (
        _quote_for_security(username), _quote_for_security(KEYCHAIN_SERVICE),
        _quote_for_security(password))
    result = subprocess.run(["security", "-i"], input=command.encode(),
                            stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    if result.returncode != 0:
        raise CredentialError("Could not write to the Keychain: %s"
                              % result.stderr.decode("utf-8", "replace").strip())


def _keychain_read(username):
    result = subprocess.run(["security", "find-generic-password", "-a", username,
                             "-s", KEYCHAIN_SERVICE, "-w"], capture_output=True, text=True)
    return result.stdout.rstrip("\n") if result.returncode == 0 else None


def _keychain_delete(username):
    result = subprocess.run(["security", "delete-generic-password", "-a", username,
                             "-s", KEYCHAIN_SERVICE],
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return result.returncode == 0


def _read_config():
    try:
        with open(config_path()) as file:
            value = json.load(file)
        return value if isinstance(value, dict) else {}
    except (OSError, ValueError):
        return {}


def _write_config(value):
    path = config_path()
    path.parent.mkdir(parents=True, exist_ok=True)
    descriptor = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    os.fchmod(descriptor, 0o600)
    with os.fdopen(descriptor, "w") as file:
        json.dump(value, file, indent=2)
        file.write("\n")


def load():
    """Return the saved Account, or None if no complete account is saved."""
    username = _read_config().get("username")
    if not username:
        return None
    password = _keychain_read(username)
    if not password:
        return None
    realm = _read_config().get("realm")
    return Account(username, password, realm if realm in REALMS else REALMS[0])


def save(account):
    _keychain_store(account.username, account.password)
    _write_config({"username": account.username, "realm": account.realm})


def forget():
    """Delete the Keychain entry and the config file; return what was removed."""
    removed = []
    username = _read_config().get("username")
    if username and _keychain_delete(username):
        removed.append("Keychain entry kvpn for %s" % username)
    try:
        config_path().unlink()
        removed.append(str(config_path()))
    except FileNotFoundError:
        pass
    return removed
