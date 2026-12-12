# Live checks

These need the installed app, the KAIST gateway and a person, so no offline run can pass them. Each records its actual result. An offline build or test suite never counts as one of them.

## Install and upgrade

Start from a clean installation. Setup opens with its readiness list, and **Save** in Account returns to a visible **Connect**. After each later installation Setup opens again, also when every item is ready. Upgrade and reinstall with the saved connection both on and off. With it on and connected, a reinstall reconnects without an SMS code, Activity records no logout, and `/var/run/auto-kvpn-helper/session.json` is gone afterwards. If the panel then asks for Keychain access, the tunnel keeps working while it asks. Choose **Allow**, not **Always Allow**, in the macOS dialog, then quit the app with `launchctl kickstart -k gui/$(id -u)/local.auto-kvpn.app`: after the restart, **KAIST password** in Setup is ready without another dialog. Right after such a reinstall, choose **Compare Routes** within the first minute and again five minutes later. Record each result, and for a failure its reason and the **KAIST check** and **Route comparison** lines of **Recent Diagnostic Messages**, to learn whether a KAIST DNS server stays silent through an adopted tunnel while another answers. Installation complete and its next action appear once, and a normal login shows only the shield. No password, cookie or code appears in status, Activity, process arguments, the transport log or saved state, apart from the root-only hand-over file while the helper is replaced.

## SMS codes

Sign in with Full Disk Access (automatic codes), without it (typed codes), and with **Automatic SMS** off, which asks for the code at once, shows **Automatic SMS** Off by choice and hides its two checks. Leave a requested text undelivered to this Mac until the deadline, for example with Text Message Forwarding off, and confirm that **SMS code delivery** turns red with both causes named and turns ready again after the next text arrives. Cancel and stop during every sign-in stage, and confirm that a late reply cannot restart a stopped connection. Record, from Activity, when each code arrived and when it was accepted or rejected, to measure how long a code stays valid. Record **KAIST's Reply to the Code Request** of a sign-in whose text came and of one whose text reached neither this Mac nor the iPhone, to learn what KAIST answers in each case.

## Routes and DNS

Connect and reach a known authorized KAIST service. `scutil --dns` shows the tunnel's resolver for KAIST domains only, a KAIST name resolves, and other names use the network's DNS. The saved Wi-Fi and Ethernet DNS is identical before, during and after the connection. `route -n get kvpn.kaist.ac.kr` names the physical interface, not `utun`.

## Network moves and sleep

Unplug and replug the network, switch between Wi-Fi and Ethernet, move the dock to another port, close the lid for two minutes and for an hour, and try a captive network if one is available. Each time the panel names the broken link, the connection returns without a new SMS code while the session is valid, retries stay bounded, and no sign-ins overlap. Once the tunnel is back, repeat the server-route check and find the `attempt-reconnect` steps in `/Library/Logs/auto-kvpn/transport.log`.

## A phone hotspot

Join a phone hotspot whose carrier gives IPv6 only, with NAT64 and 464XLAT, as Korean carriers do: `ifconfig en0` shows `inet 192.0.0.2` and an `inet6` address flagged `clat46`. Connect, or resume a held session, which costs no SMS. The path shows Network, Internet and KVPN server working. The tunnel comes up with KAIST's routes, the transport log names the server's IPv6 address and says that it needs no server route, `netstat -rn -f inet` shows no host route to the server, and a KAIST service answers. Move to an IPv4 Wi-Fi network and back: the connection returns each time without a new code. Disconnect: the transport log records a logout with an HTTP status, not a timeout.

## Restarts and one instance

Open the app repeatedly and send concurrent Connect requests: one app, one transport and no extra SMS. Kill the app and the helper separately, and quit the app from **Quit & Reopen** in System Settings. launchd restarts each, the app adopts the running tunnel, and after Disconnect no new connection or orphan transport appears.

## Renewal

With a working connection and no transfer running, open **Renew Session…** and cancel: the session stays. Open it again and choose **Renew Session**: the new tunnel reaches KAIST, the renewal time moves to the new expiry, and Activity records a requested renewal. Then leave the connection requested through its expiry with automatic SMS available. The tunnel stays up until KAIST ends the session, the renewal completes with no human step, its row shows no logout, and the check records whether KAIST asked to replace the ended session. Restart the app and confirm the rows remain, with stage times and outcomes in **Renewal Details**.

## The interface

Review every state of the panel and all four Settings tabs. A sign-in that fails after its SMS request pauses across network changes with **Request New Code**. Confirmation continues the verified sign-in without another SMS and ends the other session, the diagnostic messages name the fields of KAIST's form, and an expired confirmation offers **Sign In Again**. Send desktop and quiet test notifications without disturbing the tunnel, and confirm that an alert opens the panel and that the test's result line is gone a minute later and after choosing another tab. Switch between Color and Monochrome. Switch **Appearance** through System, Light and Dark with the panel, the status window and Settings open: each follows at once, an alert opened afterwards follows too, and the menu bar shield and the Dock badge keep their look. With **System**, change the macOS appearance and confirm that the app follows. An expired code dialog closes and shows the current status. Keep the panel open through a sign-in: its state and actions update without reopening. Point at a history mark: it is highlighted at once and the lines under the bar show the state at it and its events, the same lines a click on it then keeps, while dragging across it still selects a time. Point at the bar between marks with a mark selected, then move off the bar: the lines show the pointed state, then the selection again. Move across several marks, select one and clear it: nothing below the bar moves. Select a history point, let the axis advance, cross midnight, and use all four periods. **Compare Routes** shows a result or says why none is available. Open each Settings tab with **System Settings → Appearance → Show scroll bars** set to **Always** and to **Automatic**: General, Setup and Account show all their content without a scroll bar and do not move when scrolled with a trackpad or a mouse wheel, the window takes each tab's height with its top edge in place, and the tab bar sits whole below the title bar. Where Activity's list, the diagnostic messages or the panel with **Performance** open scroll, the scroller sits beside the content and covers no control. In the status window, open and close **Performance** and **Connection Details**, show and hide **Recent Problems** and change the period: the window grows and shrinks below the clicked control, which stays under the pointer, and its top edge stays. Drag the window low on the screen, open both sections, scroll down and close one: its heading stays under the pointer, and scrolling up makes the window taller again. Do the same in the panel with **Performance** open on the smallest display: where it scrolls, closing a section while scrolled down moves the content back to its end, as in any macOS window. The window can be made wider, not taller, and keeps its place and width after a relaunch. With Keychain access lost after a reinstall, choose **Allow Keychain Access…** in Account and allow, deny and cancel the macOS dialog: each time Settings is in front on Account with the result, also after **Allow Notifications**. Switch **Show Auto KVPN in** through all three choices: the menu bar shield and the Dock icon appear and disappear at once, and the Dock badge follows the state. Close and reopen the window from the Dock and from Finder, use the Dock menu, and choose **Quit** from the Dock and ⌘Q in each choice: each asks before disconnecting. Log out with the window open, and log in again with and without a problem: the window opens only with one, and logout does not ask.

## Idle cost

Measure the app's CPU and memory while connected and idle over a stated interval, and record the interval with the result.

## Saved Activity

Produce repeated retries, a recovery, a restart during an unresolved problem, and both retention limits, then **Clear Activity**. Filter totals, paging and the three latest problems in the panel match. A storage error leaves the connection and its controls working.

## Removal

Remove the app both from Settings and with `./scripts/uninstall.sh`. No Auto KVPN process, launchd job or helper file remains, and the account preferences, Keychain item and Activity stay. Also check a failed upgrade's rollback and **Repair Installation…**, then the app and helper versions and saved permissions.
