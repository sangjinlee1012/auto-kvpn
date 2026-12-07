# Requirements

Auto KVPN keeps one KAIST KVPN connection working on this Mac, without a person, from **Connect** until **Disconnect**.

A requirement here is a statement that the owner needs to hold for Auto KVPN to work as intended. If every requirement holds, the program does what the owner wants. The pages hold the current set. Each requirement has a stable number that is never reused, its reason, an example and what checks it.

## How the pages are organized

Requirements come in two tiers, because one flat list is too much to hold. The [program page](program.md) holds the requirements of the whole program and the conventions that only review can judge. Each system has its own page with its own set.

Each page has one table with three columns:

- **Number**: the page's three-letter code and a number, never reused.
- **Requirement**: the statement in bold, then its reason (Why) and an example.
- **Checked by**: what shows that the requirement holds. One or more of:
  - a link to a test file. The tests in that file that check the requirement name its number: `/// Checks SGN-3.` above a Swift test, or a docstring that starts with `Checks SGN-3.` in Python.
  - a link to a live check in the [development guide](../development.md#live-checks), for what only the installed app on a real network can show.
  - **Review:** what a reader judges, when no program can.
  - **Not checked yet:** what is missing, and what would check it.

[scripts/check-docs.py](../../scripts/check-docs.py) checks this format, the links and the numbers that tests name.

## Pages

| Code | Page | Scope |
| --- | --- | --- |
| PRG | [Program](program.md) | The whole program, and its conventions. |
| SGN | [Sign-in and SMS codes](sign-in.md) | Sign-in and SMS codes, because the code exchange is the one step that can need a person. |
| RNW | [Renewal](renewal.md) | Session renewal, because the ten-hour session end is the one planned interruption. |
| REC | [Recovery](recovery.md) | Recovery from sleep, network moves and failures, which are unplanned interruptions. |
| NET | [Network setup](network.md) | The helper's routes and DNS, which change the Mac's network as root. |
| RDY | [Readiness and Setup](readiness.md) | Readiness and Setup, everything the app needs from the Mac and the iPhone. |
| STA | [Status and history](status.md) | Status, notifications and history, everything the person sees. |
| INS | [Installation](installation.md) | Installation, upgrade and removal. |
| CLI | [Command line and agents](command-line.md) | The `auto-kvpn` command used by agents and scripts. |

## Facts still to measure live

These shape requirements but are not known yet. Each is measured during normal use, and the requirement that depends on it changes only once it is measured.

1. **Does KAIST ask to replace an ended session?** At a renewal after expiry, KAIST might still list the ended session. If it asks, the app shows Action required with the replace button, never an automatic confirmation ([SGN-7](sign-in.md)).
2. **Can the app replace only its own session before expiry?** If KAIST's conflict page identifies the app's own session, renewal could avoid the minute offline. Nothing is built for this until it is observed. [RNW-1](renewal.md) holds until then.
3. **How long a KVPN code is valid.** A new request invalidates the earlier code ([SGN-4](sign-in.md)), but how long an unused code stays valid is not known. Activity records when each code arrived and when it was accepted or rejected. Until it is measured, the deadline shown is the end of the sign-in attempt ([SGN-6](sign-in.md), [SGN-9](sign-in.md)).
4. **KAIST's idle limit during sleep.** Activity records each sleep's length and whether the session survived it. [REC-2](recovery.md) rests on one observation: KAIST ended a session during 2 h 45 min of sleep.
5. **What KAIST answers to a code request.** The reply when KAIST accepts the request and sends a text, and the reply when it sends nothing, are measured from the redacted reply Activity saves with each sign-in ([SGN-10](sign-in.md)). Until both are known, only unambiguous signs count as a refusal ([SGN-11](sign-in.md)), and a missing text names both causes ([SGN-12](sign-in.md)).
