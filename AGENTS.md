# Auto KVPN agent rules

Rules for every agent working in this repository. There is no CLAUDE.md, because one at the root
would stop Claude Code from reading nested AGENTS.md files.

## Where things are

- What the program must do: `docs/requirements/index.md`, one program page and one page per
  system. A change is accepted against these pages, and an agreed decision changes them in the
  same commit.
- How it is built: `docs/architecture.md`. How it is checked: `docs/development.md`, which also
  lists the project's tools, and `docs/live-checks.md` for what only the installed app can show.
- Source: the app, helper and command in `macos/`, the sign-in worker in `signin/`, tools in
  `scripts/`, tests in `tests/`. The root holds no source or script, which `scripts/check-docs.py`
  enforces, so that a reader sees the project's shape at once.
- Users' guides: `docs/installation.md`, `docs/usage.md`, `docs/recovery.md`.
- Work in progress: the design and plan of a change stay out of `docs/`, because the pages
  describe only the system as it is.

## Invariants

- **An installed app holds a real KAIST session.** An agent never installs, disconnects, renews
  or reinstalls Auto KVPN on a Mac without that Mac's user's yes, because each costs an SMS code
  or interrupts SSH sessions.
- **No SMS from tests.** Offline tests use stand-ins for KAIST, Messages and the helper, and a
  claim about KAIST behavior is labeled live only after a live check, because KAIST's replies
  are known only from observation.
- **Secrets never reach the repository, logs or reports**, because the repository is public on
  GitHub. That covers the KAIST password, cookies, SMS codes and phone numbers.

## Process

- A change lands on `main` after `./scripts/test.sh` and `./scripts/build.sh` pass on its final
  commit. Outside contributions come as pull requests, which CI checks with `scripts/test.sh`.
- Each change adds its line under Unreleased in `CHANGELOG.md` in the same commit.
