# History, Activity and performance

The lower part of the status view shows how the connection has been: **History** for the last day, **Recent Problems** and **Activity…** for the saved record, and **Performance** for how much KVPN delays a request. This page explains what each reading means. [Using Auto KVPN](usage.md) covers connecting, the states and what to do about a problem.

## Connection history

Choose **15 min**, **1 h**, **6 h** or **24 h**. The three counts right under that choice, the timeline and the performance summaries use that period, ending at the latest display update. Click or drag on the history bar to select a time. The first line under the bar is the observed state then, such as "State at 22:31:03: Connected", and the lines after it list the events of a mark there. Pointing at the bar shows exactly what a click there would select, and moving the pointer away shows the selection again. A selected time stays fixed while the axis advances until **Clear Selection** or another period, and the panel and the status window show the same selection. While nothing is selected or pointed at, the lines under the bar show the last recovery and since when the history has been recorded. The area under the bar keeps one size, so pointing, selecting and clearing never move the rest of the panel. A mark with up to three events lists them all. One with more lists the newest two and counts the rest, such as "and 3 more". Click a mark to select it, and that last line becomes **Show all N events**, which lists them all in place. **Show fewer** folds them again. VoiceOver can adjust the bar.

| Reading | Meaning |
| --- | --- |
| Connected | A configured tunnel whose latest KAIST check succeeded. |
| Recovering, blue | A requested connection was connecting, renewing or retrying by itself, including the first attempt. |
| You can help, amber | The connection was down in a state that could end by itself and that you could help with, such as a late SMS code. |
| Action required, red | The connection needed you, such as for account details or a code. |
| Off or asleep | No connection was requested, or macOS had reported sleep. The color legend shortens it to **Off**. |
| Blank span | No observation is available. It is not counted as healthy time. |
| Marks above the bar | A hand for your action, a key for a sign-in start, arrows for a renewal's outcome, a triangle for a problem, a number for several close together. The key under the color legend names each symbol. Click or point at one to see the state then and its events under the bar, such as "Renewal at expiry · completed in 58 s". The mark under the pointer is highlighted. |
| Recovered automatically | A lost connection returned without any action or manual retry. |
| Recovered after your action | The connection returned after the app needed action, or after a manual retry or code. |
| Completed renewals | A renewal after KAIST ended the session, or a requested renewal, finished and the new tunnel answered. |
| Last recovery | The latest completed recovery's duration, excluding known sleep, and whether it was automatic or after your action. "No recovery in the last 1 h" when there was none in the period. |
| Recorded since | When this app run started recording history. Blank time before or between observations has no record. |

All three counts use the time the connection returned or the renewal completed. A renewal without a problem counts only under **Completed renewals**. A renewal that needed action counts once under **Recovered after your action** and once under **Completed renewals**. Disconnect followed by Connect starts a new request. Times show their date when they fall on another day, and their year when they fall in another year.

After an upgrade or an app restart, Keychain access may need permission while the existing tunnel still works. The panel says so at once under the renewal time, such as "The renewal at 07:11 needs Keychain access.", with **Allow Keychain Access…** in its action row, and one notification says the same. The tunnel keeps running and being checked. The warning is not counted as a problem. If it is still open when KAIST ends the session, the renewal records that it needed action.

History covers at most 24 hours, is held in memory and resets with the app. It shows observed app state, not continuous SSH availability, so there is no uptime percentage.

## Saved connection activity

Choose **Recent Problems** beside History for up to three problems. Choose **Activity…** there, or **Settings → Activity**, to browse the full local record, which survives app restarts. Use **24 Hours**, **7 Days** or **30 Days** to set the period. Activity uses the same three counts as History. The Events filter chooses the rows, and **Newer** and **Older** move between pages.

A problem records the first observed cause. Retries for the same problem update one entry when the connection returns or the request ends. A failed first connection is a problem even if it never recovers.

Choose **Renewals** to see renewals at expiry and requested renewals, including interrupted ones. A row shows the logout result of a requested renewal, whether action was needed, and the time the new tunnel took to reach KAIST. **Renewal Details** shows when each stage began and what went wrong. A restart marks an unfinished renewal **Outcome unknown** and keeps any need for action already observed.

A problem or renewal whose sign-in requested a text also shows **KAIST's Reply to the Code Request**, such as `HTTP 200 · JSON, 41 characters · {"result": true, "phone": <13 characters>}`. A phone number, code or token keeps only its length.

Activity keeps up to 30 days and 1,000 entries on this Mac, unresolved entries first. The oldest saved date is shown beneath the list. Entries hold times, categories, fixed outcomes and durations, and no account IDs, network names, IP addresses, cookies, passwords, SMS codes or probe samples. **Clear Activity…** removes the saved entries without changing the connection or account.

**Recent Diagnostic Messages** keeps the newest messages of the current app run, including why each failed check failed: a KAIST DNS server that gave no answer even when the next one answered, a failed comparison, an unreachable internet or KVPN server check, the fields of KAIST's form about another active session, a sign-in worker that could not start, and one that ended without its result or wrote what the app does not read, with its exit status and the exception and frame names of its error output, never its text, and an app that launchd would not start, which then runs without being restarted after a crash. It holds up to 200 entries within 16 KiB, each cut at 2 KiB. `auto-kvpn activity` prints the same messages. Review them before sharing.

## Performance

**Performance** answers two questions:

- **Extra delay via KVPN:** **Compare Routes** sends two DNS requests at once to the same KAIST DNS server, one through the tunnel and one over the physical network. It asks the server that answered the routine **KAIST DNS** check last, and allows it the same 5 s, so the comparison and the routine check never disagree about which server answers. **20 ms more through KVPN** means the request took 20 ms longer through the VPN, and a faster VPN path shows as **less through KVPN**. Both paths must answer, so a blocked direct path makes the comparison unavailable, and the panel then says why, such as "No answer from 143.248.1.177 through the tunnel within 5 s." or "The network rejected the request".
- **Routine checks:** **KAIST DNS** checks the tunnel and **Connectivity check** uses Apple's service outside KVPN. Each shows its own delay, check time and answer count.

A comparison does not disconnect, sign in, change routes or download anything. One runs at a time, and a result from a changed connection is discarded. It measures the difference between two routes to one DNS service, including network and server variation. It cannot isolate encryption cost, predict every SSH host, or measure download speed. **Median · last 1 h**, with the chosen period, is the median difference of the successful pairs in that period, shown after at least three. A long period can mix networks, so use a short one for the current location.

Routine checks use this guide to response delay:

| Delay | Label | Interpretation |
| --- | --- | --- |
| Below 100 ms | Low delay | A short response time. A 30 ms result falls here. |
| 100–199 ms | Moderate delay | May be noticeable in repeated interactive exchanges. |
| 200 ms or more | High delay | Delays may become intrusive for interactive work. |

These bands are guidance, not KAIST requirements or a rating of your SSH session. They follow [Microsoft's remote-interaction guidance](https://learn.microsoft.com/en-us/azure/virtual-desktop/insights-use-cases#high-latency) on round-trip times below 100 ms and above 200 ms, applied approximately. DNS timing also includes resolver processing and caching, as [Google's DNS performance guide](https://developers.google.com/speed/public-dns/docs/performance) explains. A failed check is not given a slow number.

Routine checks run about once a minute while the tunnel is configured. Readings older than 90 seconds are **Out of date**. **Last 1 h** beside **Routine checks** names the chosen period, and **Median** under each check is the median delay of its answered checks in that period, shown after at least three answers. Answer counts describe samples, not continuous uptime.

Units scale with the value: bytes to GB, ms or seconds. **Connection Details** groups the network, address, connection times and traffic. Traffic totals restart when the tunnel is rebuilt. **Today** shows recovered interruptions and the longest observed gap in the Mac's local calendar day.
