# SECRETS-001 — OpenBao provisioning for the systemd credential interface

**Status: offline proof with invented data. Nothing was deployed.** No credential,
private data, installed service, host configuration, provider or existing vault
was read, contacted or changed. The design, policy, operator procedure and
burden comparison are in the
[example's guide](../../deploy/examples/openbao/README.md).

## Baseline

- Base: `origin/main` at `0b50edface7182696ebe1fdf05fc42b1eac9844e` (merge of
  PR #81), in an isolated worktree on `feature/secrets-001-openbao-provisioning`.
- PR #82 (VALIDATION-014) was open. It also edits `Makefile`, `ci.yml` and the
  guide pins; its worktrees were not touched.
- References: OpenBao KV v2 and policy guides (2.7.x), AppRole, token, audit and
  seal guides, the KV v2 read handler's source for deleted and destroyed
  versions, and Debian 13's `systemd.exec(5)` and `systemd-creds(1)` (257.13).

## Decisions

- **No Ada change.** The credential files and their contract stay as they are, so
  no reusable component was needed. The proof is standard-library Python and has
  no vault client.
- **A generation is a directory**, exchanged by one `renameat2` call with the unit
  stopped. The administrator guide said to replace both files atomically without
  saying how; it now does.
- **The operator names the version.** The policy cannot list versions, and a
  reader that took the latest one could not detect an unexpected write.
- **Strict record.** Exactly the two named fields; a scheduled deletion is refused.
- **Private namespaces for `systemd-creds`.** An empty tmpfs hides the host's key
  directory, so the tool creates and discards its own key.

## Tested boundary

| Area | Evidence |
| --- | --- |
| Validation, pairing, faults, `SIGKILL` at six stages, rollback, redaction | Mock response and sealer, real filesystem: 19 tests |
| Round trip, name binding, damage, wrong key, rotation | Actual `systemd-creds` 257.13, throwaway key: 3 tests |
| Value contract, restart in an outage, rotation, rollback, rate ledger, archives | Actual unmodified Ada service on loopback, mock vault and sealer: 2 tests |
| Policy enforcement, versions, revocation in OpenBao | **Not run** |
| `LoadCredentialEncrypted=` in a started unit | **Not run here**; covered earlier by the DATA-ACCESS-001 guest |

Fifteen temporary single-change mutations of `provisioning.py`, such as accepting
a newline, dropping the version check, swapping the fields, replacing the exchange
with delete and rename, or putting a value in an error, were each detected by the
mock tests. They ran on copies outside Git.

**OpenBao integration: unrun.** No `bao` executable was installed, and none was
downloaded to run. The recipe's own mechanics (namespaces, requests, assertions)
passed against a throwaway stub outside Git. That is not evidence about OpenBao;
the policy file has only been checked as text.

## Commands and results

Alire targets used `gnat_native=14.2.1` (reports GNAT 14.2.0) and
`gprbuild=25.0.1`; the paths of both executables were checked. An initial build
that had resolved GNAT 16.1.0 was discarded.

| Command | Result |
| --- | --- |
| `alr -n exec -- make test-openbao-provisioning` | Passed: 19 + 3 + 2 tests, none skipped |
| `alr -n exec -- make test-data-access` | Passed: 7 tests |
| `alr -n exec -- make test-https` | Passed: native receipt checks and 7 tests |
| `make test-docs` | Passed: 113 tests |
| `make docs-guard` | Passed: no regressions against `0b50edf` |
| `make docs-check` | Passed: 10 packages, 75 guides, byte-identical rebuild |
| `make docs-inventory` | Passed: 158 specifications and 288 bodies classified |
| `alr -n exec -- make docs-coverage` | Passed: 0 gaps |
| `make docs-browser` | Passed in Chromium; no request left loopback |

The documentation checks ran on commit `30a02d2bdd68e1557c06a7de82eb52ed3fc477f3`
(tree `eebbc779edc16476493f1afb01c79e0ecb9ca9da`). The commit after it changes only this
record, which no check renders. The `gnatdoc` on `PATH` is not the pinned build and
was rejected, so the pinned 26.0.0 archive was downloaded to the task's temporary
directory and both of its digests were checked against `toolchain.json`.

`git diff origin/main -- deploy/systemd services providers src` is empty, so the
service, unit, policy and provider sources are unchanged.

CI runs the proof as one step after `test-data-access` in the Alire job, whose
executables it reuses. The three test programs take about five seconds locally.
On a runner without unprivileged namespaces the `systemd-creds` part prints
`NOT RUN` and does not fail the job.

## Publication

`docs/privacy.md` is a published guide and gained one paragraph, so the guide
contract was adopted again. No source file is newly published. The administrator
guide, the example and this record are read on GitHub only.

A trial merge with PR #82 at `6768ee0` conflicts only in the guide contract's
digest line of `docs/gnatdoc/enhance.toml`; `Makefile`, `ci.yml` and
`authored.json` merge cleanly. Whichever branch merges second runs
`make docs-source-pin-adopt` on the integrated tree.

## Limitations

- TLS, AppRole login, response wrapping, unsealing, backup and audit are described
  from the documentation, not tested.
- The exchange is atomic for other processes. Durability after a power loss
  depends on the filesystem and was not tested.
- A pair that was already mismatched when it was written to the vault cannot be
  detected without asking the provider.
- Values are not erased from process memory.
- Deployment, migration, and paper-trading or Empower integrations are separate
  decisions.
