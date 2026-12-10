# Using Auto KVPN

Choose **Connect** once. Auto KVPN restores and renews the requested connection until **Disconnect** or **Quit and Disconnect**. Closing the status panel, the status window or Settings does not stop it. For installation, updates and removal, read the [installation guide](installation.md).

## First connection

The first time Auto KVPN runs, and after each installation, it opens **Settings → Setup**, the one list of what Auto KVPN needs from this Mac and your iPhone. Its heading reads **Ready**, **1 problem: …** or **N problems**, and each item shows its state and, with a problem, the button that fixes it:

![Settings, Setup tab: the list of what Auto KVPN needs, each item with its state](images/settings-setup.png)

| Item | Ready when |
| --- | --- |
| **System helper** | The helper is installed, answers, and is the app's version. |
| **KAIST password** | Your account is saved and the password reads from Keychain without a prompt. |
| **Notifications** | macOS allows Auto KVPN's alerts. |
| **Automatic SMS** | The switch is on. Its two checks below show only while it is on. |
| ↳ **Messages access** | Auto KVPN has Full Disk Access. |
| ↳ **SMS code delivery** | The KVPN text, KAIST's SMS with each sign-in code, reaches Messages on this Mac: "Last one arrived 9 h ago" is normal between renewals. Red when a requested text missed the sign-in's deadline, because it was not forwarded, or KAIST did not send it or it has not arrived yet, until a later one arrives, or when Messages here has no texts. |

1. Under **KAIST password**, choose **Open Account Settings…**. Enter your KAIST ID, KAIST password and realm (KAIST Members, Visitors or Graduates), then choose **Save**. The password stays in your login Keychain. Account then shows what is saved, with no field to fill in. To use another KAIST ID or realm, or a changed password, choose **Change Account or Password…** there. Credentials saved by a `kvpn` command-line tool, such as choidjkaist/kvpn or Auto KVPN 0.1, are not imported.
2. Back in **Setup**, choose **Connect**. The status opens, in the panel at the menu bar shield or in the status window, and shows sign-in progress and any required action. If **System helper** has a problem, follow its repair or installation instructions first.
3. If the app asks for the SMS code, choose **Enter Verification Code…** and type the current code. The field shows what you type, so a typo is seen before it costs the sign-in. Once connected, Auto KVPN renews and restores the connection until you disconnect.

For automatic SMS codes, turn on **Text Message Forwarding** for this Mac in the iPhone's Messages settings. Under **System Settings → Privacy & Security → Full Disk Access**, enable Auto KVPN, adding `/Applications/AutoKVPN.app` if needed. Choose **Quit & Reopen** if offered, then **Check Again** in Setup. If Setup cannot identify the KVPN sender, enter the next code manually. To type every code, turn **Automatic SMS** off: Messages is then never read, **Automatic SMS** shows **Off by choice**, which is not a problem, and its two checks are hidden.

With **Automatic SMS** on, this Mac holds both factors of your KAIST sign-in: the password in your Keychain and the codes your iPhone forwards. Anyone who can use your Mac account can then sign in to KVPN as you. Full Disk Access lets Auto KVPN, and the sign-in worker it starts, read every file of your account that macOS protects, not only Messages. Auto KVPN opens only the Messages database, read-only, and keeps only the time of the newest KVPN text and the code it submits. To keep codes on your iPhone only, turn **Automatic SMS** off and remove Auto KVPN from Full Disk Access.

**Send Test Notification** reports whether macOS accepted the test and where to look, without touching the VPN. Focus can still suppress presentation.

If a saved account needs permission, choose **Allow Keychain Access…**, which the status, Setup's **KAIST password** and Account each offer first. Choose **Allow** in the macOS dialog. Auto KVPN then saves the password again from this build, so later launches read it without asking, whichever of **Allow** and **Always Allow** you chose. Account says whether access now lasts, and what to do if it does not. You do not need to re-enter the KAIST password. **Change Account or Password…** below it is for another KAIST ID or realm or a changed password. Saving the same password there also restores access, so either way works, but only the first needs nothing typed. Setup verifies that the password can be read without a prompt.

The app keeps the KAIST password in memory while a connection is requested, including through sleep and renewal. After an upgrade or an app restart it reads the password once, without a dialog, as soon as it finds the existing session. Disconnect, changing accounts, a rejected password or app exit clears that copy. It is never written outside Keychain. Saving a password for the same account keeps a working tunnel. Changing the KAIST ID or realm restarts the connection. While a sign-in waits for its SMS code, **Save** of another account is disabled and says why, because a new sign-in would request another code.

## Menu bar, Dock or both

**Settings → General → Show Auto KVPN in** chooses where the app appears. The choice applies at once.

| Choice | Menu bar | Dock and window |
| --- | --- | --- |
| **Menu Bar** (the default) | The shield, which opens the status panel | None |
| **Dock and Window** | None | The Dock icon and the status window |
| **Both** | The shield and its panel | The Dock icon and the status window |

The status window shows the same status as the panel, with the same controls. Its title names the state, such as "Auto KVPN: Connected", and the Dock icon carries the state's shield on a white badge, green or amber as in the menu bar. The window stays open while you work in other apps, keeps its place and width between launches, and can be made wider, up to 800 points, for a wider history bar. Its height follows its content: opening a section makes it taller below the heading you clicked and closing one makes it shorter, so the heading stays under the pointer. Where the screen is too short for everything, the window stops at the screen's bottom and scrolls. A notification click shows the status in the window when there is one, otherwise in the panel.

Closing the window keeps the app and the connection running, and the Dock icon keeps showing the state. Click the Dock icon, or open Auto KVPN from Finder or Spotlight, to show the window again. The Dock icon's menu offers **Connect** or the status's button that ends the request, named as there, **Renew Session…** and **Settings…**, enabled as in the status. **Quit** from the Dock or ⌘Q asks first, as the status's quit control does. Logging out or shutting down the Mac does not ask.

At login, with the Dock icon shown, the window opens only when action is required or Setup has a problem. Otherwise only the Dock icon appears, and it turns green when the connection comes up. Opening the app from Finder or Spotlight always shows the window.

## Reading the status

![The status panel while connected](images/status-connected-history.png)

The status has these parts, top to bottom:

| Part | Shows |
| --- | --- |
| **Status** | The state, such as **Connected**, and what happens next, such as the renewal time. |
| **Action row** | The connection's buttons, described below. |
| **Setup** | Only when Setup has a problem: the problem and its fix. |
| **History** | Explained in [History, Activity and performance](status-details.md). |
| **Performance** and **Connection Details** | Closed until you open them. |
| **Footer** | **Settings…**, **Help**, **About** and the quit control. |

![The status with one Setup problem and its fix](images/status-connected-readiness-problem.png)

| Shield | State | Meaning |
| --- | --- | --- |
| Filled with a lock | Connected | The tunnel is configured and the latest KAIST DNS check through it succeeded. |
| Half filled | Connecting | Checking the path, signing in, waiting for an automatic code, starting or checking the tunnel. |
| Outlined lock | Renewing | The same steps while a renewal replaces the session, after KAIST ended it at expiry or after **Renew Session…**. The VPN is offline for about a minute. |
| Crossed out | Waiting | A path check failed or an automatic retry is scheduled. Waiting is enough. |
| Crossed out, amber | Waiting for the SMS code, Helper stopped, … | It may end by itself, and you can help: the panel says how. |
| Exclamation mark, red | Action required, Reinstall needed | Nothing moves without you. The panel offers the action. |
| Outline | Off | No connection is requested. While the helper confirms a stop, the headline says **Disconnecting…**. |

The panel shows the path to KAIST as **Network › Internet › KVPN server › Sign-in › Tunnel › KAIST**, with the observed links and the first one that is broken. Apple's separate connectivity check is supporting evidence, not proof that every internet service works.

| What the panel says | What to do | What happens next |
| --- | --- | --- |
| No network, unavailable server or tunnel recovery | Wait, or fix the named network problem. | Auto KVPN checks again. When a retry is scheduled, its countdown is shown. |
| Network sign-in or DNS settings needed | Use the offered network action. | The next path check detects recovery. No VPN code is requested before the path works. |
| Waiting for the SMS code from KAIST (pictured below) | Wait, or type the code from your iPhone with **Enter Verification Code…**. | Messages is read until the deadline shown, at most five minutes after the attempt started. The first code sent, read or typed, is used. |
| Waiting for the SMS code (after 20 s) | Type the code from your iPhone, or keep waiting. | Messages is still read until the deadline. A typed code that works although no text reached this Mac turns **SMS code delivery** in Setup red. |
| Messages permission or forwarding missing | Use the named settings action. You can type the current code while the attempt is open. The code dialog says until when, such as "Enter by 14:32:10". | Restored Messages access is detected without requesting another SMS. |
| No KVPN text reached this Mac, or no SMS code was received | Fix any named permission problem, then choose **Request New Code**. If the text is not on your iPhone either, KAIST did not send it or it has not arrived yet. Activity shows KAIST's reply to the request. | The code dialog closes. A new attempt requests a new code, which invalidates the earlier one. |
| KAIST did not accept the request for an SMS code | Choose **Request New Code**, or check the KAIST VPN web page. | The sign-in ends at once instead of waiting for a text that will not come. |
| Another KVPN session is active | Choose **Replace Other Session** only if that session may be disconnected. Otherwise choose **Keep Other Session**. | The same verified sign-in continues. No second SMS is needed. |
| Session confirmation expired | Choose **Sign In Again** or **Stop Trying**. | A new sign-in may request another SMS, and asks again if KAIST still reports an active session. |
| Sign-in failed or was interrupted after an SMS request | Choose **Request New Code** when ready. | Automatic sign-in pauses so that codes are not requested again and again. **Request New Code** is available at once. |
| Account, installation or unexpected error | Follow the named action. For a repeated unexpected error, inspect **Settings → Activity → Recent Diagnostic Messages** and report it at [GitHub Issues](https://github.com/sangjinlee1012/auto-kvpn/issues). | Account errors pause automatic sign-in. Retry is available once the attempt ends. |

![The status while it waits for the SMS code](images/status-waiting-for-sms-code.png)

**Replace Other Session** confirms the pending sign-in and may end a connection on another device. It uses the time left in the five-minute sign-in attempt, and the panel counts down to that deadline. If it expires, the other session stays active and **Sign In Again** starts a fresh sign-in. Disconnect, account changes, sleep, a network change or an app restart ends the pending confirmation.

While a code is awaited, saving the same account or choosing **Allow Keychain Access** leaves the attempt and its code dialog as they are, and no control requests another text.

There is no hourly sign-in quota. Network and tunnel recovery stay automatic, with retries at most 30 seconds apart. Once an SMS has been requested, a failed or interrupted sign-in pauses instead, and **Request New Code** starts a new attempt at once, which invalidates the earlier code. Elsewhere the same button is **Retry Now**. The pause lasts through network changes and sleep while the app runs. Connect, an account change or restarting the app also start a new attempt. KAIST can still reject or limit requests itself.

Click the shield to open the live status panel, or open the status window. Connected is green, a state you can help with amber, and one only you can move on red. Choose **Settings → General → Status Icon → Monochrome** for the system appearance, which keeps the exclamation mark. **Settings → General → Appearance** makes the windows, the status panel and alerts **Light** or **Dark**, or follows macOS with **System**, the default. The menu bar shield always follows the menu bar, and the Dock badge stays white. Connection changes appear at once. Statistics refresh every five seconds, or 2, 10 or 30 under **Settings → General → Statistics refresh**, which changes only the display.

The connection's buttons sit in one row below the status text, in the same place in every state. The action for a problem comes first on the left, then **Enter Verification Code…**, **Retry Now**, **Renew Session…** or **Connect** when offered. The button that ends the request is at the right of that row, named by what ending costs:

| Button | When | What ending costs |
| --- | --- | --- |
| **Disconnect** | A session is held, or may be: connected, recovering, starting the tunnel, or waiting with a session | The session is logged out, and the next **Connect** signs in with a new SMS code. |
| **Cancel Sign-in** | An SMS code was requested and the sign-in has not finished | The requested code is wasted. |
| **Keep Other Session** | KAIST asks to replace another session of your account | Nothing more: the other session stays, and this sign-in ends. |
| **Stop Trying** | Nothing is held or requested yet: checking the network, waiting to retry, or paused | Nothing: Auto KVPN stops trying. |

Each sends the same request as `auto-kvpn disconnect`. After it, the headline says **Disconnecting…** until the helper confirms that the tunnel stopped, and **Connect** is offered at once. Buttons that do not fit continue on a second line.

When the next renewal needs Keychain access, as after a reinstall, the panel says so in amber under the renewal time, such as "The renewal at 07:11 needs Keychain access.", and the row offers **Allow Keychain Access…**, which shows the macOS dialog at once while the panel stays open. Setup's group then names the **KAIST password** problem without a second button. When Setup has several problems, its button is **Open Setup**. Choose **Renew Session…** to start a fresh session early. The confirmation explains the interruption before you choose **Cancel** or **Renew Session**, and the panel stays open through it, so the renewal's progress shows where you confirmed it. **Activity…** beside History opens saved connection activity. **About** names the installed version and source commit.

## Sleep, moving and renewal

The app does not keep the Mac awake. On wake or a network change, it rebuilds the transport with the existing session when possible. A working session is never ended early. The panel shows the session's estimated expiry as its renewal time. After that time, the app waits until KAIST ends the session and the tunnel closes, then signs in again, without a logout because the session has already ended. A renewal missed during sleep runs after wake once the network is available.

**Renew Session…** replaces a working session at once. Its sign-in requests a new SMS code, as every sign-in does. The app first checks that it can read the password without a prompt, and keeps the current tunnel open if access needs attention. It then closes the transport, removes its routes and logs out before signing in again. A failed logout is recorded and may lead to a session confirmation. Every renewal can interrupt SSH or transfers and can require a fresh code.

With alerts enabled, Auto KVPN notifies you when action is required or an outage lasts. A renewal is announced once: "Renewing the KVPN session. About a minute offline." A second alert about the renewal comes only when it needs your action, and the announcement clears when the connection is back. Click a notification to review current status. Time known to be offline or asleep does not count toward an outage alert. **Recent Diagnostic Messages** records whether macOS accepted each alert.

The status's last row holds **Settings…**, **Help**, **About** and the quit control, named by what it ends, such as **Quit and Disconnect**. A quit that ends something asks first, then waits for the helper's confirmation. If it cannot be confirmed, the app explains why and stays open unless you choose **Quit Anyway**. Quit leaves the connection off, also after the next login.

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
| `connection`, `mover` | `off`, `connecting`, `renewing`, `waiting`, `needs-you` (only you) or `connected`. `mover`: `settled`, `app`, `app-or-person` or `person`. |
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

- **Connected, but SSH fails:** Connected checks a KAIST DNS service, not your SSH host. Confirm the hostname, port and the remote machine's availability through an authorized route. Read the path and Activity first.
- **No automatic SMS:** check that **Automatic SMS** is on in Setup, follow the first-connection steps above and **Check Again**. A pending attempt can pick up restored Messages access. If macOS restarts the app, a new attempt requests a fresh code.
- **Office Ethernet has no DNS after moving the dock:** macOS can create a different network service for a dock on another port. The menu may name a sibling service with saved settings. Compare the services in Network Settings. For a KAIST office port, the DNS addresses that KAIST gives for office Ethernet may be `143.248.1.177` and `143.248.2.177`. Enter the values your network requires for the active service, or return to the original port. This is a likely cause to check, not a proven one.
- **Saved password is inaccessible:** choose **Settings → Account → Allow Keychain Access…**, then **Allow** in the macOS dialog. This reads the existing password and saves it again from this build, without changing it. If adding it again fails, Auto KVPN keeps the password in memory until it quits and says so, and the next **Allow Keychain Access…** saves it. If no item exists, save the KAIST password in Account. Background reads never open a Keychain dialog. An access error does not mean your KAIST password is wrong, and never deletes it.
- **Saved settings cannot be read:** the app keeps the file and names its path. Restore it from backup, or move it aside and reopen the app to set up again. For a newer format, the app names it, such as "format 3.0". Reinstall the newer app first.
- **Temporary route or DNS cleanup failure:** the helper retries by itself, also after Disconnect. It starts no new tunnel and sends no logout through unconfirmed old routes. A corrupt ownership journal is kept and needs a Mac restart. Reinstalling is not the answer to a passing network-hook failure.
- **The tunnel failed or would not set up:** the helper keeps a redacted record of OpenConnect's messages and its own network steps. An administrator account can read it without `sudo`:

  ```bash
  tail -n 50 /Library/Logs/auto-kvpn/transport.log
  ```

  It holds no cookies, codes, passwords, user names or phone numbers. It does hold IP addresses and times, in at most two files of 1 MiB each.
- **Helper stopped:** a busy Mac can delay the helper's reply, so Auto KVPN reports it only after three status checks in a row go unanswered, about 30 seconds, and goes on by itself when it answers again. Until then Connect, **Renew Session…** and the button that ends the request are withheld. **Restart Helper…** restarts it with your administrator password. **Reinstall needed** means the helper is from another version: run `./scripts/install.sh` again, as the [upgrade procedure](installation.md#upgrade) says.
- **Removal or update failed:** follow [installation recovery](installation.md#failed-upgrades-and-downgrades). Keep any reported backup until recovery is complete.

When reporting a problem, include the app, helper and runtime versions, the macOS version, the network type, the expected result, the observed state and steps to reproduce it. For a renewal problem, include its outcome and **Renewal Details**. Diagnostic messages and status may include network names, addresses or account details, so review and redact them first. Never share passwords, SMS codes, cookies, raw sign-in responses or Messages files.

## Limits

- Existing SSH sessions, transfers and downloads may break across sleep, network moves or upgrades. Restoring the tunnel cannot restore every application connection.
- A lost path may take about seventy seconds to notice: two checks ten seconds apart, after up to a minute. The shield is a periodically checked indication, not continuous proof of reachability.
- The tunnel carries IPv4 only: excluded routes and IPv6 tunnel addresses are refused, and IPv6 traffic bypasses it. The network outside may also be IPv6-only with NAT64, as Korean carriers' phone hotspots are. There is no kill switch: if the tunnel fails, traffic follows whatever routes remain.
- The gateway supplies routes. Split routing sends only the supplied networks through KVPN and uses KAIST DNS for KAIST names: the status says "Only KAIST sites use the VPN". Full routing sends IPv4 traffic and DNS through KAIST: "All internet traffic uses the VPN, except over IPv6".
- Captive portals need a browser. The KVPN server must be reachable before sign-in.
- The app starts after login. It cannot renew while the Mac is asleep or logged out, without internet, or when sign-in needs you.
- Automatic SMS depends on iPhone forwarding, macOS permissions and recognizing the sender. KAIST can change its sign-in pages and break this unofficial client.
- OpenConnect's `nc` protocol is experimental, and the transport uses the deprecated macOS `sandbox-exec`. Future macOS versions may break either.
- Not yet observed on a real Mac and network, only tested against stand-ins: the VPN server's route while moving between networks, renewal after KAIST ends a session, and an upgrade that keeps the session. Whether KAIST then asks to replace the ended session, and whether macOS keeps Keychain access for a rebuilt app, are not known yet.
