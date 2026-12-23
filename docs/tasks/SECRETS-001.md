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
- **One operation at a time** (R1). A kernel lock beside the exchanged directories
  is taken before any cleanup and held to the end. A competing run ends as
  `store_busy` instead of waiting, so an operator sees the overlap.

## Revision R1

Review of `7da4929a1a98f650db5ae5afa4a1b5a921e3c7bd` found four problems:

| Problem | Change | Regression |
| --- | --- | --- |
| Test discovery could run the real-tool tests outside their namespaces; one renames the host key | The classes are skipped unless the kernel's tables show a one-user namespace and the empty mounts made by `isolation.py`; the OpenBao class also needs a loopback-only network | Both files are loaded by discovery and by name, with the word `isolated` and `OPENBAO_BIN` set, under an audit hook that refuses effects: no attempt. With the guard forced open, the same probe stops every test |
| The marker check walked the checkout and read ignored and private files | It reads regular files in the Git index, from Git's object store, and fails without Git metadata | In a disposable repository, inotify sees no open of ignored, untracked or unstaged content; a marker in a staged file or path fails without being shown |
| A second refresh could delete the first one's verified staging directory | The lock described above | Two processes ordered by pipes: every operation is excluded at every stage, then pair, manifest and rollback copy are checked, also after `SIGKILL` |
| The guide suggested that recovery keys can open a restored backup | Shamir shares and auto-unseal recovery keys are now distinguished | None; checked against the OpenBao 2.7.x seal guide |

In a disposable copy of the reviewed commit, the two-writer order reproduced the
report: the first refresh returned success, the second failed with `sink_failed`,
and only `alpaca-key.cred` was live. With the reviewed implementation files, the
new serialization and discovery regressions both fail. The discovery check ran
unprivileged with every operation refused, so no key, server or endpoint was
reached.

## Tested boundary

| Area | Evidence |
| --- | --- |
| Loading without isolation, inputs of the marker check | Intercepted operations, disposable Git repository: 5 tests |
| Validation, pairing, faults, `SIGKILL` at seven stages, competing processes, rollback, redaction | Mock response and sealer, real filesystem, processes and lock: 22 tests |
| Round trip, name binding, damage, wrong key, rotation | Actual `systemd-creds` 257.13, throwaway key: 3 tests |
| Value contract, restart in an outage, rotation, rollback, rate ledger, archives | Actual unmodified Ada service on loopback, mock vault and sealer: 2 tests |
| Policy enforcement, versions, revocation in OpenBao | **Not run** |
| `LoadCredentialEncrypted=` in a started unit | **Not run here**; covered earlier by the DATA-ACCESS-001 guest |

Thirty temporary single-change mutations were each detected by the tests. They
ran on copies outside Git. Fifteen repeat the original set, such as accepting a
newline, dropping the version check, swapping the fields or replacing the exchange
with delete and rename. Fifteen are new, such as sharing the lock, cleaning up
before taking it, retiring after releasing it, trusting the word or variable, or
reading working files. A first run missed two: one mutation did not change
behavior and was corrected, and the other led to the unstaged-content check.

**OpenBao integration: unrun.** No `bao` executable was installed, and none was
downloaded to run. The recipe's own mechanics (namespaces, requests, assertions)
passed against a throwaway stub outside Git, again after R1. That is not evidence
about OpenBao; the policy file has only been checked as text. The result line now
says `SUPPLIED bao executable`, because the script cannot know what it was given.

## Commands and results

Alire targets used `gnat_native=14.2.1` (reports GNAT 14.2.0) and
`gprbuild=25.0.1`; the paths of both executables were checked. An initial build
that had resolved GNAT 16.1.0 was discarded. The results are from R1.

| Command | Result |
| --- | --- |
| `alr -n exec -- make test-openbao-provisioning` | Passed: 5 + 22 + 3 + 2 tests, none skipped |
| `alr -n exec -- make test-data-access` | Passed: 7 tests |
| `alr -n exec -- make test-https` | Passed: native receipt checks and 7 tests |
| `make test-docs` | Passed: 113 tests |
| `make docs-guard` | Passed: no regressions against `0b50edf` |
| `make docs-check` | Passed: 10 packages, 75 guides, byte-identical rebuild |
| `make docs-inventory` | Passed: 158 specifications and 288 bodies classified |
| `alr -n exec -- make docs-coverage` | Passed: 0 gaps |
| `make docs-browser` | Passed in Chromium; no request left loopback |
| `git diff --check origin/main HEAD` | Passed |

All of them ran on commit `7588fcc9e1e8561f254a7114310c4acace667410` (tree
`dd148d525decd075949d937346c2dfd7a64a9b52`) with Python 3.13.5 and Git 2.47.3. The
commit after it changes only this record, which the documentation site does not
render. The `gnatdoc` on `PATH` is not the pinned build and was rejected, so the
pinned 26.0.0 archive was downloaded to the task's temporary directory and both of
its digests were checked against `toolchain.json`. Logs stay outside Git.

`git diff origin/main -- deploy/systemd services providers src` is empty, so the
service, unit, policy and provider sources are unchanged.

CI runs the proof as one step after `test-data-access` in the Alire job, whose
executables it reuses. The four test programs take about six seconds locally.
On a runner without unprivileged namespaces the `systemd-creds` part prints
`NOT RUN` and does not fail the job.

## Publication

`docs/privacy.md` is a published guide and gained one paragraph, so the guide
contract was adopted again. No source file is newly published. The administrator
guide, the example and this record are read on GitHub only. R1 changed no published
input, so it kept the adopted pins.

PR #82 was still open at R1. A trial merge with it at `6768ee0` conflicts only in the guide contract's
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
- The lock excludes only programs that take it. It does not stop an administrator
  from editing the directories or systemd from starting the unit.
- Values are not erased from process memory.
- Deployment, migration, and paper-trading or Empower integrations are separate
  decisions.
