# Using Auto KVPN

Choose **Connect** once. Auto KVPN restores and renews the requested connection until **Disconnect** or **Quit and Disconnect**. Closing the menu or Settings does not stop it. For installation, updates and removal, read the [installation guide](installation.md).

## First connection

The first time Auto KVPN runs, and after each installation, it opens **Settings → Setup**, the one list of what Auto KVPN needs from this Mac and your iPhone. Its heading reads **Ready**, **1 problem: …** or **N problems**, and each item shows its state and, with a problem, the button that fixes it:

| Item | Ready when |
| --- | --- |
| **System helper** | The helper is installed, answers, and is the app's version. |
| **KAIST password** | Your account is saved and the password reads from Keychain without a prompt. |
| **Messages access** | Auto KVPN has Full Disk Access. |
| **KAIST texts** | KVPN texts reach this Mac. It shows the last one's age, such as "Last KVPN text received 9 h ago", normal between renewals. It turns red when a requested text missed the sign-in's deadline, until a later one arrives, and when Messages here has no texts. |
| **Notifications** | macOS allows Auto KVPN's alerts. |
| **Automatic SMS** | The switch is on. |

1. Under **KAIST password**, choose **Open Account Settings…**. Enter your KAIST ID, KAIST password and realm, then choose **Save**. The password stays in your login Keychain. If Setup shows your account is saved, the password field still stays blank. Credentials of the older `kvpn` terminal tool are not imported.
2. Back in **Setup**, choose **Connect**. The status panel opens at the menu bar shield and shows sign-in progress and any required action. If **System helper** has a problem, follow its repair or installation instructions first.
3. If the app asks for the SMS code, choose **Enter Verification Code…** and type the current code. Once connected, Auto KVPN renews and restores the connection until you disconnect.

For automatic SMS codes, turn on **Text Message Forwarding** for this Mac in the iPhone's Messages settings. Under **System Settings → Privacy & Security → Full Disk Access**, enable Auto KVPN, adding `/Applications/AutoKVPN.app` if needed. Choose **Quit & Reopen** if offered, then **Check Again** in Setup. If Setup cannot identify the KVPN sender, enter the next code manually. To type every code, turn **Automatic SMS** off: Messages is then never read, and the three Messages items show **Off by choice**, which is not a problem.

**Send Test Notification** reports whether macOS accepted the test and where to look, without touching the VPN. Focus can still suppress presentation.

If a saved account needs permission, choose **Settings → Account → Allow Keychain Access…**. In the macOS dialog, choose **Always Allow** to permit later launches. You do not need to re-enter the KAIST password. Setup verifies that the password can be read without a prompt.

The app keeps the KAIST password in memory while a connection is requested, including through sleep and renewal. After an upgrade or an app restart it reads the password once, without a dialog, as soon as it finds the existing session. Disconnect, changing accounts, a rejected password or app exit clears that copy. It is never written outside Keychain. Saving a password for the same account keeps a working tunnel. Changing the KAIST ID or realm restarts the connection. While a sign-in waits for its SMS code, **Save** of another account is disabled and says why, because a new sign-in would request another code.

## Reading the status panel

| Shield | State | Meaning |
| --- | --- | --- |
| Filled with a lock | Connected | The tunnel is configured and the latest KAIST DNS check through it succeeded. |
| Half filled | Connecting | Checking the path, signing in, waiting for an automatic code, starting or checking the tunnel. |
| Outlined lock | Renewing | The same steps while a renewal replaces the session, after KAIST ended it at expiry or after **Renew Session…**. The VPN is offline for about a minute. |
| Crossed out | Waiting | A path check failed or an automatic retry is scheduled. The menu names the cause. |
| Exclamation mark | Action required | The menu explains what needs attention and offers the relevant action. |
| Outline | Off | No connection is requested. During shutdown, read the message until it says Disconnected. |

The panel shows the path to KAIST as **Network › Internet › KVPN server › Sign-in › Tunnel › KAIST**, with the observed links and the first one that is broken. Apple's separate connectivity check is supporting evidence, not proof that every internet service works.

| What the panel says | What to do | What happens next |
| --- | --- | --- |
| No network, unavailable server or tunnel recovery | Wait, or fix the named network problem. | Auto KVPN checks again. When a retry is scheduled, its countdown is shown. |
| Network sign-in or DNS settings needed | Use the offered network action. | The next path check detects recovery. No VPN code is requested before the path works. |
| Waiting for an automatic SMS code | Wait for Messages forwarding. Keep the panel open or enable alerts in case a confirmation follows. If the text is already on your iPhone, you can choose **Enter Verification Code…** and type it. | The panel shows the deadline, such as "Waiting for the KVPN text until 14:32:10", and counts down. The attempt reads a fresh code until then, at most five minutes after it started. The first code sent, read or typed, is used. |
| The KVPN text has not reached this Mac | If the text is on your iPhone, choose **Enter Verification Code…** and type it by the time shown. Otherwise keep waiting. | Shown 20 s after the request when Messages has not supplied the code. Messages is still read until the deadline. |
| Messages permission or forwarding missing | Use the named settings action. You can type the current code while the attempt is open. The code dialog says until when, such as "Enter by 14:32:10". | Restored Messages access is detected without requesting another SMS. |
| No KVPN text reached this Mac, or no SMS code was received | Fix any named permission problem, then choose **Retry Now**. | The code dialog closes. A new attempt requests a new code, which invalidates the earlier one. |
| Another KVPN session is active | Choose **Replace Other Session** only if that session may be disconnected. Otherwise choose **Disconnect**. | The same verified sign-in continues. No second SMS is needed. |
| Session confirmation expired | Choose **Sign In Again** or **Disconnect**. | A new sign-in may request another SMS, and asks again if KAIST still reports an active session. |
| Sign-in failed or was interrupted after an SMS request | Choose **Retry Now** when ready. | Automatic sign-in pauses so that codes are not requested again and again. Retry is available at once. |
| Account, installation or unexpected error | Follow the named action. For a repeated unexpected error, inspect **Settings → Activity → Recent Diagnostic Messages** and report it. | Account errors pause automatic sign-in. Retry is available once the attempt ends. |

**Replace Other Session** confirms the pending sign-in and may end a connection on another device. It uses the time left in the five-minute sign-in attempt, and the panel counts down to that deadline. If it expires, the other session stays active and **Sign In Again** starts a fresh sign-in. Disconnect, account changes, sleep, a network change or an app restart ends the pending confirmation.

While a code is awaited, saving the same account or choosing **Allow Keychain Access** leaves the attempt and its code dialog as they are, and no control requests another text.

There is no hourly sign-in quota. Network and tunnel recovery stay automatic, with retries at most 30 seconds apart. Once an SMS has been requested, a failed or interrupted sign-in pauses instead, and **Retry Now** starts a new attempt at once. The pause lasts through network changes and sleep while the app runs. Connect, an account change or restarting the app also start a new attempt. KAIST can still reject or limit requests itself.

Click the shield to open the live status panel. Connected is green, and Action required is amber with an exclamation mark. Choose **Settings → General → Menu Bar Icon → Monochrome** for the system appearance, which keeps the exclamation mark. Connection changes appear at once while the panel is open. Statistics, connection duration and the history axis refresh every five seconds by default. Choose **Settings → General → Statistics refresh** for 2, 5, 10 or 30 seconds. This changes only the display, not how often the network is checked.

The action for a problem appears beside its explanation. Click the **Performance** or **Connection Details** heading to expand it. **Help**, **Settings** and the **More actions** menu stay at the bottom.

When connected, **Disconnect** appears beside the status. The lines below show when the session renews, the time remaining and what traffic uses KVPN. The panel's last line is Setup's summary with the one problem's fix button, such as **1 problem: Notifications off · Allow Notifications**, or **Open Setup** for several. A Keychain warning on a working tunnel appears there as the **KAIST password** problem. Choose **Renew Session…** beside the renewal time to start a fresh session early. The confirmation explains the interruption before you choose **Cancel** or **Renew Session**. **Activity…** beside History opens saved connection activity. **More actions → About Auto KVPN** names the installed version and source commit.

### Connection history

Choose **15 min**, **1 h**, **6 h** or **24 h**. The timeline, recovery counts, renewal count and performance summaries all use that period, ending at the latest display update. Click or drag on the history bar to see the exact time and observed state. A selected time stays fixed while the axis advances. Choose **Clear Selection**, or change the period, to remove it. Unknown spans say **No observation**. VoiceOver can adjust the bar to inspect times.

| Reading | Meaning |
| --- | --- |
| Connected | The app observed a configured tunnel with a successful latest KAIST check. |
| Recovering | A connection was requested and the app was connecting or retrying, including the first connection attempt. |
| Awaiting action | The connection needed you, such as correcting account details or entering a code. |
| Off/asleep | No connection was requested, or macOS had reported sleep. |
| Blank span | No observation is available. It is not counted as healthy time. |
| Recovered automatically | The app restored a lost connection without any action or manual retry. |
| Recovered after action | The connection returned after the app needed action, or after a manual retry or code. |
| Completed renewals | A renewal after KAIST ended the session, or a requested renewal, finished and the new tunnel answered. |
| Last recovery | Duration of the latest completed recovery in the period, excluding known sleep. |

All three counts use the time the connection returned or the renewal completed. A renewal without a problem counts only under **Completed renewals**. A renewal that needed action counts once under **Recovered after action** and once under **Completed renewals**. Disconnect followed by Connect starts a new request. Times show their date when they fall on another day, and their year when they fall in another year.

After an upgrade or an app restart, Keychain access may need permission while the existing tunnel still works. The panel asks for it at once, and the tunnel keeps running and being checked. The warning is not counted as a problem. If it is still open when KAIST ends the session, the renewal records that it needed action.

History covers at most 24 hours, is held in memory and resets with the app. Gaps in observations stay blank. It shows observed app state, not continuous SSH availability, so there is no uptime percentage.

### Saved connection activity

Choose **Recent Problems** beside History for up to three problems. Choose **Activity…** there, or **Settings → Activity**, to browse the full local record, which survives app restarts. Use **24 Hours**, **7 Days** or **30 Days** to set the period. Activity uses the same three counts as History. The Events filter chooses the rows, and **Newer** and **Older** move between pages.

A problem records the first observed cause. Retries for the same problem update one entry when the connection returns or the request ends. A failed first connection is a problem even if it never recovers.

Choose **Renewals** to see renewals at expiry and requested renewals, including interrupted ones. A row shows the logout result of a requested renewal, whether action was needed, and the time the new tunnel took to reach KAIST. **Renewal Details** shows the app build, when each stage began (password check, stopping the previous session, sign-in, SMS request, tunnel setup), and the first and latest distinct issues. When observed, it also shows how the transport stopped, fixed network failure codes, whether a failed network hook belonged to setup or teardown, the logout's HTTP status or URL error, and a Keychain error number. A restart marks an unfinished renewal **Outcome unknown** and keeps any need for action already observed.

Activity keeps up to 30 days and 1,000 entries on this Mac, unresolved entries first. The oldest saved date is shown beneath the list. Entries hold times, categories, fixed outcomes and durations, and no account IDs, network names, IP addresses, cookies, passwords, SMS codes or probe samples. **Clear Activity…** removes the saved entries without changing the connection or account.

**Recent Diagnostic Messages** keeps the newest messages of the current app run, up to 200 entries within 16 KiB, each cut at 2 KiB. `auto-kvpn activity` prints the same messages. Review them before sharing.

### Performance

**Performance** answers two questions:

- **Extra delay via KVPN:** **Compare Routes** sends two DNS requests at once to the same KAIST DNS server, one through the tunnel and one over the physical network. **20 ms more through KVPN** means the request took 20 ms longer through the VPN, and a faster VPN path shows as **less through KVPN**. Both paths must answer, so a blocked direct path makes the comparison unavailable.
- **Routine checks:** **KAIST DNS** checks the tunnel and **Connectivity check** uses Apple's service outside KVPN. Each shows its own delay, check time and answer count.

A comparison does not disconnect, sign in, change routes or download anything. One runs at a time, and a result from a changed connection is discarded. It measures the difference between two routes to one DNS service, including network and server variation. It cannot isolate encryption cost, predict every SSH host, or measure download speed. **Typical** is the median after at least three successful pairs in the period. A long period can mix networks, so use a short one for the current location.

Routine checks use this guide to response delay:

| Delay | Label | Interpretation |
| --- | --- | --- |
| Below 100 ms | Low delay | A short response time. A 30 ms result falls here. |
| 100–199 ms | Moderate delay | May be noticeable in repeated interactive exchanges. |
| 200 ms or more | High delay | Delays may become intrusive for interactive work. |

These bands are guidance, not KAIST requirements or a rating of your SSH session. They follow [Microsoft's remote-interaction guidance](https://learn.microsoft.com/en-us/azure/virtual-desktop/insights-use-cases#high-latency) on round-trip times below 100 ms and above 200 ms, applied approximately. DNS timing also includes resolver processing and caching, as [Google's DNS performance guide](https://developers.google.com/speed/public-dns/docs/performance) explains. A failed check is not given a slow number.

Routine checks run about once a minute while the tunnel is configured. Readings older than 90 seconds are **Out of date**. **Typical** is the median of successful checks after at least three answers. Answer counts describe samples, not continuous uptime.

Units scale with the value: bytes to GB, ms or seconds. **Connection Details** groups the network, address, connection times and traffic. Traffic totals restart when the tunnel is rebuilt. **Today** shows recovered interruptions and the longest observed gap in the Mac's local calendar day.

## Sleep, moving and renewal

The app does not keep the Mac awake. On wake or a network change, it rebuilds the transport with the existing session when possible. A working session is never ended early. The panel shows the session's estimated expiry as its renewal time. After that time, the app waits until KAIST ends the session and the tunnel closes, then signs in again, without a logout because the session has already ended. A renewal missed during sleep runs after wake once the network is available.

**Renew Session…** replaces a working session at once. The app first checks that it can read the password without a prompt, and keeps the current tunnel open if access needs attention. It then closes the transport, removes its routes and logs out before signing in again. A failed logout is recorded and may lead to a session confirmation. Every renewal can interrupt SSH or transfers and can require a fresh code.

Automatic retries wait 2, 5, 10, 20 and then at most 30 seconds. Wrong credentials, conflicting sessions and unexpected sign-in pages pause automatic sign-in until corrected.

While the tunnel is configured, the app checks KAIST through it about once a minute. One unanswered check is repeated after ten seconds and changes nothing on its own, because a single reply can be lost. Two in a row rebuild the transport, without a new SMS while the session is usable.

With alerts enabled, Auto KVPN notifies you when action is required or an outage lasts. A renewal is announced once: "Renewing the KVPN session. About a minute offline." A second alert about the renewal comes only when it needs your action, and the announcement clears when the connection is back. Click a notification to review current status. Time known to be offline or asleep does not count toward an outage alert. **Recent Diagnostic Messages** records whether macOS accepted each alert.

**Quit and Disconnect** waits for the helper to confirm shutdown. If it cannot be confirmed, the app explains why and stays open unless you choose **Quit Anyway**. Quit leaves the connection off, also after the next login.

## Commands and automation

After setup, programs running as your Mac user can use the same controller without administrator prompts:

```sh
auto-kvpn connect
auto-kvpn status
auto-kvpn status --json
auto-kvpn activity
auto-kvpn disconnect
auto-kvpn --version
```

Connect keeps the connection requested, and Disconnect turns it off. Both start the installed app if needed. Their success means the request was accepted, not that connection or cleanup has finished, so poll status for the result. Status and Activity do not start the app. There is no single-session mode, password argument, code argument or command to replace another session.

While connecting or connected, repeated Connect requests keep the same attempt or transport and request no code. After an error that needs attention, Connect retries. Opening the app again leaves the running instance in charge.

| JSON field | Meaning |
| --- | --- |
| `format` | The report's format, `"1.0"`. A new minor number only adds fields. A script should refuse another major number. |
| `version`, `build` | Running app version, plus app, helper and OpenConnect identities. |
| `requested` | Whether the connection is requested. |
| `connection` | `off`, `connecting`, `renewing`, `waiting`, `needs-you` (shown as Action required) or `connected`. |
| `message`, `fix` | Explanation and offered action, or null for no action. |
| `deadline` | Until when a typed code or a consent to replace another session is accepted, or null. |
| `path` | Each link as `ok`, `broken` or `unknown`. |
| `tunnel` | When connected: interface, address, split or full routing, and the `connected_at`, `session_started_at` and `renews_at` times when available. |
| `statistics` | Today's recovered interruptions and longest observed gap in seconds, latest delays in milliseconds, and tunnel byte counts when available. |
| `statistics.monitoring_since` | Start of this app's observations. Recovery and renewal totals count from this time. |
| `statistics.automatic_recoveries`, `recoveries_needing_attention`, `expiry_renewals`, `requested_renewals` | Totals since the app started. `expiry_renewals` counts verified renewals after KAIST ended a session at expiry, and `requested_renewals` those started with **Renew Session…**. The panel sums both for its period. |
| `statistics.first_connected_at`, `last_renewal_at`, `last_recovery` | Observed milestones. Last recovery includes `completed_at`, `seconds` and `needed_attention`. |
| `statistics.vpn_check`, `network_check` | `checked_at`, `fresh`, `interpretation`, last-hour sample and answer counts and `median_ms_last_hour`, when available. Independent of the panel's period. |

These operations never return passwords, cookies or SMS codes. They do not grant access to a remote computer, whose own access rules still apply.

## Troubleshooting

- **Connected, but SSH fails:** Connected checks a KAIST DNS service, not your PC. Confirm the hostname, port and the remote machine's availability through an authorized route. Read the path and Activity first.
- **No automatic SMS:** check that **Automatic SMS** is on in Setup, follow the first-connection steps above and **Check Again**. A pending attempt can pick up restored Messages access. If macOS restarts the app, a new attempt requests a fresh code.
- **Office Ethernet has no DNS after moving the dock:** macOS can create a different network service for a dock on another port. The menu may name a sibling service with saved settings. Compare the services in Network Settings. For the KAIST office connection, the DNS addresses may be `143.248.1.177` and `143.248.2.177`. Enter the values your network requires for the active service, or return to the original port. This is a likely cause to check, not a proven one.
- **Saved password is inaccessible:** choose **Settings → Account → Allow Keychain Access…**, then **Always Allow** in the macOS dialog. This reads the existing password and does not replace it. If no item exists, save the KAIST password in Account. Background reads never open a Keychain dialog. An access error does not mean your KAIST password is wrong, and never deletes it.
- **Saved settings cannot be read:** the app keeps the file and names its path. Restore it from backup, or move it aside and reopen the app to set up again. For a newer format, the app names it, such as "format 3.0". Reinstall the newer app first.
- **Temporary route or DNS cleanup failure:** the helper retries by itself, also after Disconnect. It starts no new tunnel and sends no logout through unconfirmed old routes. A corrupt ownership journal is kept and needs a Mac restart. Reinstalling is not the answer to a passing network-hook failure.
- **The tunnel failed or would not set up:** the helper keeps a redacted record of OpenConnect's messages and its own network steps. An administrator account can read it without `sudo`:

  ```bash
  tail -n 50 /Library/Logs/auto-kvpn/transport.log
  ```

  It holds no cookies, codes, passwords, user names or phone numbers. It does hold IP addresses and times, in at most two files of 1 MiB each.
- **Helper unavailable:** a busy Mac can delay the helper's reply, so Auto KVPN reports it only after three status checks in a row go unanswered, about 30 seconds. If it stays unavailable, use **Repair Installation…**. An incompatible helper needs the [upgrade procedure](installation.md#upgrade) so that both components match.
- **Removal or update failed:** follow [installation recovery](installation.md#failed-upgrades-and-downgrades). Keep any reported backup until recovery is complete.

When reporting a problem, include the app, helper and runtime versions, the macOS version, the network type, the expected result, the observed state and steps to reproduce it. For a renewal problem, include its outcome and **Renewal Details**. Diagnostic messages and status may include network names, addresses or account details, so review and redact them first. Never share passwords, SMS codes, cookies, raw sign-in responses or Messages files.

## Limits

- Existing SSH sessions, transfers and downloads may break across sleep, network moves or upgrades. Restoring the tunnel cannot restore every application connection.
- A lost path may take about seventy seconds to notice: two checks ten seconds apart, after up to a minute. The shield is a periodically checked indication, not continuous proof of reachability.
- Only IPv4 is supported. Excluded routes and IPv6 tunnel addresses are refused. There is no kill switch: if the tunnel fails, traffic follows whatever routes remain.
- The gateway supplies routes. Split routing sends only the supplied networks through KVPN and uses KAIST DNS for KAIST names. Full routing sends IPv4 traffic and DNS through KAIST. The menu says which is active.
- Captive portals need a browser. The KVPN server must be reachable before sign-in.
- The app starts after login. It cannot renew while the Mac is asleep or logged out, without internet, or when sign-in needs you.
- Automatic SMS depends on iPhone forwarding, macOS permissions and recognizing the sender. KAIST can change its sign-in pages and break this unofficial client.
- OpenConnect's `nc` protocol is experimental, and the transport uses the deprecated macOS `sandbox-exec`. Future macOS versions may break either.
- Not yet observed on a real Mac and network, only tested against stand-ins: the VPN server's route while moving between networks, renewal after KAIST ends a session, and an upgrade that keeps the session. Whether KAIST then asks to replace the ended session, and whether macOS keeps Keychain access for a rebuilt app, are not known yet.
