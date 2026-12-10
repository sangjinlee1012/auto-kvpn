---
status: accepted (reconstructed)
---

# Use OpenConnect's nc protocol

## Context and problem statement

KAIST's VPN gateway is Ivanti. Auto KVPN needs an open-source transport that it can run as root under a fixed
sandbox and drive without a person.

## Considered options

- Ivanti's own client, which Auto KVPN cannot drive unattended.
- OpenConnect with its experimental `nc` (Juniper Network Connect) protocol, which KAIST's gateway accepts.

## Decision outcome

Chosen: OpenConnect with `nc`, copied from Homebrew into the helper's root-owned folder at build time, with the
helper as its network hook.

### Consequences

- Good: an open, scriptable transport whose routes and DNS the helper controls.
- Bad: the protocol is experimental, and an OpenConnect or gateway change can break it. Updating OpenConnect
  means repeating the live checks ([Releasing](../../developer/releasing.md#updating-dependencies)).
