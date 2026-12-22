---
status: accepted
date: 2026-12-22
---

# Show the state as signs, colored by who acts

## Context and Problem Statement

The menu bar icon, the status headline and the Dock badge showed each state as a variant of one shield. Two of the
variants had to be learned. The crossed-out shield meant waiting, while a slash means off elsewhere in macOS, and
the empty shield meant Off without saying so. The thin colored outlines were hard to see at the menu bar's size, and
in monochrome a state that needs only waiting looked the same as one the person can help with.

## Considered Options

- Keep the shields and fill only the amber and red ones. It is the smallest change, but the empty shield stays,
  Connecting and Waiting look alike, and amber and red share one symbol.
- Keep the shields, fill the states that matter and give each its own sign. The empty shield still stands for Off.
- Fill every shield, with a color for who acts and a sign for what happens. The outline never changes, so the small
  sign alone separates the states.
- Plain signs without the shield, round for most states and a triangle where only the person can act.
- Three marks, as [pull request 4](https://github.com/sangjinlee1012/auto-kvpn/pull/4) proposed: a green lock, a red
  cross for Off and one orange exclamation mark for every problem. It no longer says whether waiting is enough, and
  red marks a state the person chose.

For Connected and Off among plain signs:

- A closed and an open padlock, the convention of VPN apps. This app gives access to KAIST rather than locking
  something, so a closed lock can read as blocked and an open one as access.
- A sign of a connection, joined and apart. macOS's own linked rings stand for Personal Hotspot, and Apple does not
  allow symbols of its features to be changed.

## Decision Outcome

Chosen: plain signs, because the outline itself changes with the state, which is what remains visible at the menu
bar's size. Green is connected, blue Auto KVPN working alone, amber a state the person can help with, red one only the
person moves on, and grey Off. The history uses the same colors. Connected and Off show a connection, and which one is
a preference, **Connection Symbol**, because several pairs serve equally and the choice is one of taste. The default,
macOS's chain link and power symbol, differs most between the two states. See
[The icon and headline say who moves the connection on](../quality-scenarios/status.md#the-icon-and-headline-say-who-moves-the-connection-on).

### Consequences

- Good: no difference between two states rests on color alone, in any choice, which a test checks on the drawn icons.
- Good: the headline, the Dock badge, the list in General and the history read the same `StatusLook` names and colors.
- Bad: four of the six pairs, and the broken chain of a fifth, are drawn in the app's own code (`ConnectionSign`),
  which must be kept legible by hand.
- Bad: the menu bar icon no longer repeats the shield of the app's own icon.
- Bad: the symbols differ in width, so the menu bar item has a fixed square width.
