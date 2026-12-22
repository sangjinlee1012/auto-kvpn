# Changelog

## Unreleased

## 1.2.0 — 2026-12-22

- **New state icons.** The menu bar, the status headline and the Dock badge show a sign for each state: a chain link when connected, a power symbol when off, three dots for connecting, a circular arrow for renewing, a clock for waiting, a question mark where you can help and a triangle with an exclamation mark where you must act. Blue now marks the states Auto KVPN moves on alone. Every state has its own symbol, also in **Monochrome**, and the menu bar icon is larger and keeps one width.
- **Settings → General → Connection Symbol** chooses how Connected and Off look, from six pairs, and General shows every state's icon with its name in the chosen colors and symbols.
- The history bar uses the icon's colors: time that Auto KVPN recovered alone is blue, and time that you could have helped with is amber and named **You can help**. **Awaiting your action** is now **Action required**, as in the headline.
- **Email codes.** **Settings → Setup → Verification code** replaces the **Automatic SMS** switch with one choice: **SMS, Automatic**, **SMS, Typed** (the switch turned off) or **Email, Typed**, with which KAIST sends each code to your KAIST account's email address and you type it. Auto KVPN reads no mail. The choice applies from the next sign-in or renewal. Based on a contribution by Dongju Choi. Not yet confirmed against KAIST.
- **Send Code by Email.** Where a text did not come, during the code wait once you are asked to type and after a sign-in that ended on its code request, the status offers **Send Code by Email**: one new sign-in whose code comes by email. The setting stays as it is. Not yet confirmed against KAIST.
- Sentences that hold for a code by text or by email say "code" or "verification code" instead of "SMS", such as "Verifying the code." and Activity's "Code request began".
- KAIST's reply to a code request, kept in Activity as its shape, no longer keeps a text that holds an at sign, so an email address cannot be saved.
- `preferences.json` is format 2.2, which holds the code's delivery. Versions 1.0.0 to 1.1.0 read it as the automatic SMS code.
- Developers: the sign-in worker's request holds `delivery` in place of `automatic_sms`, and its event before the code request is `requesting-code`.
- **Replace Other Session** answers KAIST's form completely: it selects the listed session and sends the form to the address it names. Before, a form that lists sessions was sent without a selection, which probably left the other session in place. This is not yet confirmed against KAIST. **Recent Diagnostic Messages** names the form's fields, never their values.

## 1.1.0 — 2026-12-10

- Developers: the checks workflow uses `actions/checkout` 7.0.1 and `actions/setup-python` 7.1.0, from Dependabot.
- Setup's **KAIST password** row no longer replaces its description with the result of **Allow Keychain Access…** for a minute, which left a blank line. The row's state shows the result, and Account still says it.
- The status and Setup no longer show "Installation complete", and the status no longer adds install-only hints such as "Choose Connect when you’re ready.". The note disappeared when any window closed. The installer's **Ready** and Setup, which still opens after each installation, confirm it.
- Developers: `./scripts/render-views.sh` draws every view at one fixed moment, 10:20 on 9 December 2026, in Seoul's time zone and US English, so drawing unchanged views again gives the same files. Views read the time from their environment's `ViewClock`, and `scripts/check-clock.py` keeps them on it.
- The status shows each cause once. When the state already names a problem and offers its fix, such as **Helper stopped** with **Restart Helper…** or a renewal that needs Keychain access, Setup's group no longer repeats it in other words. **Setup required** now offers its fix, such as **Open Account Settings…**, in the action row under the state.
- The guide [Reading the status](docs/user/status.md) is a page of its own, split from [Using Auto KVPN](docs/user/usage.md), and is part of the built-in help. The guides' pictures have descriptions for screen readers.
- Developers: decision records are numbered `NNNN-title.md` in the order the decisions were made, as MADR's own are. Record 0000 states how records are named, numbered and changed, and what is recorded. `scripts/check-docs.py` checks names, numbers, statuses, sections, supersede links and chapter 9's table.
- The usage guide and the built-in help show pictures of the status and Setup, and name the status's parts from top to bottom. The pictures are drawn from the app's own views by `./scripts/render-views.sh --docs`, which each release runs.
- The status shows Setup only when it has a problem, as a group of its own between the connection and History, with a warning sign and the fix, such as "Setup · 1 problem: Notifications off" with **Allow Notifications**. "Setup · Ready" no longer sits under the connection's buttons.
- The README says what Auto KVPN is tested on, with a link to the new [compatibility and maintenance](docs/user/compatibility.md) page: the versions tested live and offline, when KAIST's sign-in last worked, what is untested, and who maintains it. Each release updates the page, and `scripts/check-release.sh` refuses a release that did not.
- A security policy says how to report a vulnerability privately, and a problem form on GitHub Issues asks for the versions.
- The usage guide names **About** at the bottom of the status, where 1.0.2 moved it, instead of the **More actions** menu.
- Developers: the documentation has three parts, `docs/user/`, `docs/developer/` and `docs/architecture/`. The architecture follows the arc42 template, version 9: twelve chapters, with decision records in `docs/architecture/decisions/`. The requirement pages with their codes, such as `SGN-3`, became quality scenarios in chapter 10, linked by title, and the codes are gone from the code's comments and the tests. `scripts/check-docs.py` checks the twelve chapters, that every page is reachable from the README, and that the README's status names the release the compatibility page was updated for.
- Developers: the Checks workflow also runs every week, and on `macos-latest` beside `macos-15`. Dependabot proposes updates to the pinned GitHub Actions.
- Developers: the architecture chapters follow the sections that the arc42 template 9.1.3-EN names: Requirements Overview, Quality Goals and Stakeholders in chapter 1, Business and Technical Context in chapter 3, the whitebox and level 2 in chapter 5, the infrastructure levels in chapter 7, and the overview and scenarios in chapter 10. `scripts/check-docs.py` checks them.
- Developers: the routing test that a status request is answered while the network hook configures its routes holds the hook after its first route until the answer has come, instead of relying on 46 routes taking 70 ms each. It failed on a busy CI runner when the hook finished first.

## 1.0.2 — 2026-12-09

The interface carries what a sentence used to: each control is named by what it does or costs, each state says who moves it on, and a test visits every state the connection can reach. It also connects on IPv6-only networks with translation, such as a phone hotspot. `auto-kvpn status --json` is format 1.1, which adds the optional `mover` field.

- The connected status says which traffic uses the VPN in plain words: "Only KAIST sites use the VPN" instead of "KAIST traffic only", and "All internet traffic uses the VPN, except over IPv6" instead of "All IPv4 traffic through KVPN", because the tunnel carries IPv4 only.
- A system helper that does not answer is headed **Helper stopped** with "Auto KVPN's system helper is not answering, so the connection cannot be changed or checked." Its button is **Restart Helper…**, named for what it does (`status --json` keeps `repair-helper`). A helper of another version is headed **Reinstall needed** and names the command, `./scripts/install.sh`. While the helper is silent or of another version, Connect, **Renew Session…** and the end control are not offered, and the quit control still names what quitting ends.
- The SMS code wait says what happens: "Waiting for the SMS code from KAIST. Auto KVPN reads it by itself when it reaches this Mac, usually within 20 s. You can also type it." After 20 s the headline is **Waiting for the SMS code** with "The code has not reached this Mac yet. Auto KVPN keeps reading until 14:32:10. You can type it from your iPhone at any time." A code typed after that which KAIST accepts turns Setup's **SMS code delivery** red with "This Mac did not receive that code. Check Text Message Forwarding on your iPhone." until a later text arrives.
- The headline says who moves the connection on. **Action required**, now red, appears only when nothing moves without you. A state that may end by itself while you can help names what it waits for, in amber, such as **Waiting for the SMS code**, **Helper stopped** or **Waiting for network sign-in**, and shows its automatic retry. The menu bar shield, the Dock badge, the history and notifications follow. `status --json` adds `mover` (`settled`, `app`, `app-or-person`, `person`) in format 1.1, and `connection` keeps its values: such a state reports `waiting`. A renewal finished by a typed code counts as after your action.
- The status's last row shows **About** and the quit control directly, in place of the **…** menu. The quit control is named by what quitting ends, **Quit and Disconnect**, **Quit and Cancel Sign-in** or **Quit**, and a quit that ends something asks first.
- The status no longer shows "Updated …" and "Statistics refresh every … s" above its last row. Its values are current while it shows, the refresh interval is in **Settings → General**, and a helper that does not answer is a state of its own.

- The tunnel comes up on an IPv6-only network with NAT64, such as a phone hotspot of a Korean carrier, where OpenConnect reaches the KVPN server at an IPv6 address such as `64:ff9b::8ff8:75a5`. The helper refused that address with "unsupported network configuration". It now takes the server's address in either family, validated as strictly as before, and installs no server route for a server reached over IPv6, because every route it installs is IPv4 (NET-7).
- The path check works on a network without its own IPv4, such as a phone hotspot with NAT64. It counts the network's IPv6 address as its address, resolves names in both families and connects in the family the network offers first, trying the other 250 ms later as Happy Eyeballs does, so a working hotspot is no longer reported with "No answer from captive.apple.com". A move between two such networks now counts as a network change. A network whose DHCP did not answer is still named "got no address" when the KVPN server does not answer either (REC-7).
- The user guide's limits say that the network outside may be IPv6-only with NAT64. Developers: the routing stand-in models such a hotspot, and the transport log's tests keep IPv6 server addresses as they keep IPv4 ones. `ipv4Number` in `macos/Shared/Validation.swift` is the one conversion of a dotted IPv4 address to its number for the helper and the app.
- Developers: the connection's state diagram is two diagrams of the same states, what the person can do and what happens by itself, because one with every cause on every arrow could not be read. A test fails when a cause is placed in neither.

- **Allow Keychain Access…** ends in lasting access whether you choose **Allow** or **Always Allow** in the macOS dialog. The app saves the password again from this build, and replaces the item when that is not enough, with the password in hand. Account says which outcome happened in one sentence: lasting access, one read only with what to do, not saved again, denied, closed, no password saved, or another Keychain error. "Allow" used to grant one read, after which Account stayed locked and Connect hidden.
- The button that ends the request is named by what ending costs: **Disconnect** while a session is held, **Cancel Sign-in** while an SMS code is outstanding, **Keep Other Session** when KAIST asks to replace another session, and **Stop Trying** when nothing is held. The panel, the Dock menu, Settings and the sentences that name it agree. `auto-kvpn disconnect` keeps its name.
- A stop the helper has not confirmed is headed **Disconnecting…** instead of Off, offers **Connect** in the panel as in Setup, and offers **Retry Now** when the helper did not finish the stop, as its sentence asks. When the Disconnect choice cannot be saved, **Disconnect** is offered again, as the sentence says, also once Off.
- **Retry Now** is named **Request New Code** when it starts a sign-in that requests an SMS code, as after a paused sign-in, because the new code invalidates the earlier one. The sentences of a paused sign-in name it, and the history's tick says which was chosen.
- **Renew Session…**'s confirmation says that the new sign-in requests a new SMS code, which every sign-in does, instead of "may request".
- The code dialog shows the code as you type it. A typo hidden behind dots cost a whole sign-in and its SMS.
- **Retry Now** while a problem is rechecked starts the check again. It did nothing before.
- A stop in flight no longer shows the network failure from before it, whose sentence asked for a **Retry Now** that the stop did not offer.
- A paused sign-in's sentence no longer names its retry control, because the control's own name, **Request New Code** or **Retry Now**, says what it does.
- Developers: `tests/ReachableStatesTests.swift` explores every state the connection reaches from launch and checks its controls and sentences. On 1.0.1 it found Disconnect offered for every cost, sentences that named controls the state did not offer, Retry Now doing nothing during a recheck, and Setup offering Connect while the panel did not.
- Account's, Setup's and the panel's feedback sentences, such as the outcome of **Allow Keychain Access…**, are drawn. Their view drew its first entry at the time the sentence ends, so the resting line showed instead, as the view pictures show.
- Developers: [The connection's states and controls](docs/connection.md) holds the connection's regions, phases and controls, moved from the architecture page, and a state diagram that the tests generate from the code. `./scripts/generate-state-diagram.sh` writes it, and `./scripts/test.sh` fails while the committed one differs.
- When a reinstall lost Keychain access while connected, the panel says "The renewal at 07:11 needs Keychain access." in amber under the renewal time, offers **Allow Keychain Access…** in its action row, which shows the macOS dialog at once with the panel kept open, and sends one notification. Before, only the grey Setup line said it. The panel's other outcomes of the dialog are said in an alert where you clicked. `status --json` names this fix `allow-keychain-access`.
- Waiting for Keychain permission offers **Allow Keychain Access…** and no **Retry Now**, which repeated the silent read that macOS refused. Setup's **KAIST password** offers the same button.
- Setup's **KAIST password** is no longer ready while the password is only in the app's memory. It says that the copy lasts until Auto KVPN quits.

## 1.0.1 — 2026-12-09

Fixes found by an audit of 1.0.0 and by its first CI runs. It changes no format and no command.

- The app calls KAIST's VPN server "the KVPN server" in every sentence, not also "the gateway", says "Setting up the tunnel's routes and DNS failed" instead of naming the network hook, asks for the code "from the KVPN text", and names the folder of the clone for `install.sh` and `uninstall.sh`.
- The installer's last lines name the status panel and window and the Dock, not "Connection Status" and the shield alone, and its OpenConnect message names "a `kvpn` command-line tool" instead of "the old terminal tool".
- An unexpected sign-in failure reads "Sign-in stopped on an unexpected error (ValueError)." instead of "…on an unexpected ValueError.", so the Python class name is only a detail.
- A sign-in or network failure that the app cannot diagnose says where to report it, github.com/sangjinlee1012/auto-kvpn/issues, and names the alternative as KAIST's official client, Ivanti Secure Access.
- A sentence about a KVPN text that reached neither this Mac nor the iPhone ends "KAIST did not send it or it has not arrived yet." instead of blaming KAIST alone, in the panel, the code prompt and Setup's **SMS code delivery**.
- The app names each thing one way: "sign-in" for KAIST's sign-in (not "login"), "KVPN text" for KAIST's SMS with the code, "two-factor" instead of "2-factor", and "Settings → Apps → Messages" with arrows as in the guides. "If it keeps not answering" reads "If it still does not answer".
- Developers: fields that were written and never read are gone: the request and reason of the connection machine's Observing phase, and the helper's own copies of the tunnel's interface and address, whose applied tunnel holds both.
- Account's new-account form shows no **Cancel** after the saved account is removed while its change form was open, and the change form does not reopen for an account saved later.
- A Messages database that is busy for one read no longer stops automatic code reading for the rest of the sign-in. The next read, two seconds later, tries again.
- When launchd will not start the login item for a copy opened from Finder, **Recent Diagnostic Messages** says that this copy runs by itself without being restarted after a crash, with launchctl's answers.
- When the **Automatic SMS** setting cannot be saved, Setup says why in that item's sentence and **Recent Diagnostic Messages** keeps it. The switch kept its saved value without a word before.
- A sign-in that ends with "Sign-in ended without a session" now leaves the reason in **Recent Diagnostic Messages**: the worker's exit status, and the exception and the file, line and function of the innermost frames from its error output, never its text. Worker output the app does not read is noted the same way.
- The build stops before compiling when the first `python3` on `PATH` is older than 3.10, such as Apple's `/usr/bin/python3`, and says to run `brew install python` with Homebrew's bin before `/usr/bin`. Such a build used to install an app whose every sign-in ended at once.
- Developers: the tests compile with Swift 6.1, the compiler of the CI runner. Four tests called the result of `#require` directly, which crashes that compiler.
- Developers: the Swift tests pass on a three-CPU machine such as the CI runner. Tests of real children, sockets and timers wait for the event instead of a fixed time, and the helper's and the app's own deadlines (the system command timeout, the transport's force-stop, the cleanup retry, the shutdown wait, the sign-in worker's force-stop) and the local socket's requests no longer run on the shared global queues, which do not run while other busy threads fill every CPU.

## 1.0.0 — 2026-12-09

The first stable release. It replaces the pre-releases 0.3.1 to 0.3.17. An upgrade from 0.3.17 keeps the account, the session and the saved Activity, and asks once for Keychain access again.

### Where the app shows

- **Settings → General → Show Auto KVPN in** puts the app in the **Menu Bar** (the default), in the **Dock and Window**, or **Both**. The choice applies at once. The status window shows the same status as the panel, with the same controls, the same history period, open sections and selection. The Dock icon shows the state on a badge, and a notification click opens the window when there is one.
- The status window takes its content's height, growing and shrinking below the heading you clicked with its top edge in place, as Finder's Get Info window does. It can be made wider, up to 800 points, for a wider history bar, and keeps its place and width between launches. Where the screen is too short for everything, the window and the panel scroll.
- Closing the status window keeps the app and the connection running. The Dock icon, or opening the app from Finder or Spotlight, shows the window again. At login in **Dock and Window** or **Both**, the window opens only when action is required or Setup has a problem. The Dock icon's menu offers **Connect** or **Disconnect**, **Renew Session…** and **Settings…**. The app has a menu bar of its own while it is in the Dock.
- **Quit** from the Dock, the menu bar panel and ⌘Q ask "Quit Auto KVPN and disconnect KVPN?" before disconnecting.
- **Settings → General → Appearance** shows the windows, the status panel and alerts in **Light** or **Dark**, or follows macOS with **System**, the default. **Status Icon** chooses a colored or a monochrome shield, also for the Dock badge.

### Status

- The connection's buttons sit in one row below the status text: the fix first, then **Enter Verification Code…**, **Retry Now**, **Renew Session…** or **Connect**, and **Disconnect** always at the right. The panel stays open through the **Renew Session…** confirmation.
- A renewal shows **Renewing**, with its own shield, in the menu bar, the panel and `auto-kvpn status`. One alert announces it, "Renewing the KVPN session. About a minute offline.", and clears when the connection is back. A second alert comes only when the renewal needs you.
- One line names Setup's state, such as **Setup · Ready** or **Setup · 1 problem: Notifications off** with that problem's fix button.
- **History** shows three counts under the period picker (**Recovered automatically**, **Recovered after your action**, **Completed renewals**), then the bar, then what a point of it shows, then the color legend and a key of the marks' symbols. Marks show your actions, sign-in starts, renewal outcomes and problem starts, and marks close together merge into one numbered mark. Pointing at the bar shows what a click there selects: the state at that time, then the mark's events, such as "Renewal at expiry · completed in 58 s". A mark of up to three events lists them all. A selected mark with more offers **Show all … events** and **Show fewer**.
- **Performance** names its period and its statistic, such as **Median · last 15 min**. **Compare Routes** asks KAIST the same way as the routine check, and a comparison that gets no answer says why, such as "No answer from 143.248.1.177 through the tunnel within 5 s."
- Nothing in the status panel or Settings moves by itself. Pointing at the history, a check that answers, and a sentence that reports what an action did keep every other view in place. Such a sentence ends after a minute, at the next action, or when its place is left.
- Every window fits its content, and content that fits does not move when scrolled. Lists sit in a frame, as macOS draws a bordered list.

### Setup and Account

- **Setup** is one readiness list: **System helper**, **KAIST password**, **Notifications** and **Automatic SMS**, each with its state, a sentence that says what it is and why Auto KVPN needs it, and its fix. Its heading reads **Ready**, **1 problem: …** or **N problems**. Setup opens on the first run and after every installation.
- **Automatic SMS** is a switch. On, **Messages access** and **SMS code delivery** show under it, because they are what it needs. **SMS code delivery** says when the last KVPN text reached this Mac, and turns red when a requested text did not arrive before its deadline. Off, every sign-in asks for a typed code at once and Messages is never read.
- **System helper** is a problem also when the helper answers but is another version than the app.
- **Settings → Account** shows a saved account as what is saved: the KAIST ID, the realm and that the password is in your Keychain, with one button, **Change Account or Password…**. The form appears only with no account saved or after that button.
- When a saved password needs permission, as after a reinstall, Account leads with **Allow Keychain Access…** and says that nothing needs typing. The panel says the same without a raw error number, and stays Connected while the tunnel works.
- After a dialog that macOS draws, such as the Keychain's, the administrator's or the notification prompt, the window that asked comes back to the front with the result.

### Sign-in

- An SMS code is accepted until the sign-in's five-minute end, read from Messages or typed, and a code can be typed during the whole wait. The panel and the code dialog show until when, such as "Enter by 14:32:10".
- When the KVPN text has not reached this Mac 20 s after the request, the panel asks for the code from the iPhone while it keeps reading Messages. When the deadline passes without a code, automatic sign-in pauses with **Retry Now** and says what was missing. A missing text is not blamed on forwarding alone.
- When several KVPN codes arrive during one sign-in, the newest is used.
- When KAIST refuses the request for an SMS code, the sign-in ends at once and says so. Activity keeps KAIST's reply to each code request in a redacted shape, under **KAIST's Reply to the Code Request**.
- Saving the same account or choosing **Allow Keychain Access…** while a sign-in waits for its code does not request another code. Saving a different account is disabled during that wait, and Settings says why.
- A sign-in paused after its SMS request stays shown, with **Retry Now**, while the Mac is offline.
- While the tunnel starts or reconnects, the panel shows the helper's phase.

### Formats and versions

- The app and the system helper speak helper protocol 2.0, typed JSON with a `"protocol": "2.0"` version. The protocol of a 0.3 helper is refused by name until the installer updates both.
- `preferences.json` is format 2.1, which adds the optional `automaticSMS` field. Formats 1 and 2 are read, and a file of another major version is refused with its version named and never overwritten. Releases before 1.0.0 cannot read format 2.1.
- The Activity database is version 5, which adds the code-request reply. Versions 1 to 4 are upgraded in place.
- `auto-kvpn status --json` carries `"format": "1.0"`, reports a renewal as `"connection": "renewing"` and gives the code or consent deadline in `"deadline"`. Every earlier field keeps its name and meaning.
- The version comes from the git tag. A build of a release tag shows `X.Y.Z`, and a build of a later commit adds the commits since, such as `1.0.0+3.g1a2b3c4`, in About, `auto-kvpn --version` and `status --json`. A copy without git history or tags does not build, and says how to fix it.
- The repository root holds no source or script. The installer links the `auto-kvpn` command into `~/.local/bin`.
- `./scripts/build.sh`, and so the build stage of the installer, compiles with one job per active core.

### For developers

- The connection controller is a state machine: one value holds the state, a pure function decides each step from one event and returns the work to do, and `Controller` runs it (`macos/App/ConnectionMachine.swift`). Every problem the app shows is one case of `Problem`, and every stored format version is declared once in `macos/Shared/FormatVersions.swift`.
- The interface has one owner each for colors, text roles, controls, scrolling, slots that keep their size and the return from a macOS dialog, and `./scripts/test.sh` runs a check for each rule a program can judge.
- The Swift sources sit in one folder per binary (`macos/Shared`, `macos/Helper`, `macos/App`, `macos/Client`), the sign-in worker in `signin/`, and every root folder has a README.
- The requirements are in `docs/requirements/`, one page for the program and one per system. Each row links the tests that name its number or a live check, and `scripts/check-docs.py` validates the links.
- `./scripts/render-views.sh` draws the app's real views from fixed example values to `build/views/`, without running the app.
- Tests build every controller and hand-off from stand-ins, so no test reaches the installed helper, the Keychain, the preferences, a real network interface or the system log.
- `./scripts/check-release.sh` fails unless HEAD is exactly on a tag `vX.Y.Z`, the top released heading of the changelog is exactly `## X.Y.Z — YYYY-MM-DD` for that version, the Unreleased section is empty and the working tree is clean.
- The offline checks run on every push to `main` and on pull requests.

## 0.3.17 — 2026-12-07 (pre-release)

- The VPN server's own route stays on the physical network. Earlier versions skipped it when macOS held a cached copy of the default route for the server, and KAIST's 143.248.0.0/16 route then carried the transport's own packets into the tunnel. Before each reconnection attempt the route now follows the current network, as vpnc-script does.
- Route decisions and their verification read the kernel routing table once before and once after the changes, instead of launching route(8) three times per route. Setting up KAIST's 46 routes takes about a third of the commands.
- The helper answers status while a network hook installs routes. A busy helper no longer shows "does not answer. Repair the installation." The app reports an unanswered helper only after three missed status checks in a row.
- A single lost KAIST DNS reply no longer shows Waiting or records a recovery. Each question is sent up to three times, and an unanswered check is repeated after ten seconds. Two in a row still rebuild the transport.
- The helper keeps a redacted transport log in `/Library/Logs/auto-kvpn/transport.log`, readable by administrators and limited to two 1 MiB files. It holds OpenConnect's messages and the helper's network steps, without cookies, codes, passwords, user names or phone numbers.
- A working session is no longer logged out a minute before its expiry. As Auto KVPN 0.1 did, Auto KVPN waits until KAIST ends the session, then signs in again without a logout. **Renew Session…** still replaces a working session at once.
- An upgrade or reinstall keeps the VPN session. The installed helper hands it to the new helper through a root-only file instead of logging it out, so the VPN reconnects without an SMS code. Upgrading from 0.3.16 or earlier still signs in once. A restart of the Mac, removal and Disconnect log out as before.
- After an upgrade or an app restart, the app reads the saved password as soon as it finds the existing session. If Keychain access needs permission, the panel asks then, while the tunnel keeps working, instead of at expiry.

## 0.3.16 — 2026-12-06 (pre-release)

- Renewal no longer treats an old disconnect-hook error as a new setup failure. Cleanup and logout remain ordered, and transient cleanup retries without user intervention.
- Route ownership is recorded before mutation and retained when lookup, deletion, DNS removal or journal persistence is unconfirmed. Actual route state, including destination and mask, is checked instead of trusting the route command's exit status. Corrupt ownership is preserved.
- Retry uses a new sign-in after logout instead of trying to resume a missing session. The retry timer retains its elapsed deadline so a persistent failure cannot postpone recovery indefinitely. Renewal records retain fixed network failure codes and hook stage, launch error and exit evidence without raw transport output or secrets.
- A reachable KVPN server is no longer blocked by the separate Apple connectivity check. New checks do not reuse stale in-flight results. Changed sign-in pages, rejected codes and HTTP service failures have distinct diagnoses. Missing optional expiry metadata no longer discards a valid session.
- Busy Messages databases cannot hide codes behind a 200-message cutoff. Queries, sign-in pages, cancelled workers and diagnostic replies have explicit resource bounds. Startup lock errors are reported and command startup retries have a time budget. Removal preserves spaces in a user's home path.

## 0.3.15 — 2026-12-06 (pre-release)

- **Renew Session…** in the connected status panel starts an early renewal after confirmation. Scheduled renewal continues automatically using the new session's expiry.
- Saved Activity identifies scheduled and requested renewals and records the originating build, first stage times, observed issues, transport termination and available Keychain, HTTP and URL error numbers. It marks an unfinished previous run's result unknown and reclaims free database pages when pruning or clearing rows.
- Both verified renewal types count under **Completed renewals**. JSON status adds `requested_renewals` alongside the scheduled `expiry_renewals` count.

## 0.3.14 — 2026-12-05 (pre-release)

- Renewal checks credential access before closing a working tunnel and reuses the KAIST password only in memory while a connection is requested. Background Keychain reads cannot open permission dialogs. **Account → Allow Keychain Access…** authorizes an existing saved password without re-entry.
- Logout runs separately after the old transport and its routes close. The fixed HTTPS request has its own timeout, retains no response body and records acceptance, rejection or failure in Activity. It uses only this helper’s session cookie.
- Saving the same account preserves an unfinished renewal and records user-assisted recovery consistently in History and Activity. Updating its password keeps a healthy tunnel connected. Earlier incomplete records are preserved rather than reconstructed.

## 0.3.13 — 2026-12-05 (pre-release)

- **Settings → Setup → Notifications** can send a test through macOS while the VPN stays connected. The row reports whether macOS accepted it and where to look.
- The automatic SMS readiness check names the two checks it passed: Messages access and recognition of the KVPN sender.

## 0.3.12 — 2026-12-05 (pre-release)

- The installer shows completed operations, their percentage within each stage, and elapsed time during a terminal build.
- The shorter status panel brings History closer to the top. Setup groups prerequisites and optional permissions and keeps Connect or View Status in the footer.
- Performance leads with the matched route result and groups routine checks separately. Connection Details aligns readings by connection and today.

## 0.3.11 — 2026-12-05 (pre-release)

- Every installation opens Setup or the live status panel, with the next action visible for first-time and returning users.
- The status panel shows automatic SMS and alert settings. Session replacement shows a deadline and the **Sign In Again** action remains available after expiry. Alert clicks open the current status.
- The menu bar shield uses green for Connected and amber for required actions. **Settings → General → Menu Bar Icon** can switch to **Monochrome**.

## 0.3.10 — 2026-12-05 (pre-release)

- History and Activity show **Recovered automatically**, **Recovered after action**, and **Completed renewals** side by side. Both views count new outcomes by completion time in the selected period. Older saved entries keep their original timestamps.

## 0.3.9 — 2026-12-04 (pre-release)

- Scheduled renewal starts shortly before the estimated session expiry. The helper sends one logout signal and the app waits for the old tunnel to close before signing in again.
- **Activity → Renewals** saves attempts from their start, including the logout result, whether action was needed and whether the new tunnel answered. Earlier Activity entries are preserved.

## 0.3.8 — 2026-12-04 (pre-release)

- **Replace Other Session…** remains available after the verified exchange expires or is interrupted. It starts a fresh sign-in if needed. If KAIST still reports a conflict, the app asks for confirmation against the new exchange.
- Removed the separate two-minute replacement timer. Confirmation uses the time left in the bounded sign-in attempt.

## 0.3.7 — 2026-12-04 (pre-release)

- Replacement confirmation shows minutes and seconds. A response at or after expiry cannot replace the other session. The panel explains the expiry and offers **Retry Now** for a fresh sign-in.
- The manual SMS dialog closes when its prompt expires or is interrupted and returns to the current status. An old dialog cannot submit a code to a later attempt. The timeout text gives any relevant permission fix and directs the user to request a new code.

## 0.3.6 — 2026-12-04 (pre-release)

- Added saved connection Activity with dated problems, recovery outcomes and verified renewals. Repeated retries belong to one problem. Activity shows period counts, filters and pages. It keeps up to 30 days and 1,000 entries locally, displays the oldest retained event and offers **Clear Activity…**.
- **Recent Problems** opens the latest three problem entries beside History. **Activity…** opens the full record. Both are accessible while disconnected. The live timeline and recent diagnostic messages remain available.

## 0.3.5 — 2026-12-04 (pre-release)

- First launch guides new users through **Set Up Account…**, **Save** and **Connect**. Connect opens the status panel, where the user can respond to a verification request. Automatic SMS and notifications have their own optional section. Notification permission is requested only when chosen.
- History adds **Clear Selection** beside the selected time. The selected time and the unselected hint share one line. The collapsed status panel uses less vertical space.
- **First connection observed** and **Last expiry renewal** show the date even on the current day. Other readings include the date when their local day differs. Selected history times retain seconds across midnight.

## 0.3.4 — 2026-12-04 (pre-release)

- Fixed Replace Other Session discarding the verified sign-in and starting another SMS attempt. Confirmation now continues the pending gateway exchange. It expires without replacing anything if not confirmed.
- Removed the arbitrary three-sign-ins-per-hour quota. A failed or interrupted attempt after requesting an SMS pauses automatic sign-in and offers Retry Now immediately. Network/tunnel recovery and successful renewals remain automatic. Retry Now is hidden during pending authentication, and timeouts no longer ask for code entry into an ended attempt.
- Added shared inner margins to every Settings tab and aligned the Account fields. Setup completion is distinguished from an active connection, and Account explains that a saved password is not displayed.
- Updated the status/action guide and cancellation behavior. Existing saved account data, permissions, connection intent are preserved by installation.

## 0.3.3 — 2026-12-04 (pre-release)

- Replaced the frozen custom menu with a live native popover. Connection changes and recovery actions appear immediately, including transitions after automatic SMS verification. Removed Update Info.
- Statistics refresh every five seconds while the panel is visible. Settings → General offers 2, 5, 10 or 30 seconds. Closing stops the display timer. Network probes and authentication keep their independent timing.
- Grouped actions with the connection message and separated History, Performance and Connection Details. Entire disclosure headings are clickable and retain expansion through updates.
- Click or drag on history to inspect an exact time and observed state. The selected time remains fixed during automatic updates. Unknown spans remain unknown.

## 0.3.2 — 2026-12-04 (pre-release)

- Fixed blank menu content by keeping one native hosting view and preparing it before tracking. The menu is a timestamped snapshot with in-place Update Info, scrolling details and reopening at the top. The shield continues updating independently.
- Controller timers now run during native menu tracking and modal dialogs, including retry and authentication deadlines.
- Added connection history for 15 minutes, 1 hour, 6 hours or 24 hours, automatic recoveries, session renewals, recovery duration and session progress. Unknown history stays blank. Memory-only history resets on app restart.
- Replaced the visible Needs you label with Action required. History uses Awaiting action. Notifications and setup guidance use the same meaning. The JSON connection value remains `needs-you`.
- Separated Performance from connection reliability. Compare Routes measures matched DNS requests through KVPN and directly, only on request. Unavailable paths and faster VPN routes are reported honestly. Routine checks have response-delay interpretations and selected-period summaries. Human-readable units scale automatically.
- Grouped installer output into four stages, with contextual password guidance, optional terminal color and visible diagnostics on failure. Installation still preserves account data and Connect/Disconnect intent.
- Updated installation, usage, architecture and verification documentation, including interpretation limits and resource bounds.

This version requires reinstalling the app and the helper together.

## 0.3.1 — 2026-12-04 (pre-release)

- Added explicit Replace Other Session for one fresh attempt. Automatic recovery never infers ownership from a saved expiry, and replacement honors the three-per-hour sign-in limit.
- Fixed stale authentication/probe replies after Stop, account changes, sleep and network moves. Account changes discard a previous account's stopped session. An offline heartbeat cannot restore a Connected indication.
- Connected now waits for a successful KAIST DNS response through the actual tunnel. The probe tries supplied resolvers within one time budget. Two failures rebuild even a tunnel that never answered.
- Quit waits for confirmed helper shutdown. Transport termination has an eight-second grace period, and repeated stops do not extend it.
- Setup reports failed helper reads and SMS checks accurately, coalesces repeated checks, explains permissions and treats notifications as optional. Long guidance scrolls without hiding the bottom actions.
- Upgrades stage the payload, verify new-helper readiness and restore previous files on failure. Failed recovery retains its staging directory. Removal refuses to discard an incomplete route journal.
- Added helper protocol compatibility checks, settings format protection and app/helper/OpenConnect identities in status.
- The app's removal action runs the protected installed script and reports administrator-operation failures.
- Failed Keychain updates preserve the existing password. Access errors explain unlocking and permissions before suggesting account recovery. Added duplicate-Connect and duplicate-transport coverage.
- Split the user manual into installation and usage guides. Offline help is generated from the same Markdown. Added repository checks and release/maintenance guidance.

## 0.3.0 — 2026-12-04 (not released)

- Before signing in, the app checks each link of the way to KAIST: the network, the internet, the KVPN server, the sign-in, the tunnel and KAIST. A broken link is named in one sentence with the button that fixes it, such as Open Network Sign-in Page for a captive network or Open Network Settings… for a network without DNS. No SMS code is requested while the internet or the KVPN server cannot be reached.
- A dock moved to another Mac port is recognized: the menu names the network service that holds the saved settings and its DNS servers.
- Only KAIST names (`kaist.ac.kr`, its reverse addresses and the domains the gateway names) go to KAIST's DNS in a split tunnel. Other lookups use the network's own DNS again, which was the cause of slower browsing in 0.2.
- Five states: Off, Connecting, Waiting, Needs you and Connected. Waiting for an automatically read SMS code is Connecting, not Needs you.
- The menu shows a status card: the VPN address, the renewal time, the delay to KAIST through the tunnel and to the internet directly over the last hour, the tunnel's traffic and today's interruptions.
- While connected, KAIST's DNS is asked once a minute. If it stops answering after it answered on the same tunnel, the tunnel is rebuilt.
- A Settings window with Setup, Account and Activity. Setup checks the system helper, the account, automatic SMS codes and notifications, and offers the fix for each. It opens by itself on first use. Repair Installation… restarts the helper and Remove Auto KVPN… removes the app.
- launchd owns the app: any exit the person did not choose, including System Settings' Quit & Reopen, starts it again. A copy opened from Finder hands over to launchd.
- Installing over a running connection is an upgrade: the connection stays requested and comes back by itself. The installer refuses only a foreign OpenConnect.
- Notifications wait for each cause's own delay, and time without any network never counts toward an outage.
- `auto-kvpn status --json` reports `connection`, `fix`, `path`, `tunnel` and `statistics`. `auto-kvpn activity` replaces `auto-kvpn logs`.

## 0.2.2 — 2026-12-03 (not released)

- Builds are signed with a local certificate created once by the installer, so Full Disk Access and Keychain trust survive updates.
- The menu names the exact reason the SMS code cannot be read and offers the matching button: Open Full Disk Access Settings, Open Messages or Account Settings. `auto-kvpn status --json` reports the same `action`.
- If you turn on Full Disk Access or Text Message Forwarding while a code is pending, the code is read without a new request. Retry Now during a code wait requests a fresh code.
- A code wait that times out keeps that reason. Unexpected sign-in failures name the failure type instead of blaming the account.
- Saving the password replaces a Keychain item that an earlier build created and this build may not change.
- Added macOS notifications for situations that need you and for a connection down five minutes while online.
- Added About Auto KVPN with version and commit, and an app icon. The installer always builds the checked-out version.

## 0.2.1 — 2026-12-03 (not released)

- Fixed a connection that reported Connected but carried no traffic. The transport sandbox blocked the shell that `/bin/sh` hands off to on macOS, so the network hook never configured the tunnel address, routes or DNS.
- Connected is now reported only after the tunnel is configured. A failed network hook is shown as action needed.
- The packaged-runtime checks now start the real network hook inside the sandbox.
- Reinstalling no longer fails with "Bootstrap failed: 5" while the previous helper is still closing.
- Installing or removing now also closes an app copy started by `auto-kvpn disconnect`, which previously kept the old version running.
- `auto-kvpn --version` reports the installed version when started through the `~/.local/bin` link.

## 0.2.0 — 2026-12-03 (not released)

- Renamed the project and command to `auto-kvpn`. The Mac app is Auto KVPN.
- Replaced the terminal supervisor with a native menu bar controller and an installed restricted helper.
- Made every connection request persistent with automatic renewal until explicit Disconnect.
- Added state icons, account and verification dialogs, renewal timing, VPN address and bounded recent events.
- Added wake/network recovery, capped retry delays and a separate fresh-sign-in limit.
- Replaced persistent service-DNS edits with temporary VPN DNS and connection-owned route cleanup.
- Kept KAIST passwords in Keychain and secrets out of command arguments and returned status.
- Added local build, installation and removal scripts, native network tests and setup/security documentation.
- Retired `kvpn auto`, single-session connections and terminal-based credential entry.

## 0.1.0 — 2026-11-28

Initial terminal-based KAIST VPN client, derived from choidjkaist/kvpn and predict-woo/kaist-openconnect. Added saved Keychain credentials, SMS reading, OpenConnect process ownership, automatic renewal and tests.
