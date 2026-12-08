# Changelog

## Unreleased

- Tests give the status report fixed byte counters. Before, one test read the real tunnel interface of the Mac it ran on and failed when traffic flowed between two reads.
- **History** shows the period's three counts right under the period picker, as Activity does, then the bar, then what a point of it shows, and ends with the color legend and symbol key. Each count's label keeps one line.
- After the Keychain dialog of **Allow Keychain Access…** or **Save**, Settings comes back to the front. Before, the app asked once, macOS could refuse, and Settings stayed behind other windows as if it had closed. The app now asks again for 1.5 s and orders the window to the front either way.
- The status panel stays open through the **Renew Session…** confirmation, so the renewal's progress shows where you confirmed it.
- A history mark of three events lists all three. Before, it listed two and "and 1 more", which took the line the third needed. A selected mark with more events offers **Show all … events**, which lists them all in place, and **Show fewer** folds them again.
- Setup groups **Messages access** and **SMS code delivery** under the **Automatic SMS** switch, because they are what that one setting needs. They show only while the switch is on. Before, they were listed above it as if they were settings of their own, and all three changed together.
- A saved account in **Settings → Account** shows "Saved." in its own sentence, so no empty room waits under the button.
- **Settings → Account** shows a saved account as what is saved: the KAIST ID, the realm and that the password is in your Keychain, with one button, **Change Account or Password…**. Before, it always showed the form with an empty password field, which looked like something to fill in. The form now appears only with no account saved or after that button, with **Cancel** and **Save**.
- The status window takes its content's height, growing and shrinking below the heading you clicked with its top edge in place, as Finder's Get Info window does. Before, it kept the height you gave it, so closing a section left it scrolling or with empty room. Where the screen is too short for everything, the window and the panel scroll as any macOS window does. The window can still be made wider, up to 800 points, and keeps its place and width between launches, but no longer taller or shorter by hand. The width limit keeps macOS's Fill, Zoom and tiling from stretching it across the screen.
- Setup no longer keeps an empty line under **Notifications**, and Activity none above its counts. A test notification's result and Activity's failure to clear now show in the place of a sentence that is there anyway, for their lifetime.
- Account says which step a saved password needs. When a KAIST password is saved but macOS asks before Auto KVPN reads it, as after a reinstall, Account leads with **Allow Keychain Access…** as its one prominent action and says nothing needs typing, and the form follows under **Change the account or password**. When no password is saved, Setup says so and Account shows only the form. Before, one sentence covered both cases and the two routes had no word on which to use.
- A sentence that reports what an action did no longer stays for good. "macOS accepted the test. Look for a banner.", Account's "Saved." and Keychain results, a comparison that could not run and Activity that could not be cleared end after a minute, when the next action replaces them, and when their place is left: another Settings tab, Settings closing, or the panel opening again. Each keeps its room, so nothing moves when it ends.
- Pointing at the history shows exactly what a click there selects: the state at that time, then the events of a mark there. Before, pointing at a mark showed only its events while a click showed the state too, and pointing anywhere else showed nothing. The state line reads as a state, "State at 22:31:03: Connected", not as an event.
- **Compare Routes** and the routine KAIST check ask KAIST the same way: the DNS server that answered the routine check last, for the same time. Before, the comparison always asked the first offered server within 3 s while the routine check tried every server within 5 s, so the panel could say Connected while the comparison said the VPN check failed. The routine check also asks the server that answered last first.
- A failed check says why. A route comparison names the reason a route gave no answer, such as "No answer from 143.248.1.177 through the tunnel within 5 s." instead of "VPN check failed", and shows **No answer** instead of **Failed**. **Recent Diagnostic Messages** records why each KAIST DNS server, comparison, internet or KVPN server check and sign-in worker start failed, including a KAIST server that gave no answer when the next one answered. Every network probe now reports one of a fixed set of reasons instead of discarding it.
- Developers: the live checks have their own page, `docs/live-checks.md`, so that the development guide stays within its length limit.
- `./scripts/build.sh`, and so the build stage of `./scripts/install.sh`, takes about 12 s instead of 40 s on a 14-core Mac. `swiftc` ran a binary's compile jobs, one per source file, one at a time. The build now runs one per active core. The same sources are compiled with the same options, and the progress lines are unchanged.
- Developers: architecture names the new owners `Structure.swift` and `HandOff.swift`.
- Developers: the view pictures add the panel with a merged history mark selected, at the size of the panel without a selection.
- Clearer names. The Setup item **KAIST texts** is **SMS code delivery**, and every Setup item's sentence says what it is and why Auto KVPN needs it, also while it is checked. The panel's readiness line names Setup, as in **Setup · Ready**, so it is not read as the connection's state. Every "action" says whose: **Recovered after your action**, **Awaiting your action**, "completed in 58 s after your action". **Off/asleep** is **Off or asleep**, the panel's footer reads **Statistics refresh every 5 s**, and "Monitoring since … · gaps have no data" is "Recorded since …. Blank time has no record."
- After the Keychain's dialog of **Allow Keychain Access…** or **Save**, the administrator dialog and the notification prompt, the Settings window or the panel that asked is in front again with the result, whether the dialog was allowed, denied or cancelled. Before, Settings could fall behind other apps and seem to have closed.
- Nothing in the status panel or Settings moves by itself. Pointing at a history mark, selecting it and clearing the selection no longer resize the panel or move **Clear Selection**: the area under the bar keeps room for the most it shows, and shows the last recovery and since when history is recorded while nothing is selected. A mark lists its newest two events and counts the rest. A readiness fix that appears, a test notification's feedback and Account's result no longer push the rows below.
- General, Setup and Account no longer move when scrolled with a trackpad or a mouse wheel, and neither does the status panel or window when its content fits. Only content taller than its room scrolls.
- Activity's entries, the diagnostic messages and **Recent Problems** sit in a framed list, as macOS draws a bordered list, with a separator between entries, so the list reads apart from the counts above it and the buttons below it.
- The panel and the status window share the open sections and the history's selection, as they share the period, because one model holds them. Opening the panel no longer scrolls the open status window back to its top.
- Every window fits its content. The Settings window takes the chosen tab's height, so General, Setup and Account show everything without scrolling and the tab bar is never cut off. Activity keeps a fixed height and only its list scrolls. The status panel takes its content's height within the screen instead of one of two fixed heights, and the status window opens tall enough for its content. Where something scrolls, such as Activity's list or the panel with **Performance** open on a small display, the scroll bar sits beside the content, also with **Show scroll bars: Always**, and no longer covers a control such as the **Automatic SMS** switch.
- **Performance** names its period and its statistic: **Median · last 15 min** instead of **Typical · 15 min**, **Last 15 min** beside **Routine checks**, and **Median 22 ms** instead of **Typical 22 ms** under each check, with the chosen period.
- **Show Auto KVPN in** is only in **Settings → General**. Setup no longer repeats it.
- The repository root holds no source or script. The sign-in worker's Python files are in `signin/`, and the root `auto-kvpn` launcher is gone: the installer links the `auto-kvpn` command into `~/.local/bin`.
- The history bar explains its marks: a key under the color legend names each symbol (**You acted**, **Sign-in**, **Renewal**, **Problem**), and the mark under the pointer is highlighted at once with its events in the line under the bar. No tooltip repeats them, because a tooltip appeared late and not every time.
- Every text takes its size, weight and digit style from one of a few named roles built on the system's text styles, so places that mean the same look the same. Three places change: the entry titles in **Recent Problems** match the item titles of Activity and Setup, a route comparison's result in **Performance** has the regular weight of the history counts, and the symbols above the history bar are drawn at the size of the bar's own labels, one point larger.
- The status panel and window show the connection's buttons in one row below the status text: the fix first, then **Enter Verification Code…**, **Retry Now**, **Renew Session…** or **Connect**, and **Disconnect** always at the right. **Disconnect** is no longer in the title row when connected, and **Renew Session…** no longer sits in the renewal line. Setup's item actions share the list's right edge with the controls below it. Every button has one of two sizes: a place's main actions and the links in a heading or a footer are regular, and side actions in a row of text are small, whatever the font of the text around them. So Setup's item actions and **Clear Selection** now match the readiness line's fix.
- **Settings → General → Appearance** shows Auto KVPN's windows, status panel and alerts in **Light** or **Dark**, or follows macOS with **System**, the default. The choice applies at once. The menu bar shield follows the menu bar, and the Dock badge stays white. Every color comes from one palette that stays readable in both appearances, so Connected and Action required are a darker green and amber in light windows and on a light menu bar.
- When several KVPN codes arrive during one sign-in, the newest is used. Earlier versions refused them as ambiguous and asked for the code by hand, although a text from an earlier, cancelled request can arrive late. Activity entries saved with the old "KVPN sender ambiguous" reason still load.
- An SMS code is accepted until the sign-in's five-minute end, read from Messages or typed. Earlier versions stopped waiting after two minutes. The panel shows until when the KVPN text is awaited, and the code dialog until when a typed code is accepted, such as "Enter by 14:32:10".
- A code can be typed during the whole code wait, also while Messages is read. When the KVPN text has not reached this Mac 20 s after the request, the panel shows Action required, "The KVPN text has not reached this Mac. If it is on your iPhone, choose Enter Verification Code… and type it by …", with an alert, while reading continues. Earlier versions offered only Retry Now and Disconnect until the deadline.
- When the deadline passes without a code, whether Messages or the person was to supply it, automatic sign-in pauses with **Retry Now**, says that no KVPN text reached this Mac or that no code was entered, and that Retry Now requests a new code, which invalidates the earlier one. A text that did not arrive is no longer blamed on Text Message Forwarding alone: the late-text sentence, this pause and the **SMS code delivery** item end with "If the KVPN text is not on your iPhone either, KAIST did not send it."
- When KAIST's reply to the SMS code request is an unambiguous refusal, a JSON `result`, `success` or `ok` that is false, or an `error`, `errorCode` or `error_code` with a value, the sign-in ends at once instead of waiting five minutes. The panel says "KAIST did not accept the request for an SMS code. Choose Retry Now to request again, or check the KAIST VPN web page." and pauses with **Retry Now**. Every other reply waits for the code as before.
- Activity keeps KAIST's reply to each SMS code request with the sign-in's row, under **KAIST's Reply to the Code Request**: its HTTP status, whether it is JSON, its length and its redacted shape, such as `HTTP 200 · JSON, 41 characters · {"result": true, "phone": <13 characters>}`. Key names, flags, short numbers and short texts without a run of four digits are kept. A phone number, code or token keeps only its length.
- Saving the account or choosing **Allow Keychain Access** while a sign-in waits for its SMS code no longer cancels it and requests another code. During that wait **Save** of a different account is disabled and Settings says why: "A sign-in is waiting for its SMS code. Save the new account after it finishes, or choose Disconnect first."
- A sign-in paused after its SMS request stays shown, with **Retry Now**, while the Mac is offline. Earlier versions replaced it with "No network" until the network returned.
- When Keychain access is lost with a reinstall, the panel says that the reinstall needs permission again and that the password need not be re-entered, without the raw error number. When the saved password cannot be read while the tunnel works, the panel stays Connected and shows the warning as the **KAIST password** item's problem with its fix, instead of Action required.
- A renewal shows **Renewing**, with its own shield, an outlined lock, in the menu bar, the panel and `auto-kvpn status`, instead of Connecting. It is announced by one alert, "Renewing the KVPN session. About a minute offline.", which clears when the connection is back. A second alert comes only when the renewal needs your action, and a long renewal never raises the five-minute outage alert.
- **Setup** is one readiness list of six items, each with its state and fix: system helper, KAIST password, Messages access, SMS code delivery, notifications and Automatic SMS. Its heading reads **Ready**, **1 problem: …** or **N problems**. The status panel shows the same summary as one line, with the one problem's fix button, such as **1 problem: Notifications off · Allow Notifications**, or **Open Setup**. It replaces the panel's separate SMS and alert lines.
- **Setup** opens on the first run and after every installation, also when everything is ready. Earlier versions opened the status panel when the account and helper were ready.
- **SMS code delivery** shows when the last KVPN text reached this Mac, such as "KVPN texts reach Messages on this Mac. Last one arrived 9 h ago." It turns red, as **Requested KVPN text not received**, when a sign-in's requested text did not arrive before its deadline while Messages was read, until a later text arrives, and when Messages on this Mac has no texts. Its forwarding advice is for a text that is on the iPhone. `kvpn_sms.py --check` reports the newest KVPN text's time, never its words or code.
- An **Automatic SMS** switch in Setup. Off, every sign-in asks for a typed code at once, Messages is never read, and the three Messages items show **Off by choice**.
- **System helper** is a problem also when the helper answers but is another version than the app. Setup takes the helper's state from the app's own status poll and sends no request of its own.
- **Settings → General → Show Auto KVPN in** puts the app in the **Menu Bar** (the default), in the **Dock and Window**, or **Both**. The choice applies at once. The status window shows the same status as the panel, with the same controls, can be made wider for a wider history bar, keeps its place between launches and names the state in its title. The Dock icon shows the state on a badge. A notification click opens the window when there is one.
- Closing the status window keeps the app and the connection running. The Dock icon, or opening the app from Finder or Spotlight, shows the window again. At login in **Dock and Window** or **Both**, the window opens only when action is required or Setup has a problem. The Dock icon's menu offers **Connect** or **Disconnect**, **Renew Session…** and **Settings…**. The app has a menu bar of its own while it is in the Dock, with Edit and Window menus.
- **Quit** from the Dock and ⌘Q ask "Quit Auto KVPN and disconnect KVPN?" before disconnecting, also from the menu bar panel, where ⌘Q earlier quit at once.
- **Menu Bar Icon** in General is now **Status Icon**, because it also colors the Dock icon's badge. The status line "This panel will show any confirmation you need to complete." now reads "Any confirmation you need to complete appears here.", because it also appears in the window.
- The history bar shows marks for your actions, sign-in starts, renewal outcomes and problem starts, each with its own symbol. Marks close together at the drawn width merge into one numbered mark. Clicking or pointing at one shows what happened and when, such as "Renewal at expiry · completed in 58 s".
- While the tunnel starts or reconnects, the panel shows the helper's phase instead of its free-text message.
- Formats. The app and the system helper speak helper protocol 2.0, typed JSON with a `"protocol": "2.0"` version. A 0.3 helper's protocol 1 is refused by name until the installer updates both. `preferences.json` is format 2.1, which adds the optional `automaticSMS` field. Formats 1 and 2 are read, and a file of another major version is refused with its version named, such as "format 3.0", and never overwritten. Releases before 0.4.0 cannot read format 2.1. The Activity database is version 5, which adds the code-request reply, and versions 1 to 4 are upgraded in place. `auto-kvpn status --json` carries `"format": "1.0"`, reports a renewal as `"connection": "renewing"` and gives the code or consent deadline in `"deadline"`. Every earlier field keeps its name and meaning.
- The version comes from the git tag. A build of a release tag shows `X.Y.Z`, and a build of a later commit adds the commits since, such as `0.4.0+3.g1a2b3c4`, in About, `auto-kvpn --version` and `status --json`, so the app and the helper of two builds no longer share a version. A copy without git history or tags does not build, and says how to fix it.
- Docs: History, Activity and Performance have their own page, [History, Activity and performance](docs/status-details.md), which the in-app help also includes. The helper protocol, the helper's network changes and the session hand-over moved from architecture to [The root helper](docs/helper.md). The retry delays and the KAIST check moved to the [failure and recovery model](docs/recovery.md#retries-and-the-kaist-check), which also lists what **Renewal Details** and the reply to a code request record.
- Developers: the connection controller is a state machine. One value holds the state, a pure function decides each step from one event and returns the work to do, and `Controller` only runs it (`macos/App/ConnectionMachine.swift`). Everything shown of the connection, the state, sentence, problem, fix, deadline and enabled controls, is derived once by `Display` (`macos/App/ConnectionDisplay.swift`), which the panel, the window, Settings and the runner read. Each control acts only while the current display still offers the action the person saw.
- Developers: every problem the app shows is one case of `Problem` (`macos/App/Problem.swift`), which alone writes its sentence, fix, notification delay and stored Activity names. The sign-in worker and `kvpn_sms.py --check` send only kinds and reason codes, declared once in Python and checked against the app's types in both directions. Setup's Messages check shows the app's own sentence for each reason.
- Developers: every format version that outlives one run is declared once in `macos/Shared/FormatVersions.swift`. The report of `status --json` is one declared type, `StatusReport` (`macos/App/StatusReport.swift`).
- Developers: the Swift sources sit in one folder per binary (`macos/Shared`, `macos/Helper`, `macos/App`, `macos/Client`), and the build, the tests and the type check take them by folder, so a new file edits no source list. The Settings and Activity views are part of the tested package.
- Developers: the docs are curated pages for their readers, and every root folder has a README that says what it holds and where to start. Each requirement states what checks it, linking the test files whose tests name its number or a live check of the development guide. `./scripts/test.sh` runs `scripts/check-docs.py`, which checks the requirement format, those links, history words in requirement pages, test function names in pages, broken links, page length and the root folders' READMEs. The live check **The interface** covers the Dock and window choices.
- Developers: the `VERSION` file is gone, and `product_version` in `scripts/build.sh` derives the version from `git describe` on `vX.Y.Z` tags. `./scripts/check-release.sh` fails unless HEAD is exactly on a tag `vX.Y.Z`, the top released heading of the changelog names `X.Y.Z`, the Unreleased section is empty and the working tree is clean.
- Developers: `./scripts/render-views.sh` draws the app's real views, the status panel in five states, the window at 720 points, Setup, General and the Dock icon, to PNG files in `build/views/` from fixed example values, without running the app. The panel's height rule is `StatusPresenter.panelHeight(for:)`, which the panel and the pictures share.

## 0.3.17 — 2026-12-07 (installation candidate)

- The VPN server's own route stays on the physical network. Earlier versions skipped it when macOS held a cached copy of the default route for the server, and KAIST's 143.248.0.0/16 route then carried the transport's own packets into the tunnel. Before each reconnection attempt the route now follows the current network, as vpnc-script does.
- Route decisions and their verification read the kernel routing table once before and once after the changes, instead of launching route(8) three times per route. Setting up KAIST's 46 routes takes about a third of the commands.
- The helper answers status while a network hook installs routes. A busy helper no longer shows "does not answer. Repair the installation." The app reports an unanswered helper only after three missed status checks in a row.
- A single lost KAIST DNS reply no longer shows Waiting or records a recovery. Each question is sent up to three times, and an unanswered check is repeated after ten seconds. Two in a row still rebuild the transport.
- The helper keeps a redacted transport log in `/Library/Logs/auto-kvpn/transport.log`, readable by administrators and limited to two 1 MiB files. It holds OpenConnect's messages and the helper's network steps, without cookies, codes, passwords, user names or phone numbers.
- A working session is no longer logged out a minute before its expiry. As with the old command-line tool, Auto KVPN waits until KAIST ends the session, then signs in again without a logout. **Renew Session…** still replaces a working session at once.
- An upgrade or reinstall keeps the VPN session. The installed helper hands it to the new helper through a root-only file instead of logging it out, so the VPN reconnects without an SMS code. Upgrading from 0.3.16 or earlier still signs in once. A restart of the Mac, removal and Disconnect log out as before.
- After an upgrade or an app restart, the app reads the saved password as soon as it finds the existing session. If Keychain access needs permission, the panel asks then, while the tunnel keeps working, instead of at expiry.
- The server route and its repair are verified against a simulated routing table only. Renewal at expiry and the session hand-over are verified against a simulated helper and controller. A Mac moving between networks, a renewal at real expiry and a real reinstall still need installed checks.

## 0.3.16 — 2026-12-06 (installation candidate)

- Renewal no longer treats an old disconnect-hook error as a new setup failure. Cleanup and logout remain ordered, and transient cleanup retries without user intervention.
- Route ownership is recorded before mutation and retained when lookup, deletion, DNS removal or journal persistence is unconfirmed. Actual route state, including destination and mask, is checked instead of trusting the route command's exit status. Corrupt ownership is preserved.
- Retry uses a new sign-in after logout instead of trying to resume a missing session. The retry timer retains its elapsed deadline so a persistent failure cannot postpone recovery indefinitely. Renewal records retain fixed network failure codes and hook stage, launch error and exit evidence without raw transport output or secrets.
- A reachable KVPN server is no longer blocked by the separate Apple connectivity check. New checks do not reuse stale in-flight results. Changed sign-in pages, rejected codes and HTTP service failures have distinct diagnoses. Missing optional expiry metadata no longer discards a valid session.
- Busy Messages databases cannot hide codes behind a 200-message cutoff. Queries, sign-in pages, cancelled workers and diagnostic replies have explicit resource bounds. Startup lock errors are reported and command startup retries have a time budget. Removal preserves spaces in a user's home path.
- The failure model distinguishes offline verification from live qualification. This candidate still requires installed renewal and physical-network tests before a stable release.

## 0.3.15 — 2026-12-06 (installation candidate)

- **Renew Session…** in the connected status panel starts an early renewal after confirmation. Scheduled renewal continues automatically using the new session's expiry.
- Saved Activity identifies scheduled and requested renewals and records the originating build, first stage times, observed issues, transport termination and available Keychain, HTTP and URL error numbers. It marks an unfinished previous run's result unknown and reclaims free database pages when pruning or clearing rows.
- Both verified renewal types count under **Completed renewals**. JSON status adds `requested_renewals` alongside the scheduled `expiry_renewals` count.

## 0.3.14 — 2026-12-05 (installation candidate)

- Renewal checks credential access before closing a working tunnel and reuses the KAIST password only in memory while a connection is requested. Background Keychain reads cannot open permission dialogs. **Account → Allow Keychain Access…** authorizes an existing saved password without re-entry.
- Logout runs separately after the old transport and its routes close. The fixed HTTPS request has its own timeout, retains no response body and records acceptance, rejection or failure in Activity. It uses only this helper’s session cookie.
- Saving the same account preserves an unfinished renewal and records user-assisted recovery consistently in History and Activity. Updating its password keeps a healthy tunnel connected. Earlier incomplete records are preserved rather than reconstructed.
- Live scheduled renewal and upgrade permissions still need installed qualification. The earlier forced-stop record did not retain enough transport detail to identify the exact stall.

## 0.3.13 — 2026-12-05 (installation candidate)

- **Settings → Setup → Notifications** can send a test through macOS while the VPN stays connected. The row reports whether macOS accepted it and where to look.
- The automatic SMS readiness check names the two checks it passed: Messages access and recognition of the KVPN sender.

## 0.3.12 — 2026-12-05 (installation candidate)

- The installer shows completed operations, their percentage within each stage, and elapsed time during a terminal build.
- The shorter status panel brings History closer to the top. Setup groups prerequisites and optional permissions and keeps Connect or View Status in the footer.
- Performance leads with the matched route result and groups routine checks separately. Connection Details aligns readings by connection and today.

## 0.3.11 — 2026-12-05 (installation candidate)

- Every installation opens Setup or the live status panel, with the next action visible for first-time and returning users.
- The status panel shows automatic SMS and alert settings. Session replacement shows a deadline and the **Sign In Again** action remains available after expiry. Alert clicks open the current status.
- The menu bar shield uses green for Connected and amber for required actions. **Settings → General → Menu Bar Icon** can switch to **Monochrome**.

## 0.3.10 — 2026-12-05 (installation candidate)

- History and Activity show **Recovered automatically**, **Recovered after action**, and **Completed renewals** side by side. Both views count new outcomes by completion time in the selected period. Older saved entries keep their original timestamps.

## 0.3.9 — 2026-12-04 (installation candidate)

- Scheduled renewal starts shortly before the estimated session expiry. The helper sends one logout signal and the app waits for the old tunnel to close before signing in again.
- **Activity → Renewals** saves attempts from their start, including the logout result, whether action was needed and whether the new tunnel answered. Earlier Activity entries are preserved.

## 0.3.8 — 2026-12-04 (installation candidate)

- **Replace Other Session…** remains available after the verified exchange expires or is interrupted. It starts a fresh sign-in if needed. If KAIST still reports a conflict, the app asks for confirmation against the new exchange.
- Removed the separate two-minute replacement timer. Confirmation uses the time left in the bounded sign-in attempt.

## 0.3.7 — 2026-12-04 (installation candidate)

- Replacement confirmation shows minutes and seconds. A response at or after expiry cannot replace the other session. The panel explains the expiry and offers **Retry Now** for a fresh sign-in.
- The manual SMS dialog closes when its prompt expires or is interrupted and returns to the current status. An old dialog cannot submit a code to a later attempt. The timeout text gives any relevant permission fix and directs the user to request a new code.

## 0.3.6 — 2026-12-04 (installation candidate)

- Added saved connection Activity with dated problems, recovery outcomes and verified renewals. Repeated retries belong to one problem. Activity shows period counts, filters and pages. It keeps up to 30 days and 1,000 entries locally, displays the oldest retained event and offers **Clear Activity…**.
- **Recent Problems** opens the latest three problem entries beside History. **Activity…** opens the full record. Both are accessible while disconnected. The live timeline and recent diagnostic messages remain available.

## 0.3.5 — 2026-12-04 (installation candidate)

- First launch guides new users through **Set Up Account…**, **Save** and **Connect**. Connect opens the status panel, where the user can respond to a verification request. Automatic SMS and notifications have their own optional section. Notification permission is requested only when chosen.
- History adds **Clear Selection** beside the selected time. The selected time and the unselected hint share one line. The collapsed status panel uses less vertical space.
- **First connection observed** and **Last expiry renewal** show the date even on the current day. Other readings include the date when their local day differs. Selected history times retain seconds across midnight.

## 0.3.4 — 2026-12-04 (installation candidate)

- Fixed Replace Other Session discarding the verified sign-in and starting another SMS attempt. Confirmation now continues the pending gateway exchange. It expires without replacing anything if not confirmed.
- Removed the arbitrary three-sign-ins-per-hour quota. A failed or interrupted attempt after requesting an SMS pauses automatic sign-in and offers Retry Now immediately. Network/tunnel recovery and successful renewals remain automatic. Retry Now is hidden during pending authentication, and timeouts no longer ask for code entry into an ended attempt.
- Added shared inner margins to every Settings tab and aligned the Account fields. Setup completion is distinguished from an active connection, and Account explains that a saved password is not displayed.
- Updated the status/action guide and cancellation behavior. Existing saved account data, permissions, connection intent are preserved by installation.

Focused offline checks and native UI review support reinstalling this candidate. Live gateway replacement and long-running renewal still require installation testing.

## 0.3.3 — 2026-12-04 (installation candidate)

- Replaced the frozen custom menu with a live native popover. Connection changes and recovery actions appear immediately, including transitions after automatic SMS verification. Removed Update Info.
- Statistics refresh every five seconds while the panel is visible. Settings → General offers 2, 5, 10 or 30 seconds. Closing stops the display timer. Network probes and authentication keep their independent timing.
- Grouped actions with the connection message and separated History, Performance and Connection Details. Entire disclosure headings are clickable and retain expansion through updates.
- Click or drag on history to inspect an exact time and observed state. The selected time remains fixed during automatic updates. Unknown spans remain unknown.
- Paused automatic GitHub Actions triggers until 1.0.0 preparation. Development uses focused local tests and builds while the interface settles.

## 0.3.2 — 2026-12-04 (installation candidate)

- Fixed blank menu content by keeping one native hosting view and preparing it before tracking. The menu is a timestamped snapshot with in-place Update Info, scrolling details and reopening at the top. The shield continues updating independently.
- Controller timers now run during native menu tracking and modal dialogs, including retry and authentication deadlines.
- Added connection history for 15 minutes, 1 hour, 6 hours or 24 hours, automatic recoveries, session renewals, recovery duration and session progress. Unknown history stays blank. Memory-only history resets on app restart.
- Replaced the visible Needs you label with Action required. History uses Awaiting action. Notifications and setup guidance use the same meaning. The JSON connection value remains `needs-you`.
- Separated Performance from connection reliability. Compare Routes measures matched DNS requests through KVPN and directly, only on request. Unavailable paths and faster VPN routes are reported honestly. Routine checks have response-delay interpretations and selected-period summaries. Human-readable units scale automatically.
- Grouped installer output into four stages, with contextual password guidance, optional terminal color and visible diagnostics on failure. Installation still preserves account data and Connect/Disconnect intent.
- Updated installation, usage, architecture and verification documentation, including interpretation limits and resource bounds.

This candidate requires reinstallation of app and helper together. Offline and isolated native-menu checks do not establish real ten-hour renewal, physical sleep/network transitions or current-build privileged upgrade/removal behavior.

## 0.3.1 — 2026-12-04 (installation candidate)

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

Offline tests and packaged-runtime checks support installation testing. Current-build sleep/movement, real ten-hour renewal and privileged installation/removal qualification remain separate live checks.

## 0.3.0 — 2026-12-04 (pre-release)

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

## 0.2.2 — 2026-12-03 (installation candidate)

- Builds are signed with a local certificate created once by the installer, so Full Disk Access and Keychain trust survive updates.
- The menu names the exact reason the SMS code cannot be read and offers the matching button: Open Full Disk Access Settings, Open Messages or Account Settings. `auto-kvpn status --json` reports the same `action`.
- If you turn on Full Disk Access or Text Message Forwarding while a code is pending, the code is read without a new request. Retry Now during a code wait requests a fresh code.
- A code wait that times out keeps that reason. Unexpected sign-in failures name the failure type instead of blaming the account.
- Saving the password replaces a Keychain item that an earlier build created and this build may not change.
- Added macOS notifications for situations that need you and for a connection down five minutes while online.
- Added About Auto KVPN with version and commit, and an app icon. The installer always builds the checked-out version.

## 0.2.1 — 2026-12-03 (installation candidate)

- Fixed a connection that reported Connected but carried no traffic. The transport sandbox blocked the shell that `/bin/sh` hands off to on macOS, so the network hook never configured the tunnel address, routes or DNS.
- Connected is now reported only after the tunnel is configured. A failed network hook is shown as action needed.
- The packaged-runtime checks now start the real network hook inside the sandbox.
- Reinstalling no longer fails with "Bootstrap failed: 5" while the previous helper is still closing.
- Installing or removing now also closes an app copy started by `auto-kvpn disconnect`, which previously kept the old version running.
- `auto-kvpn --version` reports the installed version when started through the `~/.local/bin` link.

## 0.2.0 — 2026-12-03 (installation candidate)

- Renamed the project and command to `auto-kvpn`. The Mac app is Auto KVPN.
- Replaced the terminal supervisor with a native menu bar controller and an installed restricted helper.
- Made every connection request persistent with automatic renewal until explicit Disconnect.
- Added state icons, account and verification dialogs, renewal timing, VPN address and bounded recent events.
- Added wake/network recovery, capped retry delays and a separate fresh-sign-in limit.
- Replaced persistent service-DNS edits with temporary VPN DNS and connection-owned route cleanup.
- Kept KAIST passwords in Keychain and secrets out of command arguments and returned status.
- Added local build, installation and removal scripts, native network tests and setup/security documentation.
- Retired `kvpn auto`, single-session connections and terminal-based credential entry.

Live gateway, renewal, sleep and dock-change qualification remains pending for this candidate.

## 0.1.0 — 2026-11-28

Initial terminal-based KAIST VPN client, derived from choidjkaist/kvpn and predict-woo/kaist-openconnect. Added saved Keychain credentials, SMS reading, OpenConnect process ownership, automatic renewal and tests.
