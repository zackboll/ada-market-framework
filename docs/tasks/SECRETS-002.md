# SECRETS-002 — Qualify provisioning against a disposable OpenBao

**Status: `ACTUAL_OPENBAO_QUALIFIED` for OpenBao 2.7.4 in dev mode, with invented
data.** The verified release executable completed the integration tests. Nothing was
deployed. No TrueNAS system, existing vault, credential, provider or broker was
contacted, and no service, worker, protocol or provider source changed. The guide and
the opt-in command are in the
[example's README](../../deploy/examples/openbao/README.md#optional-check-against-a-disposable-openbao).

## Baseline

`origin/main` at `0bcc8a14dbb7f231e111e8ec754ed0331329349d` (merge of PR #83), in an
isolated worktree on `feature/secrets-002-openbao-qualification`. Revision R1 merged
`origin/main` at `8579cbd9939bd40d98c194703ad4987a8eafb545` (merge of PR #85) without
conflicts; its parallel CI workflow is unchanged.

## Revision R1

Review of `b98e820148fd59e4691485b384aebf3ff4b90714` found four problems:

| Problem | Change | Regression |
| --- | --- | --- |
| Only the parent enforced the recorded executable. The isolated child could fall back to `SUPPLIED` and run another one | The mandatory mode reaches the child. The child copies the executable into sealed memory, checks the copy's digest and starts every server from it | Intercepted launches: a file replaced after the parent's check starts nothing; one replaced later has no effect |
| Runs with no tests, a skipped test or a missing test exited with success | Six named scenarios must pass, any other test must pass too, and nothing may be skipped. Only then is `ACTUAL_OPENBAO_QUALIFIED` printed. Exploratory runs always say `UNQUALIFIED`. Ordinary offline runs may still skip, but not be empty | Sixteen incomplete or failing runs, among them a replacement test with the right count, an unexpected success and a failed cleanup |
| `marker()` gave values that the leak check did not know for `True`, `1.0` and unknown names | Exact types, names and versions are required before a value is derived; the error omits the input | 24 refused inputs with the derivation intercepted; every permitted value is found as text, hexadecimal and Base64 at each alignment |
| The text said that the API refuses audit devices, without the exception | It now describes the default and names `unsafe_allow_api_audit_creation`, which stays off | Actual: the administrator's request gets 400 and no device is added |

With the reviewed implementation, 8 of the 15 tests in the corrected `test_safety.py`
fail; with the correction all pass. Three of the eight fail there at least partly
because an interface or a title is new, so the reviewer's controls were also run
directly: the reviewed `main` exits with 0 for no tests, for six with one skipped and
for five of six, and the corrected one with 1.

The documented download steps also piped `gpg` into `grep`, which hid its exit status.
They now stop on it, and also check the archive's own signature. With an altered
checksum file, archive or signature, the steps stopped before extracting anything.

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
outside Git, and nothing was installed. R1 downloaded the same release
again and repeated these checks, with exit status 0 from both `gpg` runs. The digests
are recorded in [`openbao-release.json`](../../deploy/examples/openbao/openbao-release.json).

## Actual and simulated evidence

| Area | Evidence |
| --- | --- |
| Policy, KV v2 versions, deletion, rotation, seal, outage, revocation, AppRole, audit redaction | **Actual** OpenBao 2.7.4, dev server in private namespaces: 6 tests |
| Sealing during those tests | Simulated: in-memory sealer |
| `systemd-creds` round trip | **Actual** tool, throwaway key: 3 tests |
| Value contract, restart, rotation in the collector | **Actual** Ada service; simulated vault and sealer: 2 tests |
| Validation, faults, `SIGKILL`, competing processes | Simulated responses; real filesystem and locks: 23 tests |
| The proof's own isolation and reporting | Intercepted loading and launches, disposable repository: 15 tests |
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
| Audit devices are enabled at run time | By default the API refuses, and they are declared in the server's configuration. `unsafe_allow_api_audit_creation` is a documented exception, which was not enabled or tested | README corrected; the harness declares one | Actual |
| A missing version was never written | Versions removed by `max_versions` look the same, and deleting the metadata restarts the numbers at 1 | Documented | Actual |
| A single-use token is used up by its read | A denied request uses it up too | Documented | Actual |
| The token sees only its record | It can also read its mount's name and settings from `sys/internal/ui/mounts` | Documented | Actual |

Two gaps in the harness were closed as well. The dev server prints its root token and
unseal key to its log, so output that holds a token is now withheld. The leak check
knew only versions 1 to 3, so other versions no longer have a value.

Scratch files moved into private memory, because a killed run had left a directory
behind. The isolation checks are unchanged.

Temporary single-change mutations ran on copies outside Git. In R1 all 37 were
detected: 16 from the first version and 21 of the new rules. Two were missed at first.
A wildcard for the provider segment led to the neighbouring records in the policy
test, and dropping the rule against skips led to the control with a skipped class.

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
| `make qualify-openbao OPENBAO_BIN=...` | Passed: `ACTUAL_OPENBAO_QUALIFIED`, 6 tests, none skipped |
| `alr -n exec -- make test-openbao-provisioning` | Passed: 15 + 23 + 3 + 2 tests, none skipped |
| `alr -n exec -- make test-data-access` | Passed: 7 tests |
| `alr -n exec -- make test-https` | Passed: native receipt checks and 7 tests |
| `make test-docs docs-guard` | Passed: 113 tests; no regressions against `8579cbd` |
| `make docs-check docs-inventory` | Passed: 158 specifications and 288 bodies classified |
| `alr -n exec -- make docs-coverage` | Passed: 0 gaps |
| `make docs-browser` | Passed in Chromium; no request left loopback |
| `git diff --check origin/main HEAD` | Passed |

The results are from R1, on commit `1b1dff73781174bee6a175bd1bd774468a50dc26` (tree
`38d0182a7fb695ac75e8b459c4056d05f5edb6bf`), which holds the corrected code and the
merge of `main`. The commit after it changes only this record. A record cannot name
its own commit, so the pull request names the final one and the checks repeated on it.
The first version's results, on `3cd9553` and again on `b98e820`, are superseded.

The README's download, verification and run commands were executed as written. Logs
stay outside Git.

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
