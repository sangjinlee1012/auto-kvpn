# Requirements

A requirement here is a statement that the owner needs to hold for Auto KVPN to work as intended. This page set is the current active set, not a history. Each requirement has a stable number that is never reused, its reason, what implements it and what checks it. Version 0.4.0, which rebuilds the connection controller as an explicit state machine, is accepted against these pages.

Auto KVPN keeps one KAIST KVPN connection working on this Mac, without a person, from **Connect** until **Disconnect**.

## How the pages are organized

Requirements come in two tiers, because one flat list is too much to hold. The [program page](program.md) holds the requirements of the whole program. Each system has its own page with its own set. Rules that only review can judge are listed as conventions without a number on the program page.

Each page has one table with these columns:

- **Number**: a three-letter code and a number, never reused.
- **Requirement**: the statement, its reason (Why) and an example.
- **Implemented by**: the owning files.
- **Checked by**: a test, or one of the labels below.

In the tables, "Not yet" marks a requirement that 0.4.0 must implement. In "Checked by", "Partly:" names what a test covers and what it does not. "Review:" means that only a reader can judge the requirement, with the reason. "Not checked:" means that nothing checks it yet, and "Needs:" says what would check it.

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

## Open questions for the owner

1. **Replacing its own session before expiry.** Can the app sign in shortly before expiry and replace only its own session, to avoid the minute offline at renewal? Recommendation: research first, without building. Observe at one real expiry whether KAIST reports the app's own session as a conflict, and whether the conflict page identifies the session. Build it only if the app can prove the session is its own. [RNW-1](renewal.md) stays as written until then.
2. **Does KAIST ask to replace an ended session?** At a renewal after expiry, KAIST might still list the ended session. Recommendation: observe it at the first real expiry on 0.4.0. If KAIST asks, show Action required with the replace button, as today. Do not auto-confirm, because [SGN-7](sign-in.md) forbids silent replacement.
3. **How long a code is valid.** [SGN-6](sign-in.md) needs the measured validity of a KVPN code. Recommendation: record the arrival time and the accepted or rejected submission time of each code in Activity during the next manual entries. Until measured, show the end of the sign-in attempt (five minutes) as the deadline, labelled as the attempt's deadline.
4. **KAIST's idle limit.** [REC-2](recovery.md) is based on one observation (2 h 45 min of sleep). Recommendation: record the sleep length and resume outcome for each wake in Activity, and state the limit in the guide only once measured.
5. **Which readiness items count as problems.** Today automatic SMS and notifications are optional. The decision of 7 Dec makes them readiness items. Recommendation: all six items count toward "N problems", because unattended renewal ([PRG-2](program.md)) and announced renewal ([RNW-2](renewal.md)) depend on them. A person who chooses manual codes can turn automatic SMS off, and then the item shows "Off by choice" and is not a problem.
6. **Renewing as its own state.** [RNW-2](renewal.md) adds Renewing to the five states. Recommendation: make it a separate state of the 0.4.0 state machine, shown in the icon, panel and `status --json` (`"connection": "renewing"`). This changes the JSON values that agents read, so it needs your agreement as an interface change.
7. **Activity retention as a setting.** You asked that limits be "possibly configurable". Recommendation: keep 30 days and 1,000 entries fixed and visible. No use case has needed longer, and a setting adds a choice that every user must understand.
8. **Windows and lab members.** You asked about a Windows version to share with lab members. Recommendation: state it as out of scope for 0.4.0 and 1.0.0, and keep it as a separate backlog item after 1.0.0.
