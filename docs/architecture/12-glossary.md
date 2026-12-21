# 12. Glossary

| Term | Definition |
| --- | --- |
| KVPN | KAIST's VPN service, reached at `kvpn.kaist.ac.kr`. |
| Session | What KAIST grants after a sign-in: a cookie that lets OpenConnect open the tunnel, for at most ten hours. |
| Sign-in | KAIST's web sign-in with the password and a verification code, run by the sign-in worker. Every sign-in requests a new code. |
| Verification code | The one-time six-digit code of a sign-in, which KAIST sends by text or, when asked, by email. |
| SMS code, KVPN text | The verification code KAIST sends by SMS from the KVPN sender, and the text that carries it. |
| Email code | The verification code KAIST sends to the KAIST account's email address. It is always typed. |
| Code delivery | How a sign-in's verification code arrives, the **Verification code** setting: **SMS, Automatic**, **SMS, Typed** or **Email, Typed**. |
| Text Message Forwarding | The iPhone setting that copies texts to Messages on the Mac, where Auto KVPN reads the code. |
| Renewal | A new sign-in that replaces the session: at expiry when KAIST ends it, or early by **Renew Session…**. |
| Recovery | Restoring the tunnel after sleep, a network move or a failure, by resuming the held session first. |
| Transport | The running OpenConnect process that carries the tunnel. |
| Network hook | OpenConnect's call to the helper with the tunnel's addresses, routes and DNS. |
| Split routing, full routing | Whether the gateway sends only KAIST's networks through the tunnel ("Only KAIST sites use the VPN") or all IPv4 traffic. |
| Path check | The check of Network › Internet › KVPN server before a sign-in or resume. |
| KAIST check, probe | A DNS question to KAIST through the tunnel, every 60 s, that shows the tunnel works. |
| Connection machine | The one value that decides the connection, `Machine`. |
| Region, phase | The machine's state: the region Off, Disconnecting or Requested, and while requested a phase such as Signing in or Connected. |
| Problem | One case of the closed set of causes that stop, interrupt or hold the connection, each with its sentence and fix. |
| Mover | Who moves a state on: Auto KVPN alone, Auto KVPN or the person, or only the person. |
| Readiness, Setup | What the app needs from the Mac and the iPhone, listed in the Setup tab and summed up in the panel. |
| History | The day's states and events in the status view, kept in memory. |
| Activity | Saved problems and renewals with their stages, kept on disk for 30 days. |
| Live check | A check that needs the installed app, KAIST's gateway and a person, recorded in a release's notes. |
| Quality scenario | One row of [chapter 10](10-quality-requirements.md): what must hold, why, an example and what checks it. |
| Decision record | One file in [decisions/](decisions/README.md) that records one decision with its reasons. |
