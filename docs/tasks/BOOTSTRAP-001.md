# BOOTSTRAP-001: Establish a tested Ada repository

## Outcome

Create the smallest useful public framework before adding network access:
typed bars, deterministic fixture inspection, a CLI, build instructions, and
offline CI. Establish where later private strategy code and runtime data live.

## Delivered scope

- `market_framework.gpr`: reusable static Ada library.
- `market_cli.gpr`: `market inspect FILE.csv`, `--help`, and `--version`.
- Exact decimal price and volume types with validation at bar construction.
- Per-symbol chronological validation and consistent source/feed/adjustment.
- Four invented observations and malformed synthetic regression fixtures.
- Ada unit checks and shell CLI checks.
- A Debian 13 workflow with read-only repository permissions and no credentials.
- `docs/tasks/ALPACA-001.md`: the next implementation task, still pending.

## Acceptance

From the repository root, `make test` builds the library, CLI, and checks;
`make demo` prints the documented four-bar summary. The checks cover exact
numeric round trips, invalid OHLC and volume, malformed metadata/timestamps,
duplicates, order violations, deterministic inspection, and CLI failure exits.

Local validation is recorded against the source revision when publishing.
Hosted workflow status is reported separately; the existence of a workflow
file is not proof that it ran.

## Deferred

Authenticated downloads, vendor JSON parsing, persistence manifests, a replay
engine, strategies, corporate-action accounting, GUI, streaming, and order
execution are separate milestones. This bootstrap's loader preserves file
order; it is not an event-time replay scheduler.
