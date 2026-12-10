---
status: accepted
date: 2026-12-03
---

# Build locally, ship no binary

Reconstructed on 2026-12-10 from the documentation of version 1.0.2. The decision was made for version 0.2.0.

## Context and Problem Statement

Auto KVPN runs a root helper and reads the Keychain and Messages. A downloadable app would need an Apple
Developer ID to be signed and notarized, and would redistribute OpenConnect and its libraries.

## Considered Options

- A notarized download, signed with a paid Apple Developer ID.
- A build on each user's Mac, signed with a local identity.

## Decision Outcome

Chosen: a build on each user's Mac. `scripts/install.sh` builds, signs with the **Auto KVPN Local Signing**
identity and installs. No paid membership is needed, and the repository distributes no binaries.

### Consequences

- Good: no membership, and no redistribution of OpenConnect's binaries.
- Bad: macOS ties Keychain trust to each build, so a reinstall can lose silent password access. The app reads
  the password as soon as it adopts a session after an upgrade, and asks while the tunnel still works.
- Bad: without Developer ID provisioning the transport's sandbox uses the deprecated `sandbox-exec`, which a
  future macOS may remove.
- Bad: each user needs the Command Line Tools and Homebrew, and a tag selects source, not identical binaries.
