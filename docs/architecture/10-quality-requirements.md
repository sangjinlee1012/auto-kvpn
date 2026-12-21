# 10. Quality Requirements

What must hold for Auto KVPN to work as its users intend. If every scenario holds, the program does what they
need. The five most important are the [quality goals](01-introduction-and-goals.md#quality-goals).

## Quality Requirements Overview

By category of arc42's quality model [Q42](https://quality.arc42.org), with the scenario pages that hold each.

| Category | Means here | Scenarios |
| --- | --- | --- |
| Reliable | Connected until Disconnect, through sleep, moves, renewal, restarts and upgrades | [The whole program](quality-scenarios/program.md), [Renewal](quality-scenarios/renewal.md), [Recovery](quality-scenarios/recovery.md), [Installation](quality-scenarios/installation.md) |
| Operable | No person needed when the Mac is ready, and the one action named when one is | [Sign-in and verification codes](quality-scenarios/sign-in.md), [Readiness and Setup](quality-scenarios/readiness.md) |
| Usable | Every state says what happens and who moves it on, in plain words | [Status and history](quality-scenarios/status.md) |
| Secure | Secrets never leave their place, and root does only fixed operations | [The whole program](quality-scenarios/program.md), [Network setup](quality-scenarios/network.md) |
| Safe | The Mac's network is left as it was | [Network setup](quality-scenarios/network.md) |
| Efficient | Light while idle and connected | [The whole program](quality-scenarios/program.md) |
| Suitable | A fixed command for scripts and agents | [Command line and agents](quality-scenarios/command-line.md) |

## Quality Scenarios

Each scenario is a row: what must hold, in bold, then why (Why) and an example, and in its second column what
checks it: a test file, a [live check](../developer/live-checks.md), **Review:** for what only a reader can
judge, or **Not checked yet:** with what would check it. Other pages link a scenario by its title.

| Page | Scope |
| --- | --- |
| [The whole program](quality-scenarios/program.md) | What holds everywhere. |
| [Sign-in and verification codes](quality-scenarios/sign-in.md) | The code exchange, the one step that can need a person. |
| [Renewal](quality-scenarios/renewal.md) | The ten-hour session end, the one planned interruption. |
| [Recovery](quality-scenarios/recovery.md) | Sleep, network moves and failures, the unplanned interruptions. |
| [Network setup](quality-scenarios/network.md) | The helper's routes and DNS, which change the Mac's network as root. |
| [Readiness and Setup](quality-scenarios/readiness.md) | Everything the app needs from the Mac and the iPhone. |
| [Status and history](quality-scenarios/status.md) | Everything the person sees. |
| [Installation](quality-scenarios/installation.md) | Installation, upgrade and removal. |
| [Command line and agents](quality-scenarios/command-line.md) | The `auto-kvpn` command. |
