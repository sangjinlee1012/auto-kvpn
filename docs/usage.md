# Using Auto KVPN

Choose **Connect** once. Auto KVPN restores and renews the requested connection until **Disconnect** or **Quit and Disconnect**. Closing the menu or Settings does not stop it. For installation, updates and removal, read the [installation guide](installation.md).

## First connection

Open **Settings → Setup** from the shield menu. The checklist says what is missing and gives the relevant action:

1. **System helper:** installation starts it. **Repair Installation…** restarts it using a macOS administrator dialog. An incompatible version instead needs [reinstallation](installation.md#upgrade).
2. **KAIST account:** save your KAIST ID, password and realm in **Account**. This is never your Mac password. Earlier terminal-tool credentials are not imported. Saving new account details ends the previous session before signing in again if a connection is requested.
3. **Automatic SMS codes:** on the iPhone, enable **Settings → Apps → Messages → Text Message Forwarding** for this Mac. In macOS **System Settings → Privacy & Security → Full Disk Access**, enable **Auto KVPN**. If missing, add `/Applications/AutoKVPN.app`. Choose **Quit & Reopen** if macOS offers it. The app returns automatically. Return to Setup and choose **Check Again**.
4. **Notifications:** optional. Allow them to hear about failures that need attention. Declining leaves all guidance in the menu and does not block connection.

Choose **Connect**. Automatic reading also requires identifying KAIST's sender from a recent KVPN code text. If none arrived in the last 30 days, or the sender cannot be identified safely, use **Enter Verification Code…** for that attempt. Later codes can be automatic once the sender is recognizable. The app reads only fresh matching messages for the pending attempt.

## Reading the menu

| Shield | State | Meaning |
| --- | --- | --- |
| Filled with a lock | Connected | The tunnel is configured and the latest KAIST DNS check through it succeeded. |
| Half filled | Connecting | Checking the path, signing in, waiting for an automatic code, starting or checking the tunnel. |
| Crossed out | Waiting | A path check failed or an automatic retry is scheduled. The menu names the cause. |
| Exclamation mark | Needs you | The menu explains what needs attention and offers the relevant action. |
| Outline | Off | No connection is requested. During shutdown, read the message until it says Disconnected. |

The path lists the links that work and the first known failure: **Network › Internet › KVPN server › Sign-in › Tunnel › KAIST**. The first action may be **Open Network Sign-in Page**, **Open Network Settings…**, **Open Full Disk Access Settings…** or **Enter Verification Code…**. **Retry Now** rechecks the path. It does not bypass the fresh-sign-in limit.

**Replace Other Session** ends a session KAIST reports for this account, which may be on another device. Choose it only if you intend to disconnect that session. Permission applies to one fresh attempt, stays within the sign-in limit, and is cancelled by Disconnect, account changes, sleep or a network change. A saved expiry time never establishes session ownership. The command interface and notification clicks do not authorize replacement.

The connected card shows the VPN address, renewal time, routing mode, last hour of KAIST and internet delay samples, tunnel byte counters and today's interruption count and longest gap. These are diagnostic samples, not a speed test. History resets when the app restarts. **Settings → Activity** lists recent state changes. **About Auto KVPN** identifies the installed version and source commit.

## Sleep, moving and renewal

The app does not keep the Mac awake. On wake or a network change, it rebuilds the transport using the existing session when possible. A new sign-in is requested only when a session is unavailable or expires. KAIST normally ends sessions after ten hours. Renewal needs a working network and successful authentication, including a fresh verification code when required.

Automatic retries wait 2, 5, 10, 20 and then at most 30 seconds. No-network waiting uses macOS events and a slower fallback check where the path check detected the outage. New sign-ins are separately limited to three per hour, across restarts. That limit can require waiting longer than 30 seconds. Wrong credentials, conflicting sessions and unexpected sign-in pages pause automatic authentication until corrected.

While the tunnel is configured, the app checks KAIST about once per minute. It tries the supplied DNS servers through the tunnel within one five-second budget. An unsuccessful check changes the state to Waiting. Two consecutive failures rebuild the transport, even if it never answered. This does not request another SMS while the existing session is usable. A network event can trigger recovery sooner.

The helper is checked every ten seconds while awake. Delay probes do not overlap. Traffic counters are read when displaying status. There is no traffic capture or telemetry. A notification appears for a failure needing action or a sustained online outage. Time known to be offline or asleep is excluded.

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

While connecting or connected, repeated Connect requests keep the same attempt or transport. They do not request another code. After an error that needs attention, Connect retries within the sign-in limit. Opening the app again leaves the existing instance in charge.

| JSON field | Meaning |
| --- | --- |
| `version`, `build` | Running app version, plus app/helper/OpenConnect identities. |
| `requested` | Whether the controller should keep the VPN connected. |
| `connection` | `off`, `connecting`, `waiting`, `needs-you` or `connected`. |
| `message`, `fix` | Explanation and offered action, or null for no action. |
| `path` | Each link as `ok`, `broken` or `unknown`. |
| `tunnel` | When connected: interface, address, split/full routing, connection and renewal timestamps. |
| `statistics` | Interruption count and longest gap in seconds, latest delays in milliseconds, and available tunnel byte counts. |

These operations never return passwords, cookies or SMS codes. They do not grant authorization to access a remote computer. Separate host access rules still apply.

## Troubleshooting

- **Connected, but SSH fails:** Connected checks a KAIST DNS service, not your PC. Confirm the hostname, port and the remote machine's availability through an authorized route. Read the path and Activity first. A later silent tunnel becomes Waiting on its next probe.
- **No automatic SMS:** follow the first-connection steps above and **Check Again**. A pending attempt can pick up restored Messages access. If macOS restarts the app, the cancelled attempt is not reused. A new attempt remains subject to the sign-in limit.
- **Office Ethernet has no DNS after moving the dock:** macOS can create a different network service for a dock on another port. The menu may identify a sibling service with saved settings. Compare the services in Network Settings. For the KAIST office connection, the required DNS addresses may be `143.248.1.177` and `143.248.2.177`. Enter the values your network requires for the actual active service, or return to the original port. This is a diagnosis to check, not proof of the cause in every dock failure.
- **Saved password cannot be used or updated:** unlock the login Keychain in Keychain Access, review Auto KVPN's access, then use **Retry Now** or try **Save** again. A missing password must be saved in **Settings → Account**. Failed access never causes automatic deletion. If a signing change requires manually replacing the Keychain item, first make sure you know the KAIST password. Read errors do not prove that the stored password is wrong.
- **Saved settings cannot be read:** the app preserves the file and explains its path. Restore it from backup, or move it aside and reopen the app to set up again. For an unsupported newer format, reinstall the newer application first.
- **Helper unavailable:** use **Repair Installation…**. A protocol mismatch requires the [upgrade procedure](installation.md#upgrade) so both components match.
- **Removal or update failed:** follow [installation recovery](installation.md#failed-upgrades-and-downgrades). Keep any reported backup until recovery is complete.

When reporting a problem, include the app/helper/runtime versions, macOS version, network type, expected result, observed state and reproducible steps. Activity is limited to fixed state messages, but it and status may include network names, addresses or account-related details. Review and redact them before sharing. Do not share passwords, SMS codes, cookies, raw sign-in responses or Messages files.

## Limits

- Existing SSH sessions, transfers and downloads may break across sleep, network moves or upgrades. Restoring the tunnel cannot restore every application connection.
- A lost path may take roughly a minute to be noticed, plus probe and recovery time. The shield is a periodically checked indication, not continuous proof of reachability.
- Only IPv4 is supported. Excluded routes and IPv6 tunnel addresses are refused. There is no kill switch. If the tunnel fails, traffic follows whatever routes remain on the Mac and its network.
- The gateway supplies routes. Split routing sends only the supplied networks through KVPN and uses KAIST DNS for KAIST names. Full routing sends IPv4 traffic and DNS through KAIST. The menu reports which is active. Unrelated browsing speed is not guaranteed.
- Captive portals need a browser. Availability of Apple's captive check and the KVPN server affects automatic sign-in readiness.
- The app starts after login. It cannot renew while the Mac is asleep or logged out, without internet, or when an authentication step needs you.
- Automatic SMS depends on iPhone forwarding, macOS permissions and recognizing the sender. KAIST can change its sign-in pages and break this unofficial client.
- The copied OpenConnect `nc` protocol is experimental. The transport uses deprecated macOS `sandbox-exec`. Future OS compatibility is not guaranteed.
- Version 0.3.1 is a candidate. Offline checks do not establish real ten-hour renewal or every physical network transition.
