# Auto KVPN agent rules

Rules for every agent working in this repository. The global rules in `~/.agents/AGENTS.md`
apply too, and this file sharpens them for Auto KVPN. There is no CLAUDE.md, because one at the
root would stop Claude Code from reading nested AGENTS.md files.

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
- Work in progress: the working-state store (`working-state` skill). The design and plan of a
  change in progress live there, not in `docs/`, because the pages describe only the system as
  it is.

## Invariants

- **The owner's connection is live.** The installed app keeps the owner's real KAIST session,
  so an agent never installs, disconnects, renews or reinstalls it without the owner's yes in
  the thread, because each costs the owner an SMS or an interrupted SSH session.
- **No SMS from tests.** Offline tests use stand-ins for KAIST, Messages and the helper, and a
  claim about KAIST behaviour is labelled live only after a live check, because KAIST's replies
  are known only from observation.
- **Secrets never reach the repository, logs or reports**, because the repository is public on
  GitHub. That covers the KAIST password, cookies, SMS codes and the owner's phone number.

## Process

- **The agent decides.** The owner delegated every decision of this project to the agent on
  8 Dec 2026, so that work does not wait for the owner. The agent decides each by the global
  rules, records it in the working state and reports it in one line. The owner's own yes is
  still needed for what touches the live connection (above) and for what the global rules
  reserve to the owner's own words.
- Work lands directly on `main`, without pull requests, after `./scripts/test.sh` and
  `./scripts/build.sh` pass on the final commit, because the project has one developer and a
  pull request would only add a step.
- A task branch `claude/<task>` lives in a worktree under `~/worktrees/auto-kvpn/<task>/`.
- Each change adds its line under Unreleased in `CHANGELOG.md` in the same commit.
