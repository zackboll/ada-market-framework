# SECRETS-003 — Qualify persistent OpenBao operation and recovery

**Status: `ACTUAL_OPENBAO_PERSISTENCE_QUALIFIED` for OpenBao 2.7.4 on one node, with
invented data in private memory.** Persistence was shown across server processes, not on
a disk. Nothing was deployed. No TrueNAS system, existing vault, credential, provider or
broker was contacted. The procedures are in the
[example's README](../../deploy/examples/openbao/README.md#optional-check-of-a-persistent-server).

## Baseline

`origin/main` at `b4c58f9e6e5445612892c22c834fad039c7f9eb3` (merge of PR #86), in an
isolated worktree on `feature/secrets-003-openbao-persistence`.

The release is the one that [SECRETS-002](SECRETS-002.md#verified-release) recorded, and
`openbao-release.json` is unchanged. It was downloaded again with the README's steps:
both `gpg` signatures were good and made by the recorded key, the archive matched
`checksums.txt`, and `bao` has the recorded digest `5c89a3f9...9ec04a`. The Sigstore
bundles were not checked. The unmodified `qualify-openbao` passed first.

## What was built

| File | Purpose |
| --- | --- |
| `integration_persistence.py` | Eight scenarios against the real server |
| `supervision.py` | The parent: interrupts two runs, looks for leftovers, gives the verdict |
| `qualification.py` | Pinning, sealing, entry point and requests, moved out of `integration_openbao.py` so that both checks share them |
| `test_persistence.py` | Offline regressions with stand-in processes; runs in CI through `test-openbao-example` |
| `test_platforms.py`, `platform_double.py` | The offline tests and the refusals on simulated systems that lack something |
| `vault_double.py` | In-memory double of the server, against which the unchanged scenarios meet lost and leaked data |

- **The child does not give the verdict.** It cannot see what outlives it. It reports the
  scenarios that passed, and the parent decides after looking for processes and files.
- **The parent looks only at its own descendants.** While it supervises it is a child
  subreaper (`prctl`), so the kernel gives it every orphaned descendant, also a detached
  one with another environment. `waitid` answers whether any is left. It signals
  the run that it started, which it has not yet reaped, and adopted ones through a pidfd
  that `waitid` has confirmed as its child. It opens nothing of another process in
  `/proc`.
- **Sealing has a prerequisite check.** A Python build without `os.memfd_create` or the
  seals of `fcntl` ends as `NOT RUN` and names what is missing. The seals are also read
  back from the kernel, and a copy that is not sealed is never run.
- **An abandoned run ends.** The child watches a pipe from its parent. Without it, a
  run whose parent was killed could have continued on its own.

## Results

| Scenario | Result with OpenBao 2.7.4 |
| --- | --- |
| `test_tls` | The right CA and name connect. Another CA, another name, the bare address, an expired and a not yet valid certificate are refused by Python's client and by `bao`. Plain HTTP gets status 400, TLS 1.2 is refused, a missing certificate prevents the start. A renewed certificate is loaded on `SIGHUP`. Only loopback sockets exist |
| `test_initialization_and_restart` | Status 501, then one initialization; a second gets 400. Two graceful restarts on the same Raft storage: sealed each time, still sealed with two shares or a repeated one, open with three. Policies, mounts, versions, metadata and AppRole settings are equal before and after |
| `test_killed_server_recovers` | After `SIGKILL`, three shares open it again. AppRole settings and RoleID, policies, mounts and metadata are equal, both versions hold their own values, and a new login with the role provisions version 2 |
| `test_outage_keeps_the_generation` | Sealed, stopped and restarted but still sealed: the refresh fails and the collector's generation is byte-identical |
| `test_restore_in_place` | Truncated and altered snapshots are refused, also with `-force`. After each of the four refusals the metadata, policies, mounts and AppRole are equal to those before, versions 2 and 3 hold their values and version 1 is still destroyed. The intact one brings back the earlier state, and the role works |
| `test_restore_after_losing_the_server` | See below |
| `test_audit` | Same device and file after a restart, values only as HMACs, rotation by `SIGHUP`. All files are inspected before a mount hides them, and those on the mount before it goes. A full audit file system stops the vault but not the collector |
| `test_cleanup` | Server, port and files are gone, and the next server is uninitialized |

After each scenario the server is stopped, so that its last writes count. Then every file
of the server and every unpacked snapshot is searched for values, tokens, shares and TLS
keys, and must be private to its owner.

### Recovery evidence

Two versions were saved. Afterwards a third version was written and provisioned, the
policy was changed, another was added, one token was issued and one revoked. The server
was stopped and its directories were set aside. A new, empty server with other shares then
restored the file.

| Measurement | Value |
| --- | --- |
| Snapshot size | 25,625 bytes |
| Saving | 0.10 s |
| Recovery, from no server to verified records | 8.26 s |
| of which installing the snapshot | 0.07 s |
| of which waiting for the server to seal itself | 5.85 s |

Verified afterwards: both versions, the original policies, mounts and AppRole, a login with
that role, and another restart. The original three shares were required; the new server's
shares got status 400.

The times come from a few records in memory on a busy workstation, with no person
involved. They are not an estimate for a real recovery, where finding the share holders
will dominate.

### What the real server showed

| Finding | Consequence |
| --- | --- |
| After `-force` the server stays unsealed for some seconds, although its keys no longer fit | Wait until it reports that it is sealed |
| The declared audit device is part of the stored state. With another file path the server unseals but never becomes active | Restore with the same configuration, path included |
| A token revoked after the snapshot works again after the restore | Revoke again |
| The number of a lost version is reused for other values | A collector ahead of the vault must be provisioned again |

The first complete run failed in three scenarios because of faults in the new harness: the
text expected from Python for an unknown CA, an unmount while the server had a file open,
and a cleanup check that counted that mount point. They were corrected; no server
behavior was involved.

## Negative controls

Temporary single-change mutations ran on copies outside Git. These are the results before
the review; the [corrections](#corrections-after-review-secrets-003-r1) have their own.

- **Harness, offline:** all 28 are detected. One was missed at first, a child that prints
  the verdict itself, and led to `test_only_the_parent_gives_the_verdict`.
- **Real server:** all 12 are detected, among them a certificate that also names the wrong
  host, a listener on all addresses, storage emptied between restarts, a lower threshold,
  an omitted restore, unsealing with the new server's shares, an unredacted audit log and
  a token in the server's log.

## Corrections after review (SECRETS-003-R1)

An independent review of `0715d44fa2a76e3468ecbdc667614824acfc8045` found four faults in the
harness. None concerned OpenBao itself.

| Finding | Correction |
| --- | --- |
| P1: the search for leftovers, and the offline tests' cleanup, read the environment of every visible process. The cleanup chose processes to kill by it | Ownership instead of a search, as described above. The stand-ins get a constructed environment |
| P2: a mount hid `audit.log` and `audit.1` before the final inspection, and the mounted files were never inspected | The server is stopped and the files are inspected before the mount, and again before it is removed |
| P2: the killed-server scenario had no AppRole and did not read both versions | It compares the AppRole too, reads both versions and logs in again |
| P2: the state was not compared after each refused restore | It is compared after each of the four |

The reviewed code was tried only on fixtures: files that stand for `/proc`, and an
intercepted `kill`. There it opened the unrelated process's environment and chose the
process to be killed. Against `vault_double.py`, the reviewed scenarios missed 33 of the
injected faults, and 8 more could not be injected because there was no AppRole. The
corrected scenarios detect all of them.

The offline tests now run beside simulated unrelated processes that carry the run's name.
A test fails if one is opened or signaled, or if anything is opened in the real `/proc`
under a process number.

Single-change mutations ran again on copies outside Git, each set with an unmutated
baseline that passed:

- **Harness, offline:** all 46 are detected. 26 are from before the review; the other two of
  the 28 changed code that no longer exists.
- **Real server:** all 8 are detected: a value in `audit.1`, in the current `audit.log` and in
  the log on the mount, a destroyed version and a deleted AppRole after the kill, changed
  metadata after a refused restore, and a run without a process namespace, whose server
  outlived it. The AppRole was deleted at two different points.

### Commands and results after the corrections

The release was downloaded and verified again with the README's steps. All results are from
`ec5495e9850a150d096b3ceb9c65bdca86a3c9e1` (tree
`db13ef92eb18be4a6600b5d935bb03b9493b5344`), which includes `main` at
`93b50893bcfc4da66946e056e87aaf0bd549351a`. Later commits change only
`test_persistence.py` and this record; the pull request names the final commit and the
checks repeated on it.

| Command | Result |
| --- | --- |
| `make qualify-openbao OPENBAO_BIN=...` | Passed: `ACTUAL_OPENBAO_QUALIFIED`, 6 tests, 0 skipped |
| `make qualify-openbao-persistent OPENBAO_BIN=...` | Passed: `ACTUAL_OPENBAO_PERSISTENCE_QUALIFIED`, 8 tests, 0 skipped |
| `alr -n exec -- make test-openbao-provisioning` | Passed: 15 + 25 + 23 + 3 + 2 tests, 0 skipped |
| `alr -n exec -- make test-data-access` | Passed: 7 tests |
| `alr -n exec -- make test-https` | Passed: native receipt checks and 7 tests |
| `make test-docs docs-guard` | Passed: 113 tests, no regressions |
| `make docs-check docs-inventory` | Passed: 162 specifications and 294 bodies classified |
| `alr -n exec -- make docs-coverage` | Passed: 0 gaps |
| `make docs-browser` | Passed in Chromium; no request left loopback |
| `git diff --check origin/main HEAD` | Passed |

## Portability of the offline proof (SECRETS-003-R2)

An independent review of `f98e3b7d55db6f07a1468dab085eccbb569b1f65` confirmed the four
corrections above and found one more fault (P2): the offline tests assumed that the machine
offers everything that the real check needs. Without `/proc/self/task/*/children`, which
depends on the kernel's `CONFIG_PROC_CHILDREN`, `make test-openbao-example` failed, and one
test left a live process. A Python without the file seals of `fcntl` failed six tests.

| Cause | Correction |
| --- | --- |
| Tests of one missing prerequisite met another one first | Each test provides the others and takes one away |
| Tests of decisions used real processes | `Decisions` and `Ownership` in `test_persistence.py` run everywhere, with a double of the kernel's answers and the real decisions. The scenario faults never needed a process |
| Tests called `complete` directly, past the check in `supervise`, and started processes that nobody could end | `Child`, the only place that starts a run, refuses unless its processes can be owned. The tests that need real ones are skipped as a class, before their setup, with the name of what is missing |
| `end` gave up silently after its time | It raises `NotEnded`, and the check fails and says so |
| Only the names in Python were checked | The kernel is asked too: whether it lists children, answers by process handle and lets a process adopt orphans |

The [README](../../deploy/examples/openbao/README.md#what-the-system-has-to-offer) lists what
is optional for the offline proof and what the real checks require. The rules for the real
checks are unchanged: no unsealed executable, no search among other processes, no skip.

### Supported and unsupported systems

`test_platforms.py` runs the unchanged files in a Python that lacks the names, the `/proc`
entry or the programs. A separate process adopts every orphan and reports whether one is
left. In addition, `make test-openbao-example` and `unittest discover` ran as a whole on
each of these systems. All passed, no descendant was left and no verdict was printed:

| System | Skipped by `make` | Skipped by discovery |
| --- | --- | --- |
| Everything present, Python 3.13 | 0 | 3 |
| No `/proc/self/task/*/children` | 11 | 14 |
| No names for file seals | 0 | 3 |
| None of the names for ownership and seals | 11 | 14 |
| Python 3.11 build without the seals of `fcntl` | 0 | 3 |
| Python 3.12 build without the seals of `fcntl` | 0 | 3 |

The 11 skips are the tests in `Supervision`, which use real processes; each names what the
system lacks. Discovery also skips the three tests of `systemd-creds`, because they run
only in the isolated child that their file starts. The missing features of the middle three
rows were simulated on Linux 6.12; the last two rows are Python builds that really lack the
names. No kernel without `CONFIG_PROC_CHILDREN` was available here.

### Controls

- **The new tests distinguish the versions.** With the reviewed code, `test_platforms.py`
  fails: without the list of children, 8 of the 25 tests in `test_persistence.py` and one in
  `test_safety.py` fail, and a descendant is left. In a private PID namespace, process 1
  confirmed with `waitid` that one survives the reviewed tests and none the corrected ones.
- **Harness, offline:** all 65 single-change mutations are detected and the baseline passed.
  They are the 46 from before and 19 for the new code, among them a start without ownership,
  a silent failure of the cleanup, a verdict from an unsupported system, and native tests
  that are always or never skipped.
- **Real server:** the 8 faults from before are detected again, and the control passed.

### Commands and results after R2

`supervision.py` changed, so both checks with the real server were repeated. The `bao` from
before was used after its digest, the archive's and both signatures were verified again.
All results are from `7377340006e7e60972ecefaddde3522d1001857e` (tree
`58aca2d559fdbd187fbc01ba3b71ca7a4bf0011e`), which includes `main` at
`cb6150211071073cf45ca97a96c8c52525a26399` with PR #91. Afterwards came only this record and
a merge of `main` at `49f148120f75c658b6328e2058d19b589a2e5f19` (PRs #94 and #95), which
changed `Makefile` and the CI workflow. The pull request names the final commit and the
checks repeated on it.

| Command | Result |
| --- | --- |
| `make test-openbao-example` | Passed: 15 + 39 + 7 + 23 + 3 tests, 0 skipped |
| `make qualify-openbao OPENBAO_BIN=...` | Passed: `ACTUAL_OPENBAO_QUALIFIED`, 6 tests, 0 skipped |
| `make qualify-openbao-persistent OPENBAO_BIN=...` | Passed: `ACTUAL_OPENBAO_PERSISTENCE_QUALIFIED`, 8 tests, 0 skipped |
| `alr -n exec -- make test-openbao-provisioning` | Passed: 15 + 39 + 7 + 23 + 3 + 2 tests, 0 skipped |
| `alr -n exec -- make test-data-access` | Passed: 7 tests |
| `alr -n exec -- make test-https` | Passed: native receipt checks and 7 tests |
| `make test-docs docs-guard` | Passed: 113 tests, no regressions |
| `make docs-check docs-inventory` | Passed |
| `alr -n exec -- make docs-coverage` | Passed: 0 gaps |
| `make docs-browser` | Passed in Chromium; no request left loopback |
| `git diff --check origin/main HEAD` | Passed |

## Fixture, witness and adoption (SECRETS-003-R3)

An independent review of `c0e8024ad27041fbd238034451b6a5a798d03d6e` confirmed the corrections
above, also on Debian 13 with Linux 6.18.64, whose kernel does not list children. It found
three more faults in the harness:

| Finding | Correction |
| --- | --- |
| P1: `test_platforms.py` copied the whole directory for its mandatory checks, with ignored and untracked files and the targets of symlinks | It copies the nine files that the checks read, by name. It never lists the directory. Each file is opened without following a symlink, and the opened file has to be a regular one |
| P2: the witness waited for the end of a pipe. A descendant that had inherited it held it open, and was gone when the witness looked | The output goes to memory. The witness waits for the command itself. Whatever it has to wait for afterwards counts as left |
| P2: only `PR_GET_CHILD_SUBREAPER` was asked. Where `PR_SET_CHILD_SUBREAPER` was refused, `supervise` ended with an exception and the witness did not start | `lacking` tries the setting and puts it back. The persistent check is `NOT RUN` and names the request. The witness runs the command all the same and answers "unknown", and the test is then reported as skipped, not as passed |

Two consequences in `supervision.py`: the parent's setting for orphans is afterwards what it
was before, not simply off, and the verdict is printed only after that has succeeded.

### Evidence

- **Unrelated files.** Beside the nine files lay an invented `.env`, `local.db`, untracked files,
  a backup of the release record, a private directory and symlinks to a file and a directory
  elsewhere. `inotify` reported no open of any of them, nor of the private and the linked
  directory, by any process, while a mandatory check ran from the copy. An open of each
  file is noticed as a control. A symlink, a directory, a FIFO or nothing in place of a
  named file is refused.
- **Descendants.** Each stand-in is alive when the command ends and ends by itself after a
  process handle has told it so. It holds the standard output, the error output, both or
  neither, and is a direct child or detached. All eight are noticed. The reviewed witness
  missed the six that hold an output, and 60 of 60 in a separate trial. It was a race: in
  another small trial it noticed them, because a process closes its files just before it
  ends. The new one does not depend on that. Only on a kernel without process handles does
  the stand-in wait for a fixed time, five seconds. `test_platforms.py` passed 8 times in a
  row beside the mutation runs.
- **Adoption.** Played in memory: the question refused, the change refused, both, and full
  support, each for a process that did and one that did not adopt orphans before; also a
  change without effect and one that cannot be undone. The setting is afterwards as before,
  unless the kernel refuses to undo it, which ends without a verdict. Nothing is started
  unless adoption works, and a failed cleanup afterwards is still reported.
- **The new tests distinguish the versions.** With the reviewed `supervision.py`, witness and
  copying put back, they fail for each of the three findings.
- **Harness, offline:** all 87 single-change mutations are detected and the baseline passed:
  the 65 from before, four of them applied to rewritten lines, and 22 for the new code.
- **Real server:** the 8 faults from before are detected again, and the control passed.

### Supported and unsupported systems after R3

`make test-openbao-example` and `unittest discover` ran as a whole on each system. All passed,
no descendant was left and no verdict was printed:

| System | Skipped by `make` | Skipped by discovery |
| --- | --- | --- |
| Everything present, Python 3.13 | 0 | 3 |
| No `/proc/self/task/*/children` | 11 | 14 |
| No names for file seals | 0 | 3 |
| None of the names for ownership and seals, both requests refused | 19 | 22 |
| `PR_SET_CHILD_SUBREAPER` refused, simulated in Python | 19 | 22 |
| `PR_SET_CHILD_SUBREAPER` refused by the kernel (seccomp) | 19 | 22 |
| `PR_GET_CHILD_SUBREAPER` refused by the kernel (seccomp) | 11 | 14 |
| Python 3.11 build without the seals of `fcntl` | 0 | 3 |
| Python 3.12 build without the seals of `fcntl` | 0 | 3 |

The skips of `make` are the 11 tests in `Supervision`, which use real processes. Where
`PR_SET_CHILD_SUBREAPER` is refused, 8 tests in `test_platforms.py` are added: 2 controls of
the witness, and 6 that passed except that nobody could tell whether a process was left.
Each skip names the missing capability. Discovery also skips the 3 tests of `systemd-creds`,
which run only in their isolated child. In every row the whole run was itself watched by a
witness that could adopt orphans.

### Commands and results after R3

`supervision.py` changed, so both checks with the real server were repeated, after the digests
and signatures of the `bao` from before were verified again. All results are from
`44183b15e6ac5675df40ab6beb05a939f1f851e2` (tree
`7fb9ebb1760c0cb619a3a705dd5a60d14628b42f`), which includes `main` at
`fff3625f7944a97808db6e622f084604b5a25d1b`. The commit after it changes only this
record. The checks that read it were repeated there; the pull request names that commit.

| Command | Result |
| --- | --- |
| `make test-openbao-example` | Passed: 15 + 42 + 12 + 23 + 3 tests, 0 skipped |
| `make qualify-openbao OPENBAO_BIN=...` | Passed: `ACTUAL_OPENBAO_QUALIFIED`, 6 tests, 0 skipped |
| `make qualify-openbao-persistent OPENBAO_BIN=...` | Passed: `ACTUAL_OPENBAO_PERSISTENCE_QUALIFIED`, 8 tests, 0 skipped |
| `alr -n exec -- make test-openbao-provisioning` | Passed: 15 + 42 + 12 + 23 + 3 + 2 tests, 0 skipped |
| `alr -n exec -- make test-data-access` | Passed: 7 tests |
| `alr -n exec -- make test-https` | Passed: native receipt checks and 7 tests |
| `make test-docs docs-guard` | Passed: 113 tests, no regressions |
| `make docs-check docs-inventory` | Passed |
| `alr -n exec -- make docs-coverage` | Passed: 0 gaps |
| `make docs-browser` | Passed in Chromium; no request left loopback |
| `git diff --check origin/main HEAD` | Passed |

## Commands and results before the review

Alire targets used `gnat_native=14.2.1` and `gprbuild=25.0.1`; the paths of both were
checked. GNATdoc 26.0.0 has the digest pinned in `toolchain.json`.

| Command | Result |
| --- | --- |
| `make qualify-openbao OPENBAO_BIN=...` | Passed: `ACTUAL_OPENBAO_QUALIFIED`, 6 tests |
| `make qualify-openbao-persistent OPENBAO_BIN=...` | Passed: `ACTUAL_OPENBAO_PERSISTENCE_QUALIFIED`, 8 tests, 52 s |
| `alr -n exec -- make test-openbao-provisioning` | Passed: 15 + 17 + 23 + 3 + 2 tests |
| `alr -n exec -- make test-data-access` | Passed: 7 tests |
| `alr -n exec -- make test-https` | Passed: native receipt checks and 7 tests |
| `make test-docs docs-guard` | Passed: 113 tests, no regressions |
| `make docs-check docs-inventory` | Passed: 158 specifications and 288 bodies classified |
| `alr -n exec -- make docs-coverage` | Passed: 0 gaps |
| `make docs-browser` | Passed in Chromium; no request left loopback |
| `git diff --check origin/main HEAD` | Passed |

No test was skipped. The results are from commit
`f47ba20b28f2ed1733c41d85d0ee2a76d78074ce` (tree
`25f26fe588a1ca8974ff853e9aeed56945ea9503`). The commit after it adds this record and
rewraps lines of the README; the pull request names it and the checks repeated on it.

No Ada interface, published guide or published source changed, so the documentation
site's evidence pins are unchanged. No workflow changed. CI runs the new offline tests
through the existing step and never runs OpenBao.

## Limitations

- **Not a disk.** Storage was a private `tmpfs`. Power loss, `fsync`, ZFS and its
  snapshots, and a full or failing storage disk were not tested.
- **Not TrueNAS**, and not the container image. The
  [dataset layout](../../deploy/examples/openbao/README.md#suggested-architecture-on-truenas)
  is a recommendation.
- One node and one release. Upgrades, auto-unseal, rekeying, scheduled backups and copies
  on another system were not tested. The harness held all shares; real holders were not.
- The restore ran in the same namespaces and with the same CA, not on another host.
- The search for leftovers covers descendants of the parent and names in the usual
  temporary directories. A process that another service starts on request, such as a
  systemd unit, is no descendant; the check asks no service for one. `tmpfs` pages can
  reach swap, which nothing here searches.
- The example still has no vault client for real use.
- The limitations of [SECRETS-002](SECRETS-002.md#limitations) still apply, except those
  about dev mode.
