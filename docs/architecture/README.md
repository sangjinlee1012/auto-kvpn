# Architecture

How Auto KVPN is built and why, for a developer new to the code. The pages follow the
[arc42](https://arc42.org) template, version 9 (9.0 of July 2025, and 9.1.3 of November 2026 for English, which refers to ISO 25010:2023 and Q42): twelve chapters with their official names and
numbers, one page each. A chapter with nothing to say yet says so in one line.

Two parts of version 9 differ from earlier versions: chapter 10 has two parts, 10.1 a summary of the quality
requirements by category and 10.2 the quality scenarios, and the categories come from arc42's quality model Q42.

| Chapter | Holds |
| --- | --- |
| [1. Introduction and Goals](01-introduction-and-goals.md) | What Auto KVPN does, its top quality goals and who cares about it |
| [2. Architecture Constraints](02-architecture-constraints.md) | What the platform, KAIST and the project impose |
| [3. Context and Scope](03-context-and-scope.md) | Auto KVPN's neighbors: the person, KAIST, the iPhone, macOS and scripts |
| [4. Solution Strategy](04-solution-strategy.md) | The few fundamental choices and how they reach the quality goals |
| [5. Building Block View](05-building-block-view.md) | The programs, the connection machine and the root helper |
| [6. Runtime View](06-runtime-view.md) | The connection's states and controls, sign-in, recovery, renewal and upgrades |
| [7. Deployment View](07-deployment-view.md) | Where each part is installed and what it keeps on disk |
| [8. Cross-cutting Concepts](08-cross-cutting-concepts.md) | Problems, secrets and privilege, the status view's design system, timing |
| [9. Architecture Decisions](09-architecture-decisions.md) | The decision records |
| [10. Quality Requirements](10-quality-requirements.md) | The quality requirements by category, and every quality scenario |
| [11. Risks and Technical Debts](11-risks-and-technical-debts.md) | What can break Auto KVPN, what is not known yet, and what is owed |
| [12. Glossary](12-glossary.md) | The project's terms |

The [user guides](../README.md#user-guides) explain the app to the people who use it, and the
[developer guides](../README.md#developer-guides) how to work on it.
