# kvpn

Connect this Mac to the KAIST VPN from the terminal, and keep it connected. Ivanti Secure Access is not used. kvpn does the gateway's web sign-in itself, reads the SMS code from Messages, and hands the session to [OpenConnect](https://www.infradead.org/openconnect/), which carries the traffic. When the gateway ends the session (about every 10 hours), `kvpn auto` signs in again by itself.

This is a trimmed and reorganized version of [choidjkaist/kvpn](https://github.com/choidjkaist/kvpn) 0.4.0rc2, itself based on [predict-woo/kaist-openconnect](https://github.com/predict-woo/kaist-openconnect) (MIT, see `LICENSE`). It is not affiliated with KAIST or Ivanti. The sign-in steps were worked out from KAIST's web pages, so a change there can break kvpn; it then stops with an error, and Ivanti still works.

## Commands

| Command | What it does |
|---|---|
| `kvpn connect` | Sign in once and start the tunnel in the background; the SMS code is read from Messages when possible, otherwise you type it |
| `kvpn connect --email` | The same, with an email code that you type |
| `kvpn auto` | Keep the VPN up; leave this terminal open |
| `kvpn auto stop` | Stop automatic reconnection, keep the current tunnel |
| `kvpn status` | Tunnel state, sign-in time and when the session ends (`--json` for scripts) |
| `kvpn disconnect` | Stop reconnection and the tunnel |
| `kvpn doctor` | Local checks; never signs in or requests a code |
| `kvpn logs` | OpenConnect output of the latest connection, secrets removed |
| `kvpn forget` | Delete the saved account |

`--sms-sender SENDER` (for `connect`, `auto` and `doctor`) names the Messages sender of KAIST codes when it cannot be found automatically.

## First setup

1. Install OpenConnect and kvpn, and put `kvpn` on your PATH:
   ```bash
   brew install openconnect
   git clone https://github.com/sangjinlee1012/kvpn.git ~/projects/tools/kvpn
   ln -s ~/projects/tools/kvpn/kvpn ~/.local/bin/kvpn
   ```
   To update later: `git -C ~/projects/tools/kvpn pull`. Releases are tagged `vX.Y.Z`; `CHANGELOG.md` says what each changed, and `kvpn --version` shows yours.
2. In your terminal (for example iTerm), run `kvpn connect`. Enter your Mac password for sudo, then your KAIST ID, password and realm, then the SMS code. Answer `y` to save the password in the Keychain. Later sign-ins use the saved account and ask nothing but the code (if it cannot be read from Messages); to change account or realm, run `kvpn forget` and `kvpn connect`.
3. For `kvpn auto`: check that KAIST texts reach this Mac's Messages app (iPhone > Settings > Messages > Text Message Forwarding). Then give the terminal app Full Disk Access (System Settings > Privacy & Security > Full Disk Access) and quit and reopen it. This permission is broad: everything run in that app can also read Mail, Safari history and other private data, so a terminal kept only for kvpn (such as Terminal.app) contains it best. `kvpn doctor` should show `Messages access ok` and a `Code sender`.
4. Run `kvpn auto`, enter your Mac password once, and leave the terminal open.

## What `kvpn auto` does and when it stops

It checks the tunnel every 5 seconds. OpenConnect retries a dropped connection with the same session for 5 minutes. When the tunnel has ended, kvpn waits until the gateway answers, signs in with a fresh SMS code, and starts a new tunnel.

It stops, without retrying, when:
- a sign-in fails or no code arrives within 2 minutes;
- three sign-ins have happened within an hour;
- the remembered sudo password has lapsed (kvpn renews it every minute, but cannot type it);
- another OpenConnect process appears, or another session of your account is active (an unattended sign-in never replaces it);
- you run `kvpn auto stop`, `kvpn disconnect`, or press Ctrl+C (Ctrl+C keeps the tunnel).

After a reboot or a stop, run `kvpn auto` again.

## Where everything is stored

| What | Where |
|---|---|
| KAIST password | login Keychain, entry `kvpn` (account = your KAIST ID) |
| KAIST ID and realm | `~/.config/kvpn/config.json`, mode 0600 |
| Tunnel state, scrubbed log, locks, `auto` status | `~/Library/Application Support/kvpn/`, directory 0700, files 0600 |
| Mac password | nowhere: sudo asks and remembers it for a few minutes |
| Gateway session cookie | memory only; passed to OpenConnect through a pipe |
| SMS codes | not stored; Messages keeps the texts as usual |

The only hosts contacted are `kvpn.kaist.ac.kr` and `kvpnportal.kaist.ac.kr:8443`. No sudo rule, login item or system setting is added.

## How it works

| File | Responsibility |
|---|---|
| `kvpn` | The commands |
| `kvpn_gateway.py` | Web sign-in to the Ivanti gateway and the 2-factor portal, ending with the session cookie; the gateway's session limit |
| `kvpn_credentials.py` | The saved account |
| `kvpn_sms.py` | Picking the fresh code out of Messages |
| `kvpn_tunnel.py` | Starting, identifying and stopping OpenConnect; state and scrubbed log |
| `kvpn_supervisor.py` | The `auto` loop and its stopping rules |
| `kvpn_doctor.py` | The local checks |

Each file starts with a description of what it does and the files it uses.

Tests use only fake pages, a synthetic Messages database, and fake `sudo` and `openconnect`. They need no account, network or root:

```bash
python3 -m unittest discover -s tests
```

## Removing kvpn

Run `kvpn disconnect` and `kvpn forget`, then delete `~/.local/bin/kvpn`, the cloned folder, and `~/Library/Application Support/kvpn/`. Remove the terminal's Full Disk Access if nothing else needs it, and `brew uninstall openconnect` if wanted.
