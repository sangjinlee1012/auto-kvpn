# Auto KVPN agent rules

Rules for every agent working in this repository. There is no CLAUDE.md, because one at the root
would stop Claude Code from reading nested AGENTS.md files.

## Where things are

- What the program must do: the quality scenarios of `docs/architecture/10-quality-requirements.md`, one page
  per part in `docs/architecture/quality-scenarios/`. A change is accepted against them, and an agreed decision
  changes them in the same commit.
- How it is built and why: `docs/architecture/`, the twelve arc42 chapters, with decision records in
  `docs/architecture/decisions/`. Known risks and open facts: chapter 11.
- How it is checked and released: `docs/developer/development.md`, which also lists the project's tools,
  `docs/developer/releasing.md`, and `docs/developer/live-checks.md` for what only the installed app can show.
- What it is tested on: `docs/user/compatibility.md`, which every release updates.
- Source: the app, helper and command in `macos/`, the sign-in worker in `signin/`, tools in
  `scripts/`, tests in `tests/`. The root holds no source or script, which `scripts/check-docs.py`
  enforces, so that a reader sees the project's shape at once.
- Users' guides: `docs/user/`.
- Work in progress: the design and plan of a change stay out of `docs/`, because the pages
  describe only the system as it is. A decision, once made, becomes a record in `docs/architecture/decisions/`.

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
