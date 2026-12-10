# 8. Cross-cutting Concepts

Rules that hold across the building blocks: how causes become what the person reads, where secrets live and what root may do, the status view's design system, and the timing constants.

## Problems

Everything that stops, interrupts or holds a requested connection is one case of the closed enum `Problem` in [`Problem.swift`](../../macos/App/Problem.swift). A new cause is a new case, and the compiler then lists every derivation to complete. From each case the app derives:

- the **link** of the path it breaks: Network, Internet, KVPN server, Sign-in, Tunnel or KAIST.
- the one **sentence** the person reads, and the one **fix** the panel offers, such as *Open Network Settings…* or *Replace Other Session*.
- who moves the connection on while it holds it, the `Mover`: Auto KVPN alone, Auto KVPN or the person, or only the person. `Machine.mover` in [`ConnectionDisplay.swift`](../../macos/App/ConnectionDisplay.swift) is its one owner, because a phase such as a pause can hold any problem for the person.
- how long to wait before a **notification**.
- the **Activity cause** and **renewal issue** names it is saved under. These names are a stored format, so they stay stable when cases change.

| Link | Example cases |
| --- | --- |
| Network | no network, no address, asleep |
| Internet | captive portal, no DNS server, DNS not answering, internet unreachable |
| KVPN server | server unreachable, server not confirmed |
| Sign-in | no account, Keychain problem, unreadable settings, choice not saved, a sign-in failure (code needed, consent needed, account rejected, code timed out, page changed, and others), session expired before start |
| Tunnel | helper unanswered, helper incompatible, helper refused, a network failure reported by the helper |
| KAIST | KAIST silent through the tunnel |

An unknown cause stays unknown: an unclassified reply becomes an unexpected-error case with Retry, never a guessed fix.

## Secrets and privilege

| Secret | Where it lives | Never |
| --- | --- | --- |
| KAIST password | The login Keychain, and the app's memory while a connection is requested | In the machine, arguments, logs, Activity or status |
| Session cookie | The worker until it returns, the helper's memory, OpenConnect's standard input | In arguments, logs or status. On disk only in the hand-over file during an upgrade |
| SMS code | The worker, and the code event in the app, whose description is redacted | Saved anywhere |
| Mac administrator password | macOS's own prompt during install, repair and removal | Seen by the app |

The app reads Keychain with file-based Keychain interaction turned off, so a background read never opens a dialog. Only **Save** and **Allow Keychain Access** may. After the one read that macOS's dialog allows, **Allow Keychain Access** saves the item again from the running build, and replaces it when that is not enough, so that Allow and Always Allow both last (`allowPasswordAccess` in [`Credentials.swift`](../../macos/App/Credentials.swift)). A failed read is not a wrong password and never deletes the item. The app is signed locally without an Apple Team ID, so macOS appears to tie Keychain trust to each build, and a reinstall can lose silent access. The app therefore reads the password as soon as it adopts a session after an upgrade, and asks while the tunnel still works.

The helper's privilege is narrow. It accepts the fixed requests of the [helper protocol](05-building-block-view.md#the-helper-protocol) from the installing user's ID only, and the network hook only from a root peer that is its own OpenConnect process. The destination is fixed to `kvpn.kaist.ac.kr`. OpenConnect and its whole library chain are copied into the root-owned `/Library/PrivilegedHelperTools/local.auto-kvpn`, and it runs under the fixed sandbox profile [`Transport.sb`](../../macos/Helper/Transport.sb). The profile blocks Homebrew and user configuration, limits executable mappings to the installed runtime and macOS, and limits subprocesses to the network hook started through `/bin/sh` and the system shells it hands to. TLS trusts a root-owned snapshot of the macOS system roots taken at build time.

The transport log keeps OpenConnect's messages and the helper's network steps with the cookie, credentials, e-mail addresses, phone numbers and long digit runs removed ([`TransportLog.swift`](../../macos/Helper/TransportLog.swift)).

This is a single-user trust model. Any program running as the installing user can request connection changes through the command. It does not defend against a compromised user account or administrator. The sandbox uses Apple's deprecated `sandbox-exec`, because a local installation has no Developer ID provisioning. The build fails if the profile cannot load the runtime.

## Presence and the status view

Where the app appears is one preference, `AppPresence` in [`AppPresence.swift`](../../macos/App/AppPresence.swift): **Menu Bar**, **Dock and Window** or **Both**. Its decisions are pure functions of the choice: the activation policy (an accessory app without a Dock icon, or a regular app), whether the menu bar shield shows, and whether changing the choice opens or closes the status window. `PresenceApplier` applies them to AppKit and draws the state into the menu bar shield and the Dock icon. The bundle starts as an accessory (`LSUIElement`), so the menu bar choice never shows a Dock icon, and the applier turns the app regular at launch for the other two.

The panel and the window are two hosts of one SwiftUI view, `StatusView` in [`StatusPresenter.swift`](../../macos/App/StatusPresenter.swift), with one model. `StatusPresenter` reads one `StatusSnapshot` for both, carries out the clicks of both through the same check of what the person saw, and runs the statistics refresh only while one of them is visible. The panel has a fixed width and its content's height within the screen. The window opens at its content's height, can be made wider up to 800 points, not taller, keeps its frame as `StatusWindow`, and is hidden, not released, when closed, so closing it ends nothing. The Dock menu is `DockMenuItem`, enabled from `Display.actions` and acting through the same check. A terminate request asks first only while the app is in the Dock and the request is neither Quit and Disconnect nor macOS's own at logout, restart or shutdown, which carries a quit reason. Without a Dock icon a terminate request comes from macOS, such as System Settings' Quit & Reopen, and launchd starts the app again.

Every color the app draws is a role of `Palette` in [`Palette.swift`](../../macos/App/Palette.swift), such as `connected`, `attention` or `outline`, which resolves for the appearance it is drawn in from a light and dark pair or a system color. Views use only these roles and the system's `.primary` and `.secondary` styles, which `scripts/check-colors.py` enforces, and `tests/PaletteTests.swift` checks each role's contrast in both appearances. The **Appearance** preference, `AppearanceChoice` in `DisplayPreferences`, is applied in one place, the app delegate, which sets the app's appearance and the panel's. The menu bar shield is drawn with the same roles but resolved for the menu bar's own appearance, and the Dock badge always in the light one.

Every button's size and style is a role in [`Controls.swift`](../../macos/App/Controls.swift): `action` for a place's main actions and the links in a heading or a footer at the regular size, and `inlineAction` for a side action in a row of text at the small size. Each role also resets the font, so a button's title never takes the font of the text around it. Views set no control size, button style or button font of their own, which `scripts/check-controls.py` enforces.

Every text's font is a role of `TextRole` in [`Typography.swift`](../../macos/App/Typography.swift), such as `sectionHeading`, `sentence` or `note`, each built on a system text style with its weight and digit style fixed, and views give it with `.textRole(_:)`, which `scripts/check-text.py` enforces.

Windows and the panel take their content's size: Settings the chosen tab's (`SettingsLayout`), the panel and the status window the content's height, with their top edges in place. Every scrolling area is a `ScrollArea` in [`Scrolling.swift`](../../macos/App/Scrolling.swift), whose content stays clear of the scroller. Only unbounded lists and content taller than the screen (`ScreenRoom`) scroll, and `scripts/check-scrolling.py` fails on a scroll view elsewhere. [`Structure.swift`](../../macos/App/Structure.swift) owns slots that keep their size ([Nothing moves by itself](quality-scenarios/status.md#nothing-moves-by-itself)), feedback's lifetime and framed lists, and [`HandOff.swift`](../../macos/App/HandOff.swift) the return from a macOS dialog ([Back where you were after a macOS dialog](quality-scenarios/status.md#back-where-you-were-after-a-macos-dialog)).

A copy opened from Finder or Spotlight hands over to the login item, so the started app cannot tell that launch from a login by itself. The copy leaves an empty directory, `open-requested`, in the app's support folder, and the started app removes it as it reads it (`OpenRequest`). After the first check round, the window opens for that launch, and for any other launch only when the display shows Action required or `Readiness` has a problem.

## Timing

Views read the current time from one place, the environment's `ViewClock`: the live clock in the app, and one fixed moment where `render-views.sh` draws them, so a picture changes only when its view does.

| Constant | Value | Reason |
| --- | --- | --- |
| Helper status poll | 10 s while awake | Notices a stopped transport soon, at little cost |
| Helper counted as unanswered | 3 polls in a row (30 s) | A loaded Mac can delay one reply |
| KAIST probe | every 60 s, one recheck after 10 s | A dead tunnel is noticed within about seventy seconds, and one lost reply changes nothing |
| KAIST probe budget | 5 s for all DNS servers, each question sent up to three times | One UDP datagram can be lost |
| Retry delays | 2, 5, 10, 20, then 30 s | Fast first retries, and a cap so a down server is retried twice a minute |
| Sign-in attempt | 300 s | Long enough to notice a notification and type a code, short enough that a stuck sign-in cannot hold a renewal. The code deadline is the same. |
| Notification delay | at once when only the person can act, 60 s for a local network problem, 180 s for an unreachable KVPN server, 300 s for an outage without a known cause while online | A dock or Wi-Fi often settles within a minute, and a server's maintenance can last minutes |
| Route comparison | The first server's share of the 5 s probe budget, per path | As the routine check asks, and bounded |
| Transport stop | SIGKILL after 8 s | OpenConnect must not hold the helper |
| Route cleanup pass | starts deletions for at most 8 s | The helper's lock and launchd's ten-second exit limit are not held up. Routes not reached stay in the journal. |
| Logout request | 15 s | Its own limit, separate from the transport's stop |
| Socket replies | 10 s, 60 s for the network hook | A hook may be installing many routes |
| Hand-over file | at most 10 minutes old | The installer starts the new helper within seconds |
| History and samples | 24 hours, at most 1,440 samples, 4,096 intervals and 4,096 event ticks | A day of one-minute samples, bounded memory |
