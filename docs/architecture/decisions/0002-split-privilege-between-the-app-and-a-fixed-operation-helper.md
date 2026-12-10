---
status: accepted
date: 2026-12-03
---

# Split privilege between the app and a fixed-operation helper

Reconstructed on 2026-12-10 from the documentation of version 1.0.2. The decision was made for version 0.2.0.

## Context and Problem Statement

Starting a tunnel and changing routes and DNS need root. Deciding when to connect, holding the password and
talking to the person do not.

## Considered Options

- One privileged app.
- A user app that decides everything, and a root helper that only carries out fixed operations.

## Decision Outcome

Chosen: the split. The menu app runs as the user and decides. The root helper accepts only the fixed requests of
the [helper protocol](../05-building-block-view.md#the-helper-protocol) from the installing user, owns the one
OpenConnect process, routes and DNS, and decides nothing about when to connect. No request can name an
executable, script, destination, route or process.

### Consequences

- Good: a flaw in the app cannot make root run arbitrary commands, and the password never reaches root.
- Good: the helper can keep a session while the app restarts or is upgraded.
- Bad: two programs of one build must agree, so the helper protocol is versioned and a helper of another build
  is reported as **Reinstall needed**.
