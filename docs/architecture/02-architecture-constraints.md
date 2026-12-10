# 2. Architecture Constraints

What the design must work within. The [compatibility page](../user/compatibility.md) owns which versions are
tested.

## Technical constraints

| Constraint | Why it binds |
| --- | --- |
| macOS only | The app reads Messages, the login Keychain and macOS network settings, and runs under launchd. |
| KAIST's gateway is Ivanti, reached with OpenConnect's experimental `nc` (Juniper Network Connect) protocol | It is the protocol the gateway accepts from an open-source client. See [Use OpenConnect's nc protocol](decisions/0001-use-openconnect-nc-protocol.md). |
| KAIST's web sign-in with an SMS one-time code | There is no API. The sign-in follows the pages a browser sees, which KAIST can change. |
| The SMS reaches the Mac only through iPhone Text Message Forwarding | Automatic codes need forwarding and Full Disk Access to read the Messages database. |
| A local build, signed without an Apple Team ID | No paid Apple Developer membership. Keychain trust is tied to each build, and the transport's sandbox uses the deprecated `sandbox-exec`. See [Build locally, ship no binary](decisions/0003-build-locally-ship-no-binary.md). |
| Swift, with Python for the sign-in worker | The app, helper and command are native. The sign-in worker is Python, which the build records and runs. The minimum version is in the [installation guide](../user/installation.md#requirements). |
| OpenConnect and its libraries come from Homebrew | The build copies them into a root-owned folder, so the installed app does not depend on Homebrew afterwards. |

## Organizational constraints

| Constraint | Why it binds |
| --- | --- |
| One maintainer | Every routine, check and page must be cheap to keep true. |
| A public repository under the MIT license | Secrets never reach the repository, logs or reports. OpenConnect's own licenses apply to a build that is passed on. |
| Unattended use must fit KAIST's rules | Each user checks this for their own account. Auto KVPN uses the sign-in no more often than a person would. |
| No SMS from tests | Offline tests use stand-ins for KAIST, Messages and the helper. A claim about KAIST behavior is live only after a [live check](../developer/live-checks.md). |

## Conventions

| Convention | Where it is written |
| --- | --- |
| Semantic versioning, the git tag as the one version, a changelog line under Unreleased with each change | [Releasing](../developer/releasing.md) |
| Versioned stored formats, refused by major version | [Versions and formats](../developer/releasing.md#versions-and-formats) |
| Plain user text, readable values, honest limits | [Conventions](../developer/development.md#conventions) |
| Architecture in arc42, decisions as records | This folder, and [9. Architecture Decisions](09-architecture-decisions.md) |
