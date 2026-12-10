---
status: accepted
date: 2026-12-10
---

# Document the architecture with arc42

## Context and Problem Statement

The architecture lived in three pages, and the requirements in a numbering scheme of the project's own: nine
pages with codes such as `SGN-3`, test tags naming the codes, and a check that matched them. The scheme worked,
but a new contributor had to learn it, and its codes ran through 490 comments.

## Considered Options

- Keep the project's own scheme.
- The arc42 template for the architecture, with the requirements as its quality goals and quality scenarios, and
  decisions as records.

## Decision Outcome

Chosen: arc42, version 9 (9.1.3-EN), followed strictly: twelve chapters with their official names and the
template's fixed sections, one Markdown page each. The requirements became quality scenarios in [chapter 10](../10-quality-requirements.md), linked by their
titles instead of codes. Decisions are records in this folder, as [0000](0000-use-markdown-architectural-decision-records.md) describes. arc42's makers
advise against requirement tracing outside safety-critical work, so scenarios link the test files that check
them and tests name no scenario.

### Consequences

- Good: an established structure that contributors and models already know.
- Good: user guides, developer guides and architecture are three separate parts of the docs.
- Bad: which test checks which scenario is now known only at file level.
