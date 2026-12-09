# Architecture

## Scope of this bootstrap

Start with a small Ada market-data core and an offline fixture CLI. The first
external data provider will be Alpaca. A network collector, strategy engine,
broker execution, dynamic plugin loader, and GUI are later work.

The immediate goal is a reproducible path from a small fixture to validated bars
and useful command-line output. Synthetic fixtures make that path usable without
an account, credentials, a subscription, or network access.

## Boundaries

| Component | Responsibility |
| --- | --- |
| Public framework | Domain types, validation, fixture handling, and reusable adapters as they are implemented. |
| Private application | Actual strategies, parameters, research, and deployment choices. |
| Runtime storage | Credentials, downloaded data, account state, and operational logs outside either Git repository. |

The private application will consume a pinned framework version. The framework
must build and run its offline checks independently of private code or services.
Keep it as a normal Ada project; add process boundaries only for a concrete need.

## Next slice: Alpaca data collection

Add a small, explicitly read-only collector after the offline path works:

1. Request a bounded historical range for a small, explicit symbol list.
2. Convert the provider response into the framework's bar representation.
3. Record the provider, requested feed, interval, timezone, and adjustment mode.
4. Store the result outside the source tree, then load and inspect it offline.

Keep HTTP, authentication, pagination, rate limits, and provider JSON in the
adapter. Domain code should not depend on an Alpaca response format. Preserve
source timestamps and distinguish them from local receipt times when relevant.
Make incomplete responses and invalid bars visible instead of silently filling
gaps or substituting another feed.

Prefer Ada for this adapter. A small component in another language remains an
option if it provides a substantial practical advantage; it should keep the same
narrow data boundary. No IBKR integration is needed for this milestone.

## Deferred capabilities

Strategy evaluation should consume replayable market events and produce trading
intentions. A future execution component will own broker access and enforce its
own limits. Strategy code should not need broker credentials.

Paper execution comes before any live execution, as a separate, explicit task.
The bootstrap has no order submission path. A data-only adapter does not by
itself reduce the permissions of the credential or broker session it uses.

Defer GUI work until collection and replay are useful. Defer plugin discovery,
distributed services, and general backtesting machinery until a working example
demonstrates which interfaces are needed.

## Licensing

New framework code is offered under Apache-2.0. That choice does not grant rights
to redistribute provider data, third-party code, or the user's private work.
Keep public examples synthetic and document any later external dependency's
license when introducing it.
