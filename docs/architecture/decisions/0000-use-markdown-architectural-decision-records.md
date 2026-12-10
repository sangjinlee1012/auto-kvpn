---
status: accepted
date: 2026-12-10
---

# Use Markdown Architectural Decision Records

## Context and Problem Statement

The reasons behind Auto KVPN's architecture were spread through its pages, so a reader could not tell which
choices were deliberate, what was weighed against them, or whether they still held. Which form keeps one
decision, its alternatives and its reasons findable, and how does a record change over time?

## Considered Options

- Decisions as sections of the architecture pages.
- Michael Nygard's records: Status, Context, Decision, Consequences.
- [MADR](https://adr.github.io/madr/) 4.0: Nygard's record with the considered options required.

## Decision Outcome

Chosen: MADR 4.0, because naming the options that lost is what stops a settled question from being reopened.

- **Name.** `NNNN-title-with-dashes.md`, numbered in the order the decisions were made, as MADR's own records
  are. The number is given when the record is written, the next free one. This record is 0000.
- **Status.** One of `proposed`, `accepted`, `rejected`, `deprecated`, or `superseded by` followed by a link to
  the record that replaces it, with the `date` the status last changed.
- **Change.** A record keeps its decision. Its status, date and a link to the record that replaces it may change,
  and a spelling mistake may be fixed. A changed decision is a new record that supersedes the old one, which
  stays.
- **What is recorded.** A decision that is hard to reverse, had real alternatives, and would make a newcomer ask
  "why is it like this?": a protocol, a split between processes, a convention for the repository. Routine
  refactoring is a commit. A refactoring that changes how the system is divided is a record.
- **Reconstructed records**, written after the fact, say so under their title and state only reasons that the
  documentation of the time gave.

### Consequences

- Good: the format and numbering are the ones MADR's own repository uses, so readers and tools know them.
- Good: `scripts/check-docs.py` checks names, numbers, statuses, sections and supersede links.
- Bad: two branches can take the same number. The check fails on a duplicate, and the later branch renumbers.
