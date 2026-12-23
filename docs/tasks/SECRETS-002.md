# SECRETS-002 — Qualify provisioning against a disposable OpenBao

**Status: `ACTUAL_OPENBAO_QUALIFIED` for OpenBao 2.7.4 in dev mode, with invented
data.** The verified release executable completed the integration tests. Nothing was
deployed. No TrueNAS system, existing vault, credential, provider or broker was
contacted, and no service, worker, protocol or provider source changed. The guide and
the opt-in command are in the
[example's README](../../deploy/examples/openbao/README.md#optional-check-against-a-disposable-openbao).

## Baseline

`origin/main` at `0bcc8a14dbb7f231e111e8ec754ed0331329349d` (merge of PR #83), in an
isolated worktree on `feature/secrets-002-openbao-qualification`.

## Verified release

| Item | Value |
| --- | --- |
| Release | OpenBao 2.7.4, published 2026-12-17, the latest stable release on 2026-12-22 |
| Source | <https://github.com/openbao/openbao/releases/tag/v2.7.4>, commit `d4c90227aed1b223f313500d5aaccef7c39fdc3f` |
| Archive | `openbao_2.7.4_linux_amd64.tar.gz` |
| Archive SHA-256 | `07da74902ea02b35acf06dd5e446e02fd8dd982f82ca06a0ae6c4e27a38d0cd4` |
| `bao` SHA-256 | `5c89a3f9548bcde54f33f2c55b7eb378814d100c63a7ce8f332ba9330f9ec04a` |
| Signing key | `66D1 5FDD 8728 7219 C8E1 5478 D200 CD70 2853 E6D0` |

GnuPG verified the signatures of both `checksums.txt` and the archive, the archive
matched its line in `checksums.txt`, and the key's fingerprint matched the one in
OpenBao's installation guide on `openbao.org`. The Sigstore bundles were not checked,
because `cosign` was not available. The files stayed in a private temporary directory
outside Git, and nothing was installed. The digests are recorded in
[`openbao-release.json`](../../deploy/examples/openbao/openbao-release.json).

## Actual and simulated evidence

| Area | Evidence |
| --- | --- |
| Policy, KV v2 versions, deletion, rotation, seal, outage, revocation, AppRole, audit redaction | **Actual** OpenBao 2.7.4, dev server in private namespaces: 6 tests |
| Sealing during those tests | Simulated: in-memory sealer |
| `systemd-creds` round trip | **Actual** tool, throwaway key: 3 tests |
| Value contract, restart, rotation in the collector | **Actual** Ada service; simulated vault and sealer: 2 tests |
| Validation, faults, `SIGKILL`, competing processes | Simulated responses; real filesystem and locks: 23 tests |
| The proof's own isolation and reporting | Intercepted loading, disposable repository: 8 tests |
| TLS, initialization, manual or automatic unsealing, persistent storage, backup, restore, upgrade, TrueNAS | **Not tested** |

## Results

The unmodified SECRETS-001 harness passed first (2 tests). It was then extended.

| Subject | Result with OpenBao 2.7.4 |
| --- | --- |
| Policy | The one read succeeds. Every other operation tried returns 403: writes, patch, list, scan, metadata, subkeys, delete, undelete, destroy, token and system paths, and six unrelated records, including neighbours that differ in one path segment |
| Versions | Both fields come from the selected version. A stale check-and-set write is refused |
| Deleted, destroyed, missing | 404 with metadata for deleted and destroyed versions, 404 without it for missing ones, as the mock assumed. The fixture has the same members as a real response |
| Rotation | Complete pairs 1 and 2 rotate, and rollback works without the server |
| Failure | Missing, deleted, destroyed, revoked, sealed (503) and stopped each leave the live generation byte-identical |
| AppRole | The documented role gives a wrapped SecretID that unwraps once, logs in once, and a token that reads once |
| Redaction | No value in the server log, audit log, errors or output; no token in the audit log or output |
| Cleanup | A test ends its server and finds the port closed, the scratch directory gone and a new server empty. After one run was killed by hand with `SIGKILL`, no process or file remained |

### Discrepancies

| Assumed before | Actual | Change | Regression |
| --- | --- | --- | --- |
| A bad version number is harmless, because its response is refused | Version 0 and negative versions return the **latest** pair. The example sent the request first, which disclosed values and used up the token | The number is checked before the request | Mock and actual |
| Any positive number is valid | Above 2^63 - 1 the server returns 500, which was reported as `vault_unavailable` | Refused as `invalid_requested_version` | Mock and actual |
| Audit devices are enabled at run time | The API refuses; they must be in the server's configuration | README corrected; the harness declares one | Actual |
| A missing version was never written | Versions removed by `max_versions` look the same, and deleting the metadata restarts the numbers at 1 | Documented | Actual |
| A single-use token is used up by its read | A denied request uses it up too | Documented | Actual |
| The token sees only its record | It can also read its mount's name and settings from `sys/internal/ui/mounts` | Documented | Actual |

Two gaps in the harness were closed as well. The dev server prints its root token and
unseal key to its log, so output that holds a token is now withheld. The leak check
knew only versions 1 to 3, so other versions no longer have a value.

Scratch files moved into private memory, because a killed run had left a directory
behind. The isolation checks are unchanged.

Eighteen temporary single-change mutations, on copies outside Git, were each
detected. One, a wildcard for the provider segment, was missed at first and led to
the neighbouring records in the policy test.

## Production requirements and architecture

The README lists the
[remaining requirements](../../deploy/examples/openbao/README.md#before-a-production-deployment)
for storage, TLS, initialization, unsealing, audit, backup and recovery, and a
[suggested TrueNAS architecture](../../deploy/examples/openbao/README.md#suggested-architecture-on-truenas):
one node on dedicated datasets, HTTPS from the administrator's host only, and manual
Shamir unsealing. Both come from documentation, not from tests. For one collector,
systemd alone remains the smaller sufficient option.

## Commands and results

Alire targets used `gnat_native=14.2.1` (reports GNAT 14.2.0) and
`gprbuild=25.0.1`; the paths of both executables were checked. Documentation targets
used GNATdoc 26.0.0 with the binary digest pinned in `toolchain.json`.

| Command | Result |
| --- | --- |
| `make qualify-openbao OPENBAO_BIN=...` | Passed: `ACTUAL OpenBao 2.7.4`, 6 tests, none skipped |
| `alr -n exec -- make test-openbao-provisioning` | Passed: 8 + 23 + 3 + 2 tests, none skipped |
| `alr -n exec -- make test-data-access` | Passed: 7 tests |
| `alr -n exec -- make test-https` | Passed: native receipt checks and 7 tests |
| `make test-docs docs-guard` | Passed: 113 tests; no regressions against `0bcc8a1` |
| `make docs-check docs-inventory` | Passed: 158 specifications and 288 bodies classified |
| `alr -n exec -- make docs-coverage` | Passed: 0 gaps |
| `make docs-browser` | Passed in Chromium; no request left loopback |
| `git diff --check origin/main HEAD` | Passed |

They ran on commit `3cd9553ad72385d12b1083ad2ada1dfe94feef76` (tree
`3114fcce7e4a4e88e5372df785c7f7a7728be029`); the commit after it changes only this
record. The README's download, verification and run commands were also executed as
written. Logs stay outside Git.

No published guide, source or example changed, so the documentation site's evidence
pins are unchanged. The README and this record are read on GitHub only. CI does not
run OpenBao; it runs the extended offline tests through the existing step.

## Limitations

- The evidence covers one release, on Linux x86-64, in dev mode. The container image
  was not tested.
- The policy test covers the operations it lists, not every OpenBao endpoint.
- The example still has no vault client; the harness speaks HTTP on loopback.
- The limitations of [SECRETS-001](SECRETS-001.md#limitations) about power loss,
  mismatched pairs, the lock and process memory still apply.
