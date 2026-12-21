# PIXY Net

PIXY is an independent, modular infrastructure ecosystem for the Goose
programming language. **PIXY Net** is its first development target and
focuses on networking.

## Project status

The [PIXY-002 feasibility audit](ARCHITECTURE.md#pixy-002-feasibility-audit)
has been reviewed. All eight Goose v2026.6 samples cited in the audit
passed on Windows x64. The audit's custom probes were temporary.
Real socket I/O and native Linux and macOS runs remain unverified.

[PIXY-004](PIXY-004.md) targets native TCP on Windows x64 with Goose
v2026.6. Release scope and support for other platforms remain **TBD**.

## Design priorities

- **Performance** — Identify the workloads that matter and measure their cost.
- **Reliability** — Define expected behavior when operations fail.
- **Portability** — Make platform assumptions explicit and keep them localized.
- **Minimal dependencies** — Add a dependency only when its benefits justify the maintenance cost.
- **Clean APIs** — Keep common operations easy to use and failure modes easy to understand.

See [Architecture](ARCHITECTURE.md) for open questions and
[Decisions](DECISIONS.md) for agreed choices.
