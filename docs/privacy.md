# Public code and private work

## What belongs where

| Location | Contents |
| --- | --- |
| Public framework repository | Reusable code, documentation, synthetic fixtures, and illustrative strategies if added later. |
| Independent private application repository | Real strategies, tuning, research, and nonsecret application configuration. |
| Local or deployed runtime storage outside Git | API keys, passwords, session material, account identifiers, downloaded datasets, trade records, and operational logs. |

The private application is a separate repository that depends on the public
framework. A branch in the public repository is not a privacy boundary. Keep
private strategy code out of the public repository's history, issues, build
artifacts, and CI logs as well as its current files.

## Credentials and data

Commit configuration examples with placeholders only. Read actual credentials at
runtime from an appropriate local secret source; never require them for building
or running offline checks. An ignored local file is a convenience, not a secure
store or protection for a file already tracked by Git.

Give a component only the access it needs. Do not assume a provider offers a
data-only key: verify the selected authentication method's permissions. Keep
trading credentials and authenticated broker-session access out of public CI.
Development agents should use only an explicitly authorized, operator-installed
[local data service](data-access.md) under a restricted OS identity, not a
credential-bearing shell. The service's aggregate responses do not disclose
observations by default; enabling export requires separate data authorization.

A central secret store does not change these rules. The
[OpenBao provisioning example](https://github.com/zackboll/ada-market-framework/blob/main/deploy/examples/openbao/README.md)
uses invented data to show an operator-side identity reading one record and
provisioning the data service's two credential files. The framework, its
terminals and the service have no vault client. Storing a new version does not
revoke the old credential at the provider.

Downloaded market data is runtime input. Do not put it in public fixtures merely
because it was easy to obtain. Use synthetic examples unless redistribution
rights are established. Account state and logs can reveal private information
even when they contain no authentication secret.

Treat SQLite files, transaction journals, backups, query exports and stored
manifests as private market data too. Use an owner-only, trusted local directory
outside every Git worktree. Do not share CSV output or manifests from real runs.
See [storage file requirements](storage.md#private-files-and-archives).
Collector output and SQLite paths share [filesystem checks](filesystem.md):
do not route them through a Git worktree, even if a symlink leads back outside.

The [local web demo](web-architecture.md) serves only compiled-in assets and
invented data. Do not add private datasets or broker/session configuration to
its assets or run it as a proxy. Loopback is not an authentication boundary.

The separately invoked [historical server](historical-api.md) reads only the
operator-selected private database and requires a dedicated bearer token. Keep
that token in an owner-only file outside Git, never in URLs, command-line
arguments, logs, cookies, bundled scripts or browser storage. It is not a broker
credential. Local authorization does not protect against a privileged or
compromised same-UID process or prevent authorized clients from copying data.
The shared development identity disposition is unchanged. Only synthetic
qualification is in scope; production selection and disclosure are separate
operator decisions. Stored one-minute series are a further disclosure to every
token holder: the server refuses them, and indicators calculated from them, unless
started with `--minute-history`.

The optional [historical terminal](https://github.com/zackboll/ada-market-framework/blob/main/docs/historical-terminal.md) sends the token only
in same-origin historical API authorization headers. Lock, a current 401, reload
and navigation clear the application's authorization and displayed history. This
is not secure erasure or a confidentiality guarantee against browser memory,
extensions, developer tools, password managers, screenshots, privileged or
compromised same-UID processes. Use a trusted browser profile; do not capture or
publish real observations or diagnostic network traces.

The [collection terminal](https://github.com/zackboll/ada-market-framework/blob/main/docs/collection-terminal.md) adds a distinct owner-only
authorization token. The historical token does not grant job or import access.
Lock and navigation clear the collection token and application request state,
but do not cancel accepted work. An authorized import discloses normalized data
to the configured development database, not to a browser export route. Actual
deployment, authenticated collection, disclosure and remote access are separate
operator decisions; the shared-UID engineering exception does not grant them.
Synchronization adds a private startup calendar and process-local coverage
plans. The collection bearer exposes bounded calendar metadata and plan details,
not paths or raw archives. Lock does not cancel a confirmed synchronization
batch. Keep real plan details, usage counts and screenshots private; publish
only invented calendar and coverage examples.

The [research terminal](https://github.com/zackboll/ada-market-framework/blob/main/docs/research-terminal.md) has its own independent bearer
token and only exposes the operator's startup-approved scope and results from
one retained simulation. This holds for daily and minute configurations; the
calendar, lag and cutoff also stay under startup control. A benchmark can use only a
series of that scope, and its results are as private as those of the strategy. It never accepts filesystem paths from browsers or
contacts a collection service. Lock and current 401 clear application state,
not an already admitted run. Operator research settings, derived outputs,
screenshots and browser captures of real observations stay private. As for the
other loopback operator applications, this is not a same-UID or OS sandbox.

## Publication and CI

Public builds should use public dependencies and synthetic fixtures. They must
not fetch the private application. Untrusted pull-request jobs must not run on a
machine or network that exposes private strategies, credentials, or a broker
session. Keep future credentialed integration work separate from public CI.

Before publishing an existing private repository, examine its full history,
workflow logs, artifacts, and attachments. Removing a file in the latest commit
does not remove earlier copies. A secret scanner can help find credentials; it
cannot decide which trading ideas should remain private.

If a credential is exposed, revoke or rotate it first, then address the affected
files, logs, and history. Treat published strategy code as disclosed even if a
later commit removes it.
