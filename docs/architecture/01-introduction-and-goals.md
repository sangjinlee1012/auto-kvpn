# 1. Introduction and Goals

Auto KVPN keeps one KAIST VPN (KVPN) connection working on a Mac, without a person, from **Connect** until
**Disconnect**. It is for KAIST members who reach KAIST hosts from a Mac, such as over SSH, and do not want to
reconnect and type SMS codes by hand.

## Requirements Overview

The essential tasks, each explained for users in the [usage guide](../user/usage.md):

| Task | What Auto KVPN does |
| --- | --- |
| Stay connected | After **Connect** it signs in, restores the connection after sleep and network moves, and renews the session at KAIST's ten-hour limit, until **Disconnect**. |
| Supply the SMS code | It reads the code that the iPhone forwards to Messages on this Mac, and accepts a typed code at any time. |
| Show what is happening | The menu bar shield, the status panel or window, notifications and the history say what the connection does and who must act. |
| Serve scripts and agents | The `auto-kvpn` command connects, disconnects and reports the status as JSON. |
| Install, upgrade and remove | One installer builds and installs the app. An upgrade keeps the KAIST session. |

Every quality requirement is a scenario in [chapter 10](10-quality-requirements.md).

## Quality Goals

The five goals that shape the architecture most, in order. Each links its scenario.

| Priority | Goal | Scenario |
| --- | --- | --- |
| 1 | **Unattended.** When the Mac is ready, connecting, renewing and recovering need no person. | [Unattended](quality-scenarios/program.md#unattended) |
| 2 | **Never silent, never false.** Every interruption and failure is visible, and nothing is shown as working that is not. | [Never silent, never false](quality-scenarios/program.md#never-silent-never-false) |
| 3 | **The Mac's network is left as it was.** Only routes and DNS that Auto KVPN created are changed, and they are removed with the tunnel. | [The Mac's network is left as it was](quality-scenarios/program.md#the-macs-network-is-left-as-it-was) |
| 4 | **Secrets stay secret, and privilege stays narrow.** The password, cookie and codes never reach logs or disk, and root does only fixed operations. | [Secrets stay secret](quality-scenarios/program.md#secrets-stay-secret), [Narrow privilege](quality-scenarios/program.md#narrow-privilege) |
| 5 | **Light.** Little CPU, memory and battery while idle and connected. | [Light](quality-scenarios/program.md#light) |

## Stakeholders

Who needs these pages, and for what. What each needs from the program is in the goals above and in
[chapter 10](10-quality-requirements.md).

| Role | Contact | Expectations of this documentation |
| --- | --- | --- |
| A KAIST member using Auto KVPN | [GitHub Issues](https://github.com/sangjinlee1012/auto-kvpn/issues) | The [user guides](../README.md#user-guides) and the [compatibility page](../user/compatibility.md) say what works, what is tested, and what to do when something fails. Chapter 11 names the limits that come from KAIST and macOS. |
| The maintainer | The repository's owner | Chapters 9 and 11 keep the reasons and risks, so that a decision can be revisited and a release reviewed. |
| A contributor | Pull requests | Chapters 5, 6 and 8 show where a change belongs, and chapter 10 what it must keep true. |
| An AI coding agent working on the code | `AGENTS.md` | The same as a contributor, found from `AGENTS.md`, with the invariants that protect a real KAIST session. |
| KAIST, which runs the VPN | KAIST's IT service | [Chapter 3](03-context-and-scope.md) shows exactly how Auto KVPN uses the sign-in and the gateway. |
