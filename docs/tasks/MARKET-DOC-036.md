# MARKET-DOC-036 — Operational documentation

Two new guides tie the component documents together:
[operating local services](../operations.md) (which program for which job,
credentials, tokens, logs, exit codes, recovery, privacy) and
[troubleshooting](../troubleshooting.md) (messages, causes and remedies).

The audit covered collection, synchronization, storage, the data service, the
browser terminals, systemd credentials and the OpenBao example. Corrections:

| Document | Correction |
| --- | --- |
| [Storage](../storage.md), [historical API](../historical-api.md) | While a hot journal waits to be applied, **every** command fails, not only read-only access. Other leftover journals block nothing. The recovery steps are written down |
| [Data access](../data-access.md) | Exit code 3 also covers a missing permission and a damaged reply; what the journal shows |
| [Research runner](../research-runner.md) | Exit code 1 for wrong usage too |
| [Incremental collection](../incremental-collection.md) | The archive directory is created if missing, but the mode of an existing one is not checked. After an interruption, run `sync` again instead of importing its archive |
| [Collection terminal](../collection-terminal.md) | Two undocumented response fields and three error codes, with the routes that send them |
| [Synchronization terminal](../synchronization-terminal.md) | A broken link |
| [Web architecture](../web-architecture.md) | Private endpoints exist, in separate programs |
| [Service installation](../deployment/marketdata-service.md) | New section: what to check when the service does not start |
| [Security policy](../../SECURITY.md), [README](../../README.md) | No longer describe only the offline bootstrap |

**How it was checked.** Messages and exit codes were compared with the source.
The two kinds of leftover journal and the recovery, the refused empty database file, the
directory rules and the usage errors were reproduced with invented data and the
local programs. No provider, vault, installed service or credential was used.
Installing the service and rotating credentials remain operator work and were
not run.

Work that is not merged is not described: SECRETS-005 (PR #100) and WEB-010
(PR #101). The guides with screenshots stay on GitHub, because the enhancer
cannot publish images; the portal and the operations guide link them.
