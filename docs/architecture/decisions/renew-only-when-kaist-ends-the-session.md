---
status: accepted (reconstructed)
---

# Renew only when KAIST ends the session

## Context and problem statement

A KAIST session lasts at most ten hours. Ending it early and signing in again would let Auto KVPN choose the
moment of the interruption.

## Considered options

- Log out before expiry and sign in again at a chosen time.
- Keep the session until KAIST ends it, then sign in again without a logout.

## Decision outcome

Chosen: keep it until KAIST ends it, because a logout before expiry makes KAIST report a conflicting session at
the next sign-in, which needs the person each time. **Renew Session…** stays available for a person who wants a
fresh ten hours. See [Renew at the session's natural end](../quality-scenarios/renewal.md#renew-at-the-sessions-natural-end).

### Consequences

- Good: renewal needs no person when the code is read from Messages.
- Bad: the VPN is offline for about a minute at a moment KAIST chooses, which can break open SSH sessions.
- Open: whether KAIST lets an app replace only its own session early is not known
  ([Risks](../11-risks-and-technical-debts.md#facts-not-known-yet)).
