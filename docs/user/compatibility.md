# Compatibility and maintenance

What Auto KVPN has been tested on, how, and when, and who keeps it working. Read this before installing on a
Mac that differs from the one below.

Last updated for release **1.2.0**.

## Tested

"Live" means the installed app on a real network with KAIST's gateway. "Offline" means the
[automated tests](../developer/development.md#tests), with stand-ins for KAIST, Messages and the helper.

| Part | Version | How | Last checked |
| --- | --- | --- | --- |
| macOS on Apple silicon | 27.0.1 | Live, on the maintainer's Mac: an upgrade that kept the session without an SMS code, then Connected | 1.2.0, 2026-12-22 |
| macOS on a GitHub runner | 15, and 26 as `macos-latest` | Offline, on every push and every week | The [Checks](https://github.com/sangjinlee1012/auto-kvpn/actions/workflows/checks.yml) badge in the README |
| KAIST's sign-in and VPN gateway | As KAIST runs it | Live: a requested renewal signed in with an SMS code read from Messages. Email codes are tested offline only | 2026-12-22 |
| OpenConnect, `nc` protocol | 9.21 | Live | 1.2.0, 2026-12-22 |
| Swift | 6.0.3 | Build and offline tests | 1.2.0 |
| Python, for the sign-in worker | 3.14 on the maintainer's Mac, 3.13 on the runner | Offline tests. The build refuses one older than the [minimum](installation.md#requirements). | 1.2.0 |
| Pandoc, for the offline help | 3.6.2 | Build | 1.2.0 |

Each [release's notes](https://github.com/sangjinlee1012/auto-kvpn/releases) list the live checks it passed and
those still open.

## Untested

These may work. A report through [GitHub Issues](https://github.com/sangjinlee1012/auto-kvpn/issues) of what
happened, with the versions, helps.

- macOS versions other than the one above.
- Intel Macs.
- Other versions of OpenConnect or Python than the ones above.

## Not supported

- Another VPN client running at the same time, such as Ivanti Secure Access or a terminal `openconnect`. The
  installer refuses to run beside another OpenConnect.
- Windows and Linux.

## Maintenance

- **Status: active.** One person maintains Auto KVPN and uses it daily.
- **Fixes go to the latest release only.** Upgrade by pulling the repository and running the installer again.
- **macOS.** Auto KVPN is tested on the macOS the maintainer uses. When the maintainer moves to a new macOS, the
  previous one becomes untested.
- **When KAIST changes its sign-in**, every user is affected at once. The "Last checked" date of KAIST above says
  when sign-in last worked.
- **No guaranteed response time.** Report a vulnerability privately, as the
  [security policy](https://github.com/sangjinlee1012/auto-kvpn/security/policy) says.
