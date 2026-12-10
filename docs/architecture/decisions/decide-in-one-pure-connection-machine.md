---
status: accepted (reconstructed)
---

# Decide in one pure connection machine

## Context and problem statement

Sign-in, renewal, recovery, sleep, network moves and the person's controls all change one connection, often at
once, and late replies arrive after the state has moved on.

## Considered options

- Decisions spread over callbacks and timers.
- One value, `Machine`, with one function `handle(event, at:) -> [Effect]` that changes the state and returns the
  work to do, and a runner that performs it.

## Decision outcome

Chosen: one pure machine. See [The connection machine](../05-building-block-view.md#white-box-the-connection-machine).

### Consequences

- Good: a test checks any decision without a helper, a worker or a timer, and a test explores every state the
  connection reaches.
- Good: every surface reads one derived `Display`, so they cannot disagree.
- Bad: every new input must become an event and every new action an effect, even a small one.
