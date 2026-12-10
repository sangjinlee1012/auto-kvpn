---
status: accepted
date: 2026-11-28
---

# Use OpenConnect's nc protocol

Reconstructed on 2026-12-10 from the documentation of version 1.0.2. The decision was made for version 0.1.0.

## Context and Problem Statement

KAIST's VPN gateway is Ivanti. Auto KVPN needs an open-source transport that it can run as root under a fixed
sandbox and drive without a person.

## Considered Options

- Ivanti's own client, which Auto KVPN cannot drive unattended.
- OpenConnect with its experimental `nc` (Juniper Network Connect) protocol, which KAIST's gateway accepts.

## Decision Outcome

Chosen: OpenConnect with `nc`, copied from Homebrew into the helper's root-owned folder at build time, with the
helper as its network hook.

### Consequences

- Good: an open, scriptable transport whose routes and DNS the helper controls.
- Bad: the protocol is experimental, and an OpenConnect or gateway change can break it. Updating OpenConnect
  means repeating the live checks ([Releasing](../../developer/releasing.md#updating-dependencies)).
