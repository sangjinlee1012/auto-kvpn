---
status: accepted
date: 2026-12-09
---

# Decide in one pure connection machine

Reconstructed on 2026-12-10 from the documentation of version 1.0.2. The decision was made for version 1.0.0.

## Context and Problem Statement

Sign-in, renewal, recovery, sleep, network moves and the person's controls all change one connection, often at
once, and late replies arrive after the state has moved on.

## Considered Options

- Decisions spread over callbacks and timers.
- One value, `Machine`, with one function `handle(event, at:) -> [Effect]` that changes the state and returns the
  work to do, and a runner that performs it.

## Decision Outcome

Chosen: one pure machine. See [The connection machine](../05-building-block-view.md#white-box-the-connection-machine).

### Consequences

- Good: a test checks any decision without a helper, a worker or a timer, and a test explores every state the
  connection reaches.
- Good: every surface reads one derived `Display`, so they cannot disagree.
- Bad: every new input must become an event and every new action an effect, even a small one.
