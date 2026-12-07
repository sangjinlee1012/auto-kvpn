# Renewal requirements

Requirements for session renewal, because the ten-hour session end is the one planned interruption.

[Requirements index](index.md)

| Number | Requirement | Checked by |
| --- | --- | --- |
| RNW-1 | **Renew at the session's natural end.** A working session is never ended early. When KAIST ends it at expiry (at most ten hours), Auto KVPN signs in again with no logout. Why: a logout before expiry makes KAIST report a conflicting session at the next sign-in, which needs the owner each time. Example: the tunnel stays up past its expiry time until KAIST closes it, then a sign-in follows. | [ControllerTests](../../tests/ControllerTests.swift), live check [Renewal](../development.md#renewal), which also shows whether KAIST asks to replace the ended session. |
| RNW-2 | **Renewal is announced.** While renewing, the state is **Renewing**, and a notification says the VPN is renewing and will be offline for about a minute. A second notification comes only if the renewal goes wrong. Why: the renewal interrupts SSH, and [PRG-3](program.md). Example: "Renewing the KVPN session. About a minute offline." | [DisplayTests](../../tests/DisplayTests.swift) checks that a renewal shows Renewing. Not checked yet: the notification is not built. |
| RNW-3 | **Renew Session on request.** **Renew Session…** replaces a working session at once after a confirmation that explains the interruption. It checks credentials first, then stops the transport, removes routes and DNS, and logs out before signing in. Why: the owner may want a fresh ten hours before a long job. Example: Cancel keeps the session. Renew Session moves the expiry ten hours ahead. | [ControllerTests](../../tests/ControllerTests.swift), [PopoverTests](../../tests/PopoverTests.swift), [DisplayTests](../../tests/DisplayTests.swift), [LogoutTests](../../tests/LogoutTests.swift), live check [Renewal](../development.md#renewal). |
| RNW-4 | **A renewal counts only when it worked.** A renewal is counted, at expiry or requested, only after the new tunnel answers KAIST. Its record keeps its origin, stages and outcome. Why: a renewal that the owner completed by hand must not count as automatic. Example: a renewal that needed a typed code counts once as renewed and once as recovered after action. | [ControllerTests](../../tests/ControllerTests.swift), [ActivityTests](../../tests/ActivityTests.swift). |
