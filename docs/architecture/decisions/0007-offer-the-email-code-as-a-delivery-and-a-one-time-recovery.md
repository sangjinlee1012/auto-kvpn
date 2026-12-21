---
status: accepted
date: 2026-12-22
---

# Offer the email code as a delivery and a one-time recovery

## Context and Problem Statement

KAIST's sign-in page sends its verification code by text or by email. Auto KVPN asked only for the text. A text
sometimes does not come: abroad for days, or once, when KAIST sends none. The person then waited out the
five-minute deadline and could only request another text. A contributor proposed email delivery in
[pull request 4](https://github.com/sangjinlee1012/auto-kvpn/pull/4), as a second switch beside Automatic SMS,
shown in the status panel, the status window and Setup, with its own code window.

Two questions follow. How is the delivery expressed and chosen, and how does a person whose text did not come
get an email without changing a setting?

## Considered Options

How the delivery is expressed:

- A second switch, email on or off, beside Automatic SMS. Two switches have four combinations, one of which,
  an email that is read automatically, does not exist and must be refused wherever it is read.
- One setting with three choices: the automatic SMS code, the typed SMS code and the typed email code.

How a missing text is answered by email:

- A second code request inside the running sign-in. It would keep the sign-in, but the worker's contract is one
  code request per sign-in, and what KAIST does with a second request in one portal session is not observed.
- End the waiting sign-in and start a new one that asks for an email, once. It uses only steps that already
  exist and are observed: Cancel Sign-in and a new sign-in. It costs the text's code, which did not come anyway.
- The setting alone: the person changes Verification code to email and back afterwards. It needs no new
  control, but it is three steps in two windows during a sign-in, and a forgotten step back leaves every
  renewal waiting for a typed code.

## Decision Outcome

Chosen: one setting, `CodeDelivery`, saved in `preferences.json` (format 2.2) and chosen in Setup only, and
**Send Code by Email** as a new sign-in with the email delivery, once. The typed code is entered in the code
dialog that already exists. See [The code's delivery is one choice](../quality-scenarios/sign-in.md#the-codes-delivery-is-one-choice)
and [A code that does not come by text can come by email, once](../quality-scenarios/sign-in.md#a-code-that-does-not-come-by-text-can-come-by-email-once).

The menu bar icon change of the same pull request was not adopted: it removed the menu bar from
[The icon and headline say who moves the connection on](../quality-scenarios/status.md#the-icon-and-headline-say-who-moves-the-connection-on).

### Consequences

- Good: no combination of settings is invalid, and the worker is told one value from a set both sides share.
- Good: the recovery adds one event, one flag on the request and no worker behavior, and the saved choice
  never changes by itself.
- Bad: the recovery's sign-in starts from the beginning, so it takes some seconds longer than a second request
  in the same session would.
- Bad: KAIST's side of the email request is not observed yet
  ([Facts not known yet](../11-risks-and-technical-debts.md#facts-not-known-yet)).
- Bad: several identifiers still say SMS for what is now any code request, such as `SignIn.smsRequested` and
  `SignInStep.requestingSMS`. Their stored and reported names stay for the saved Activity format.
