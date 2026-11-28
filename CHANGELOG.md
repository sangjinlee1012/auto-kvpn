# Changelog

Versions follow [semantic versioning](https://semver.org): before 1.0.0, a minor version may change commands.

## 0.1.0 — 2026-11-28

First release, derived from choidjkaist/kvpn 0.4.0rc2.

- `kvpn connect` signs in once; the SMS code is read from Messages when possible, otherwise typed. `--email` uses an email code instead.
- `kvpn auto` keeps the VPN up and signs in again with a fresh SMS code when the gateway session ends.
- `kvpn status`, `disconnect`, `doctor`, `logs` and `forget`; `kvpn --version`.
- The password is stored only in the macOS Keychain; the KAIST ID and realm in `~/.config/kvpn/config.json`.
- Dropped from upstream: session inspection, the installer and release scripts, Linux support, the email/SMS choice prompt and the setting to replace another device's session automatically.
