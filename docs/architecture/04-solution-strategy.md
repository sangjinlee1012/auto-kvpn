# 4. Solution Strategy

The few choices everything else follows from, by quality goal from [chapter 1](01-introduction-and-goals.md#quality-goals).

| Goal | Approach | Details |
| --- | --- | --- |
| Unattended | One connection machine decides everything from events and the clock, resumes a held session before any new sign-in, and renews only when KAIST ends the session. The SMS code is read from Messages. | [The connection machine](05-building-block-view.md#white-box-the-connection-machine), [Renew only when KAIST ends the session](decisions/0004-renew-only-when-kaist-ends-the-session.md) |
| Never silent, never false | What every surface shows is one pure function of the machine, and every cause of a held connection is one case of a closed set with its sentence, fix and mover. | [Problems](08-cross-cutting-concepts.md#problems), [Decide in one pure connection machine](decisions/0005-decide-in-one-pure-connection-machine.md) |
| The Mac's network is left as it was | The root helper installs only the routes and DNS the gateway asks for, journals them, and removes exactly those. | [The helper's network changes](05-building-block-view.md#the-helpers-network-changes) |
| Secrets stay secret, narrow privilege | The app decides and holds the password. The root helper accepts only fixed operations and runs OpenConnect sandboxed. | [Split privilege between the app and a fixed-operation helper](decisions/0002-split-privilege-between-the-app-and-a-fixed-operation-helper.md), [Secrets and privilege](08-cross-cutting-concepts.md#secrets-and-privilege) |
| Light | One timer at the machine's next deadline, statistics only while a status view is visible, and bounded history. | [Timing](08-cross-cutting-concepts.md#timing) |

Organizational choices: a local build with no prebuilt download ([Build locally, ship no binary](decisions/0003-build-locally-ship-no-binary.md)),
offline tests with stand-ins for every outside system, and [live checks](../developer/live-checks.md) for what
only a real network shows.
