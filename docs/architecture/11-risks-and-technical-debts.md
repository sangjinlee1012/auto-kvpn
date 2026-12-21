# 11. Risks and Technical Debts

What can break Auto KVPN, what is not known yet, and what is owed, each list ordered by priority, highest first. The lists are reviewed at each release.

## Risks

| Risk | What it would break | Mitigation |
| --- | --- | --- |
| KAIST changes its sign-in pages | Every sign-in and renewal, for every user, at once | The worker names the changed step (`page changed`) instead of guessing. A fix needs a release. The [compatibility page](../user/compatibility.md) says when sign-in last worked. |
| OpenConnect's `nc` protocol is experimental | The tunnel | Pinned to the OpenConnect a build copies. An update repeats the live checks. |
| macOS removes or restricts `sandbox-exec` | The transport refuses to start | The build fails if the profile cannot load the runtime, so it shows at build time, not in use. |
| A macOS update changes Keychain trust for locally signed builds | Silent password reads, so unattended renewal | **Allow Keychain Access…** in the panel and Setup, asked while the tunnel still works. |
| iPhone forwarding or Messages' database changes | Automatic codes | A typed code always works. Setup's **SMS code delivery** names a missing text. |
| One maintainer | Fixes stop | The [maintenance status](../user/compatibility.md#maintenance) says so. The docs and tests let someone else continue. |
| A Mac other than the maintainer's | Anything, unseen | Only the maintainer's Mac is tested live. The compatibility page says what is untested. |

## Facts not known yet

These shape scenarios but are not known yet. Each is measured during normal use, and the scenario that depends
on it changes only once it is measured.

1. **Does KAIST ask to replace an ended session?** At a renewal after expiry, KAIST might still list the ended session. If it asks, the app shows Action required with the replace button, never an automatic confirmation ([Another session is replaced only with consent](quality-scenarios/sign-in.md#another-session-is-replaced-only-with-consent)).
2. **Can the app replace only its own session before expiry?** If KAIST's conflict page identifies the app's own session, renewal could avoid the minute offline. Nothing is built for this until it is observed. [Renew at the session's natural end](quality-scenarios/renewal.md#renew-at-the-sessions-natural-end) holds until then.
3. **How long a KVPN code is valid.** A new request invalidates the earlier code ([One SMS request at a time](quality-scenarios/sign-in.md#one-sms-request-at-a-time)), but how long an unused code stays valid is not known. Activity records when each code arrived and when it was accepted or rejected. Until it is measured, the deadline shown is the end of the sign-in attempt ([Manual entry shows its deadline and what is typed](quality-scenarios/sign-in.md#manual-entry-shows-its-deadline-and-what-is-typed), [Waiting for a code has one deadline](quality-scenarios/sign-in.md#waiting-for-a-code-has-one-deadline)).
4. **KAIST's idle limit during sleep.** Activity records each sleep's length and whether the session survived it. [A session ended in sleep is replaced](quality-scenarios/recovery.md#a-session-ended-in-sleep-is-replaced) rests on one observation: KAIST ended a session during 2 h 45 min of sleep.
5. **What KAIST answers to a code request.** The reply when KAIST accepts the request and sends a text, and the reply when it sends nothing, are measured from the redacted reply Activity saves with each sign-in ([KAIST's reply to a code request is kept, redacted](quality-scenarios/sign-in.md#kaists-reply-to-a-code-request-is-kept-redacted)). Until both are known, only unambiguous signs count as a refusal ([A refused code request is reported at once](quality-scenarios/sign-in.md#a-refused-code-request-is-reported-at-once)), and a missing text names both causes ([A missing text is never blamed on forwarding alone](quality-scenarios/sign-in.md#a-missing-text-is-never-blamed-on-forwarding-alone)).
6. **What KAIST's form about another session holds.** Replacing a session has not been observed to work against KAIST, and one user reported that it did not. The answer follows OpenConnect's handling of the same Ivanti form. The diagnostic messages name the form's fields when it appears, which also shows how many sessions it lists ([Another session is replaced only with consent](quality-scenarios/sign-in.md#another-session-is-replaced-only-with-consent)).
7. **What KAIST does with a request for an email code.** The sign-in asks the portal for a code with `send_type` `email` in place of `sms`, as KAIST's own page offers, but no email sign-in has been made through Auto KVPN yet. Not known: whether the email arrives and how fast, what the reply holds, and whether KAIST accepts a new sign-in at once after **Send Code by Email** cancels one that waits for its text. Until the live check [Email codes](../developer/live-checks.md#email-codes) has run, [The code's delivery is one choice](quality-scenarios/sign-in.md#the-codes-delivery-is-one-choice) and [A code that does not come by text can come by email, once](quality-scenarios/sign-in.md#a-code-that-does-not-come-by-text-can-come-by-email-once) hold against stand-ins only.

## Technical debts

| Debt | Cost | What would remove it |
| --- | --- | --- |
| The changelog's headings and lines are not in the [Keep a Changelog](https://keepachangelog.com) form | Readers and tools that expect `## [X.Y.Z] - date` and Added/Changed/Fixed groups | Adopt the form from the next release, and convert the older sections once |
| Several live checks are open for 1.0.2 | Behavior shown only against stand-ins | The [live checks](../developer/live-checks.md) during normal use, recorded in the next release's notes |
| Which test checks which scenario is known only by file | A reader finds the test by reading the file | Nothing planned: arc42 advises against finer tracing here |
