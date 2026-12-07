# Using Auto KVPN

Choose **Connect** once. Auto KVPN restores and renews the requested connection until **Disconnect** or **Quit and Disconnect**. Closing the menu or Settings does not stop it. For installation, updates and removal, read the [installation guide](installation.md).

## First connection

After installation, Auto KVPN opens **Setup** when the account or system helper needs attention. With setup ready, the status panel opens and explains the first step or shows progress on your requested connection. Click the shield or reopen the running app from Finder to review status.

1. Under **KAIST account**, choose **Set Up Account…**. Enter your KAIST ID, KAIST password and realm, then choose **Save**. The password stays in your login Keychain. If Setup shows your account is saved, the password field still stays blank. Earlier terminal-tool credentials are not imported.
2. Back in **Setup**, choose **Connect**. The status panel opens at the menu bar shield and shows sign-in progress and any required action. If **System helper** needs attention, follow its repair or installation instructions first.
3. If the app asks for the SMS code, choose **Enter Verification Code…** and type the current code. Once connected, Auto KVPN renews and restores the connection until you disconnect.

**Settings → Setup → Optional** has two options. You can enter SMS codes manually with both off.

- **Automatic SMS codes.** Turn on **Text Message Forwarding** for this Mac in the iPhone’s Messages settings. Under **System Settings → Privacy & Security → Full Disk Access**, enable Auto KVPN. Add `/Applications/AutoKVPN.app` if needed. Choose **Quit & Reopen** if offered, then **Check Again** in Setup. The check verifies Messages access and recognizes the KVPN sender from a recent code. Enter the next code manually if Setup cannot identify the sender.
- **Notifications.** Choose **Enable Alerts…** or open **Notification Settings…** to review macOS permissions. When alerts are available, **Send Test Notification** reports whether macOS accepted the test and where to look. The VPN keeps running. Look for a banner with **Alerts on**, or check Notification Center with **Alerts quiet**. Focus can still suppress presentation.

If a saved account needs permission, choose **Settings → Account → Allow Keychain Access…**. In the macOS dialog, choose **Always Allow** to permit later launches. You do not need to re-enter the KAIST password. Setup verifies that the secret can actually be read without a prompt.

The app retains the KAIST password in memory while a connection is requested, including through sleep and renewal. After an upgrade or an app restart it reads the password once, without a dialog, as soon as it finds the existing session. Disconnect, changing accounts, a rejected password or app exit clears that copy. It is never written outside Keychain. Saving a password for the same account preserves a working tunnel. Changing the KAIST ID or realm restarts the connection.

## Reading the status panel

| Shield | State | Meaning |
| --- | --- | --- |
| Filled with a lock | Connected | The tunnel is configured and the latest KAIST DNS check through it succeeded. |
| Half filled | Connecting | Checking the path, signing in, waiting for an automatic code, starting or checking the tunnel. |
| Crossed out | Waiting | A path check failed or an automatic retry is scheduled. The menu names the cause. |
| Exclamation mark | Action required | The menu explains what needs attention and offers the relevant action. |
| Outline | Off | No connection is requested. During shutdown, read the message until it says Disconnected. |

The path lists the observed links and the failure preventing progress. The separate Apple connectivity check is supporting evidence, not proof that every internet service works: **Network › Internet › KVPN server › Sign-in › Tunnel › KAIST**. Pending replacement confirmation is not marked as a rejected sign-in.

| What the panel says | What to do | What happens next |
| --- | --- | --- |
| No network, unavailable server or tunnel recovery | Wait, or fix the named network problem. | Auto KVPN checks again. When a retry is scheduled, its countdown is shown. |
| Network sign-in or DNS settings needed | Use the offered network action. | The next path check detects recovery. No VPN code is requested before the path works. |
| Waiting for an automatic SMS code | Wait for Messages forwarding. Keep the status panel open or enable alerts for any confirmation. | The pending attempt reads a fresh code until the sign-in ends, at most five minutes after it started. |
| Messages permission or forwarding missing | Use the named settings action. You can enter the current code manually while the attempt remains open. | Restored Messages access can be detected without requesting another SMS. |
| SMS verification timed out | Fix any named permission problem, then choose **Retry Now**. | The code dialog closes and the status panel shows the next action. A new attempt requests a new code. |
| Another KVPN session is active | Choose **Replace Other Session** only if that session may be disconnected. Otherwise choose **Disconnect**. | The same verified sign-in continues. No second SMS or sign-in attempt is needed. |
| Session confirmation expired | Choose **Sign In Again** or **Disconnect**. | A new sign-in may request another SMS. If KAIST still reports an active session, confirm again. |
| Sign-in failed or was interrupted after an SMS request | Choose **Retry Now** when ready. | Automatic sign-in pauses to prevent repeated code requests. Retry is available immediately. |
| Account, installation or unexpected error | Follow the named action. For a repeated unexpected error, inspect **Settings → Activity → Recent Diagnostic Messages** and report it. | Account errors pause automatic sign-in. Retry is available immediately after the attempt ends. |

**Replace Other Session** confirms the pending gateway exchange. It may end a connection on another device. Confirmation uses the time left in the five-minute sign-in attempt. The panel shows the deadline and counts down every second while visible. If the exchange expires, the other session stays active and **Sign In Again** starts a fresh sign-in. A fresh attempt can require a new SMS and asks again before replacing an active session. Disconnect, account changes, sleep, a network change or an app restart ends the pending exchange. A saved expiry time never establishes session ownership. Choose **Replace Other Session** in the status panel to authorize replacement of the current session.

There is no hourly sign-in quota. Network and tunnel recovery remain automatic, with retry backoff capped at 30 seconds. Once an SMS request has begun, a failed or interrupted sign-in pauses to avoid repeating codes. **Retry Now** starts a new attempt immediately. This pause survives network changes and sleep while the app is running. Explicit Connect, account changes or restarting the app can also start a new attempt. Successful session renewal remains automatic. KAIST can still reject or limit requests independently.

Click the shield to open the live status panel. Its default colors are green for Connected and amber for Setup required or Action required. An exclamation mark marks required action in either icon style. Choose **Settings → General → Menu Bar Icon → Monochrome** for the system appearance. Connection changes and their actions appear immediately while it is open. Statistics, connection duration and the history axis refresh every five seconds by default. Choose **Settings → General → Statistics refresh** for 2, 5, 10 or 30 seconds. The timer stops when the panel closes. This controls display refresh only, not network-check or authentication frequency. Each probe retains its actual measurement time.

The action for a connection problem appears beside its explanation. The panel gives instructions extra room when the screen allows it. Click anywhere on the **Performance** or **Connection Details** heading to expand it. These sections keep their expansion state through updates. Opening the panel returns to the top. **Help**, **Settings** and the **More actions** menu stay at the bottom.

When connected, **Disconnect** appears beside the status. The lines below show when the session renews, the time remaining, what traffic uses KVPN, and the SMS and notification settings. Choose **Renew Session…** beside the renewal time to start a fresh session early. The confirmation explains the interruption before you choose **Cancel** or **Renew Session**. **Connection Details** shows the current connection duration. **Activity…** beside History opens saved connection activity. **More actions → About Auto KVPN** identifies the installed version and source commit.

### Connection history

Choose **15 min**, **1 h**, **6 h** or **24 h**. The timeline, recovery counts, renewal count and performance summaries all use that period ending at the latest display update. The period selection lasts until the app restarts. Click or drag on the history bar to see the exact time and observed state. A selected time stays fixed while the axis advances. Choose **Clear Selection** to remove the marker, or change the period to clear it. Unknown spans say **No observation**. VoiceOver can adjust the bar to inspect times.

| Reading | Meaning |
| --- | --- |
| Connected | The controller observed a configured tunnel with a successful latest KAIST check. |
| Recovering | A connection was requested and the app was connecting or retrying. Includes the first connection attempt. |
| Awaiting action | Automatic progress required user action, such as correcting account details or entering a code. This is the historical form of **Action required**. |
| Off/asleep | No connection was requested, or macOS had reported sleep. |
| Blank span | No observation is available. It is not counted as healthy time. |
| Recovered automatically | The app restored a lost connection without requiring action or a manual retry. |
| Recovered after action | The connection returned after the app required action or received a manual retry or code. |
| Completed renewals | A renewal after KAIST ended the session, or a requested replacement, finished and the new tunnel answered. |
| Last recovery | Duration of the most recent completed recovery in the selected period, excluding known sleep. |

All three counts use the time the connection returned or the renewal completed. A renewal that runs without a problem counts only under **Completed renewals**. If it hits a problem, History and saved Activity also record its recovery when the connection returns. Credential repair for the same account stays part of the same recovery. A renewal that needed action counts once under **Recovered after action** and once under **Completed renewals**. Explicit Disconnect followed by Connect starts a new request. First connection and last renewal in **Connection Details** always include the local date. Elsewhere, times include the date when they refer to a different local day and the year when it differs from the current year. A selected point includes seconds even across midnight.

After an upgrade or an app restart, Keychain access may need permission while the existing tunnel still works. The panel asks for it at once, and the tunnel keeps running and being checked. The warning is not counted as a problem, and an independent network recovery is counted separately. If the warning is still open when KAIST ends the session, the renewal records that it needed action.

History summaries cover at most 24 hours. Their bounded observations are held in memory and reset with the app. No earlier history is invented when selecting a longer period. Long gaps in controller observations remain blank. This is observed app state, not continuous SSH availability, so the app does not present a precise uptime percentage.

### Saved connection activity

Choose **Recent Problems** beside History for up to three problem entries. Choose **Activity…** there, or **Settings → Activity**, to browse the full local record. The saved record survives app restarts. Use **24 Hours**, **7 Days** or **30 Days** to set the period. Activity uses the same three counts as History. Completed outcomes use their completion time. Rows without a recorded completion time, including older entries, use the saved time. The Events filter controls which rows are listed. Use **Newer** and **Older** to move between pages.

A problem records the first observed cause. Retries for the same problem update one entry when the connection returns or the request ends. Recovery durations exclude known sleep. A failed first connection is a problem even if it never recovers.

Choose **Renewals** to see renewals at expiry and requested renewals, including interrupted attempts. The row shows the logout result of a requested renewal, whether action was needed and the elapsed time if the replacement tunnel reached KAIST. Open **Renewal Details** for the originating app build, first observed times for credential preflight, the previous session stopping, sign-in, the SMS request and tunnel setup, and the first and latest distinct issues.

When captured, the transport stop includes its duration, process exit status or signal, and whether the helper sent SIGKILL after its grace period. Renewal Details also retains fixed network failure codes and whether a failed network hook belonged to setup or disconnection. The later HTTPS logout result can include an HTTP status or a URL error number. A failed credential read can include its Keychain error number. Earlier entries keep the observations available when they were saved. A restart marks an unfinished attempt **Outcome unknown** and preserves any observed need for action. A successful KAIST check verifies the replacement tunnel through DNS.

Activity keeps up to 30 days and 1,000 entries on this Mac. At the entry limit, it keeps unresolved entries before retaining the newest completed entries. The oldest saved date is displayed beneath the list. Entries contain timestamps, event categories, fixed outcomes and durations. They store no account IDs, network names, IP addresses, cookies, passwords, SMS codes or probe samples. **Clear Activity…** removes the saved entries without changing the connection or account. Cleared entries stay removed when their outcome arrives.

**Recent Diagnostic Messages** keeps the newest messages from the current app run, up to 200 entries within a 16 KiB encoded response. Individual messages are truncated at 2 KiB. It is the same diagnostic stream reported by `auto-kvpn activity`. Review those messages before sharing them.

### Performance

**Performance** separates two questions:

- **Extra delay via KVPN:** choose **Compare Routes** for two concurrent DNS requests to the same KAIST DNS server, one bound to the tunnel and one to the physical interface. A result such as **20 ms more through KVPN** means that request took 20 ms longer via the VPN. A faster VPN path is shown as **less through KVPN**. Both paths must answer. If direct access is blocked, the comparison is unavailable.
- **Routine checks:** **KAIST DNS** observes the tunnel and **Connectivity check** uses Apple’s service outside KVPN. Each has its own delay, check time and answer count. Compare Routes measures the difference using matched requests to the same destination.

Compare Routes updates its result automatically when the bounded check finishes. It does not disconnect the VPN, sign in, change routes or run a download test. One comparison can be in flight. Results from a changed connection are discarded. The direct request deliberately travels outside KVPN, including when the gateway supplies full routing.

The paired result measures the difference between two routes to one DNS service. It includes network and server variation. It cannot isolate encryption overhead, predict every SSH host, or measure download-speed loss. Repeat it when useful and look at **Typical**, the median after at least three successful pairs in the selected period. A single pair is only one observation. A long selected period can include different networks or DNS servers, so use a shorter period when comparing the current location.

For each routine check, Auto KVPN uses this practical response-delay guide:

| Delay | Label | Interpretation |
| --- | --- | --- |
| Below 100 ms | Low delay | A short response time. A 30 ms result falls here. |
| 100–199 ms | Moderate delay | May be noticeable in repeated interactive exchanges. |
| 200 ms or more | High delay | Delays may become intrusive for interactive work. |

These are application guidance bands, not KAIST requirements or a measured rating of your SSH session. Their reference is [Microsoft's remote-interaction guidance](https://learn.microsoft.com/en-us/azure/virtual-desktop/insights-use-cases#high-latency), which discusses round-trip times below 100 ms and above 200 ms. Applying those bands to Auto KVPN's checks is an approximate interpretation. DNS timing also includes resolver processing and cache behavior, as explained by [Google's DNS performance guide](https://developers.google.com/speed/public-dns/docs/performance). A failed check is not assigned a slow numeric value.

Routine checks run about once per minute while the tunnel is configured. Each reading includes its own check time. Readings older than 90 seconds are **Out of date**. **Typical** is the median of successful checks, shown after at least three answers. Answered counts include failures in the denominator and describe samples, not continuous uptime.

Display units scale automatically: byte totals use bytes, KB, MB or GB as appropriate, and delays use ms or seconds. **Connection Details** groups the network, address, connection times and traffic together. Traffic totals restart when the tunnel is rebuilt. **Today** shows recovered interruptions and the longest observed gap in the Mac’s local calendar day. Recovery durations exclude known sleep. Machine-readable values keep their named base units.

## Sleep, moving and renewal

The app does not keep the Mac awake. On wake or a network change, it rebuilds the transport using the existing session when possible. A working session is never ended early. The status panel shows the session's estimated expiry as its renewal time. After that time, the app waits until KAIST ends the session and the tunnel closes, then signs in again. It does not stop the tunnel or log out first, because the session has already ended. A tunnel that stops answering past its expiry is closed and renewed. A renewal missed during sleep runs after wake when the network is available.

**Renew Session…** replaces a working session at once. Before closing the tunnel, the app verifies that credentials are available without a prompt. If access needs attention, it keeps the current tunnel open while you resolve it. When credentials are ready, the app closes its transport, removes its routes and sends a separate logout request before signing in again. Logout has a 15-second timeout. A failed logout is recorded and may still lead to a session-confirmation prompt. Replacing another session requires separate consent. Every renewal can interrupt SSH or transfers and can require a fresh verification code.

Automatic retries wait 2, 5, 10, 20 and then at most 30 seconds. No-network waiting uses macOS events and a slower fallback check where the path check detected the outage. Wrong credentials, conflicting sessions and unexpected sign-in pages pause automatic authentication until corrected.

While the tunnel is configured, the app checks KAIST about once per minute. It tries the supplied DNS servers through the tunnel within one five-second budget, and sends each question up to three times. One unanswered check is repeated after ten seconds and changes nothing on its own, because a single reply can be lost. Two unanswered checks in a row rebuild the transport, even if it never answered. This does not request another SMS while the existing session is usable. A network event can trigger recovery sooner.

The helper is checked every ten seconds while awake. Routine probe rounds do not overlap. Traffic counters are read when displaying status. There is no traffic capture or telemetry. With alerts enabled, Auto KVPN asks macOS to notify you when action is required or an online outage persists. Click a notification to review current status. The shield and status panel also show the action. **Recent Diagnostic Messages** records whether macOS accepted scheduling an alert. Time known to be offline or asleep is excluded from outage alerts.

**Quit and Disconnect** waits for the helper to confirm shutdown. If shutdown cannot be confirmed, the app explains the uncertainty and stays open unless you explicitly choose **Quit Anyway**. Normal Quit leaves connection intent off, including after the next login.

## Commands and automation

After initial setup, programs running as your Mac user can use the same controller without administrator prompts:

```sh
auto-kvpn connect
auto-kvpn status
auto-kvpn status --json
auto-kvpn activity
auto-kvpn disconnect
auto-kvpn --version
```

Connect keeps connection intent on. Disconnect turns it off. Both start the installed app if needed. Their successful exit means the request was accepted, not that connection or cleanup has finished. Poll status for the result. Status and Activity alone do not start the app. There is no single-session mode, password argument, code argument or command to replace another session.

While connecting or connected, repeated Connect requests keep the same attempt or transport. They do not request another code. After an error that needs attention, Connect retries when explicitly requested. Opening the app again leaves the existing instance in charge.

| JSON field | Meaning |
| --- | --- |
| `version`, `build` | Running app version, plus app/helper/OpenConnect identities. |
| `requested` | Whether the controller should keep the VPN connected. |
| `connection` | `off`, `connecting`, `waiting`, `needs-you` (displayed as Action required) or `connected`. |
| `message`, `fix` | Explanation and offered action, or null for no action. |
| `path` | Each link as `ok`, `broken` or `unknown`. |
| `tunnel` | When connected: interface, address, split/full routing, `connected_at`, `session_started_at` and `renews_at` timestamps when available. |
| `statistics` | Today's recovered interruptions and longest observed gap in seconds, latest delays in milliseconds, and available tunnel byte counts. |
| `statistics.monitoring_since` | Start of this app's observations. Recovery and renewal totals are since this time. |
| `statistics.automatic_recoveries`, `recoveries_needing_attention`, `expiry_renewals`, `requested_renewals` | App-lifetime totals. `expiry_renewals` counts verified renewals after KAIST ended a session at expiry. `requested_renewals` counts verified renewals started with **Renew Session…**. The status panel sums both kinds for its selected period. |
| `statistics.first_connected_at`, `last_renewal_at`, `last_recovery` | Available observed milestones. Last recovery includes `completed_at`, `seconds` and `needed_attention`. |
| `statistics.vpn_check`, `network_check` | `checked_at` when available, `fresh`, `interpretation`, last-hour sample/answer counts and `median_ms_last_hour` when available. Independent of the menu's selected period. |

These operations never return passwords, cookies or SMS codes. They do not grant authorization to access a remote computer. Separate host access rules still apply.

## Troubleshooting

- **Connected, but SSH fails:** Connected checks a KAIST DNS service, not your PC. Confirm the hostname, port and the remote machine's availability through an authorized route. Read the path and Activity first. A tunnel that stops answering is rebuilt after two unanswered checks in a row.
- **No automatic SMS:** follow the first-connection steps above and **Check Again**. A pending attempt can pick up restored Messages access. If macOS restarts the app, the cancelled attempt is not reused. A new attempt requests a fresh code.
- **Office Ethernet has no DNS after moving the dock:** macOS can create a different network service for a dock on another port. The menu may identify a sibling service with saved settings. Compare the services in Network Settings. For the KAIST office connection, the required DNS addresses may be `143.248.1.177` and `143.248.2.177`. Enter the values your network requires for the actual active service, or return to the original port. This is a diagnosis to check, not proof of the cause in every dock failure.
- **Saved password is inaccessible:** choose **Settings → Account → Allow Keychain Access…**, then **Always Allow** in the macOS dialog. This reads the existing password. It does not replace it. If no item exists, save the KAIST password in Account. Background reads never open a Keychain dialog. An access error does not mean your KAIST password is wrong, and never deletes it.
- **Saved settings cannot be read:** the app preserves the file and explains its path. Restore it from backup, or move it aside and reopen the app to set up again. For an unsupported newer format, reinstall the newer application first.
- **Temporary route or DNS cleanup failure:** the helper retries automatically, even after Disconnect. It does not start a new tunnel or send logout through unconfirmed old routes. A corrupt ownership journal is preserved and requires a Mac restart. Reinstalling is not the normal response to a transient network-hook failure.
- **The tunnel failed or would not set up:** the helper keeps a redacted record of OpenConnect's messages and its own network steps. An administrator account can read it without `sudo`:

  ```bash
  tail -n 50 /Library/Logs/auto-kvpn/transport.log
  ```

  It holds no cookies, codes, passwords, user names or phone numbers. It does hold IP addresses and times. It keeps at most two files of 1 MiB each.
- **Helper unavailable:** a busy Mac can delay the helper's reply. Auto KVPN reports it only after three status checks in a row go unanswered, about 30 seconds. If it stays unavailable, use **Repair Installation…**. A protocol mismatch requires the [upgrade procedure](installation.md#upgrade) so both components match.
- **Removal or update failed:** follow [installation recovery](installation.md#failed-upgrades-and-downgrades). Keep any reported backup until recovery is complete.

When reporting a problem, include the app/helper/runtime versions, macOS version, network type, expected result, observed state and reproducible steps. For a renewal problem, include the saved outcome and **Renewal Details**. Recent Diagnostic Messages and status may include network names, addresses or account-related details. Review and redact them before sharing. Do not share passwords, SMS codes, cookies, raw sign-in responses or Messages files.

## Limits

- Existing SSH sessions, transfers and downloads may break across sleep, network moves or upgrades. Restoring the tunnel cannot restore every application connection.
- A lost path may take about seventy seconds to be noticed: two checks ten seconds apart, after up to a minute. Probe and recovery time come on top. The shield is a periodically checked indication, not continuous proof of reachability.
- Only IPv4 is supported. Excluded routes and IPv6 tunnel addresses are refused. There is no kill switch. If the tunnel fails, traffic follows whatever routes remain on the Mac and its network.
- The gateway supplies routes. Split routing sends only the supplied networks through KVPN and uses KAIST DNS for KAIST names. Full routing sends IPv4 traffic and DNS through KAIST. The menu reports which is active. Unrelated browsing speed is not guaranteed.
- Captive portals need a browser. The KVPN server must be reachable before sign-in. Failure of Apple's separate connectivity check does not block a reachable KVPN server.
- The app starts after login. It cannot renew while the Mac is asleep or logged out, without internet, or when authentication requires user action.
- Automatic SMS depends on iPhone forwarding, macOS permissions and recognizing the sender. KAIST can change its sign-in pages and break this unofficial client.
- The copied OpenConnect `nc` protocol is experimental. The transport uses deprecated macOS `sandbox-exec`. Future OS compatibility is not guaranteed.
- The VPN server's own route, and its repair before each reconnection, are tested against a simulated routing table that reproduces what a Mac was seen to do. They have not yet been observed on a Mac moving between networks.
- Renewal after KAIST ends a session, and an upgrade that keeps the session, are tested against a simulated helper and controller. Whether KAIST then asks to replace the ended session, and whether macOS keeps Keychain access for a rebuilt app, have not yet been observed.
- Version 0.3.17 is an installation candidate. Live requested renewal, unattended renewal and physical network transitions require installed checks.
