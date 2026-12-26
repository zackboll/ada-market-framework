# SECRETS-004 — Qualify encrypted systemd delivery from a real OpenBao

**Status: `ACTUAL_OPENBAO_SYSTEMD_QUALIFIED` for OpenBao 2.7.4 in a disposable Debian 13
virtual machine, with invented data.** A real OpenBao supplied the pair, the real
`systemd-creds` sealed it, and systemd delivered it to the existing Ada collector through
the unmodified unit. Nothing was deployed. No TrueNAS system, existing vault, credential,
installed service, provider or broker was contacted. How to run it is in the
[example's README](../../deploy/examples/openbao/README.md#optional-check-of-the-whole-delivery).

## Independent review corrections (SECRETS-004-R1)

The first independent ChatGPT review covered `849b1fc0e5209bfab10fc7b6e6b8f030029624b6`,
tree `1594438181a644f7a91a93cf70c530b717db09ea`. **The earlier evidence below is
historical and superseded.** Before editing, a separate synthetic replay on that exact
checkout passed the unmodified eleven checks and reproduced all six findings. Fixtures,
mutation copies, logs and evidence stay outside Git. No installed service was used.

### Findings, reproductions and regression controls

1. **Source isolation (P1).** A symlinked `build/bin` packaged external fixture files;
   inotify also saw an unrelated untracked workflow symlink target opened. The launcher
   now pins each directory and the final object with `O_PATH | O_NOFOLLOW`, requires
   directories along the way and a regular file at the end, and reads through the pinned
   descriptor. The same explicit payload list is used. Both workflow directory walks
   were replaced by a common test of regular YAML blobs in Git's index. Inotify confirmed
   no opens of unrelated files or link targets. Controls include symlinks at two directory
   levels and the leaf, FIFO, directory and missing files, plus an indexed workflow that
   must fail. This trusts the build and repository; it does not defend against hard links or
   a hostile local user who controls them.
2. **State continuity (P1).** Deleting or altering the first archive or dropping a fresh
   ledger entry from every snapshot starting at rotation or rollback passed all eleven
   checks in each of six cases. Each now fails at the corresponding boundary. Rotation
   starts from encrypted collection; rollback starts from the sealed restart. Collection
   adds a new run, never overwrites an old one, and permits only the expired ledger prefix
   to disappear at reservation (60,001 ms). Cleanup must match the final collection.
   Across reboot the old state must survive the early refusal; only after the window
   can a new ledger start under the second boot ID.
3. **Every start (P1).** Stand-in collectors at rotation, rollback and recovery each
   started once and were inspected zero times; plaintext at just that start passed all
   eleven checks. `start()` now returns its own observation before client operations.
   The host checks the program and unit digests, both encrypted directives, no plain
   loads, exact drop-ins, sandbox, access and environment names. The guest also checks
   environment contents for known values and tokens without reporting them. The new
   single-restart fixtures fail only the affected scenario.
4. **HTTP pair (P2).** A request with version 2 followed by version 1 passed when 1 was
   expected. The observer now rejects ambiguous framing, malformed fields, missing or
   repeated credentials before returning digests. Names are case-insensitive. Both
   duplicate orders, identical and case-varied repeats, missing fields, folded and empty
   fields fail without echoing values. Valid case variants pass; mixed versions fail the
   host's pair comparison.
5. **Complete evidence (P2).** A blank second boot with matching ledger, two null host
   key digests, a successful exit and `ok=true` on a refusal, and a lone failure report
   all passed. The host now requires canonical kernel UUIDs, SHA-256 host-key continuity,
   matching ledger identities and consistent client results. The deliberate failure needs
   exactly startup, verified initial provisioning and the requested failure in order on
   one boot. Missing, repeated, reordered, malformed and contradictory fixtures fail.
6. **Deadline and ownership (P2).** All 13 reports passed after simulated expiry, a refused
   payload leaked one memfd, and an unrelated file broke both cleanup checks. The host now
   checks the absolute monotonic deadline before receiving, before yielding buffered lines
   and through exit. Normal exit gets at most 30 s within the deadline; forced cleanup has
   a separate 30 s reap bound. Failed packing, sealing, partial initialization and channel
   setup release their descriptors. Tests compare descriptor sets, accept unrelated files
   and reject a retained duplicate of the disk by device and inode.

### R1 qualification and evidence

Qualified implementation `e2d55b4b2fae7382af26b55247ed1818de745a05`, tree
`afed1ece15161a457f9126a2e937d7ba5073c9f8`. As `qualification.sealed` is shared, all three
real gates ran again with the same verified OpenBao binary and Debian image. No prior
verdict substitutes for R1. The implementation and Git status were unchanged during the
bounded run. Timings overlap because independent checks ran concurrently.

| Mandatory verdict | Pass / skip | Wall seconds |
| --- | --- | ---: |
| `ACTUAL_OPENBAO_QUALIFIED` | 6 / 0 | 1.84 |
| `ACTUAL_OPENBAO_PERSISTENCE_QUALIFIED` | 8 / 0 | 62.09 |
| `ACTUAL_OPENBAO_SYSTEMD_QUALIFIED` | 11 / 0 | 204.78 |

The eleven guest tests took 158.870 s. All 21 payload file hashes matched. Boot IDs
`be13b9fa-abe8-4f4d-81c7-8ea39886b828` and `9bc4b471-b42a-4f5b-b71c-847a90b945cf`
were distinct; the second startup reported 3.46 s uptime. This run used Debian 13.8,
systemd 257.13, QEMU/KVM, OVMF and a disk-backed anonymous qcow2 overlay on ext4.
The first seven scenarios
(initial provisioning, encrypted collection, rotation, outages and sealed restarts, rollback,
17 refused refreshes and seven interrupted provisioning points) passed. Reboot, audit and
isolation, failed guest and disposable storage checks also passed. Both encrypted loads and
no plaintext were required at every start. After reboot the first request was refused with
no effect, then version 2 collected before unsealing (health 503, 503, 200), followed by
refresh and collection of version 8. The production binary reported ready; collections
still used only the loopback build. The guest configuration and limitations below apply.

### R1 controls and cleanup

The unmodified guest and the staging-overlap control passed. All nine original real faults
were rejected again. Plaintext failed at seven observations; the two leak cases and the
private read failed the corresponding journal, file and access checks. Live publication
returned `done` instead of `service_running`; later generation mismatches were secondary.
Deleting the ledger changed reboot state. Poweroff omitted the second boot. For replacement,
the rotation assertion on the partial report proved version 1 was missing; an incomplete
run alone did not count. The no-wait check named `.work/reply`; secondary state changes
at rotation and early refusal were not credited. Three additional guests loaded an extra
plaintext file **only** at rotation, rollback or interrupted provisioning. Each failed
only its targeted plaintext assertion.
All fourteen control machines exited zero, were reaped and released their sockets, disk
links, descriptors and temporary copies. The mandatory complete, deliberately failed,
killed and abandoned guests left no child or writable disk.

### R1 command and mutation accounting

The bounded campaign took 465.28 s. Its original marker remains **`CAMPAIGN_FAILED`**:
13 commands passed, but the mutation driver exited 1. Of 83 edits (59 prior controls
adapted to R1, including the corrected KVM edit, plus 24 new ones), 80 had clean assertion
failures. Edits 43, 60 and 61 also triggered follow-on errors when a failed assertion
prevented restoring the symlink fixture. Each was replayed in isolation: unchanged copy
passed, mutant failed exactly the path refusal or descriptor-count assertion. Restoring
the fixture in `finally` and closing an unexpectedly accepted payload also let the affected
class run without those secondary errors. No guest or server code changed after qualification.

Final attribution: **79 ordinary assertions, four explicit deadline checks** (adapter timer,
buffered input, exit overrun and wait budget), zero inconclusive or surviving mutations.
No runner timeout or incidental exception counted. Mutation counts are for test sensitivity,
not additional real-server scenarios.

The command list below remains applicable. Both OpenBao offline targets passed: safety 16,
persistence harness 42, platforms 12, mock 23, guest harness 43, isolated `systemd-creds` 3,
plus 2 loopback Ada checks for provisioning. Data access and HTTPS each passed 7. Documentation
tests (113), guard, site, inventory, coverage (zero gaps), browser (77 guides) and diff checks
passed. The guard flags the original Makefile change for review. The test-only fixture
cleanup and this record are the only edits after the qualified revision. No production unit,
policy, protocol, service, provider or published documentation pin changed.

**Awaiting independent ChatGPT technical re-review.** This remains synthetic, single-host,
orderly guest reboot evidence, not physical power-loss, ZFS, TrueNAS or production approval.

## Baseline (pre-R1 history)

`origin/main` at `1a7236cfe2b2a7c63af048ccdf6edf5eccb861f8` (merge of PR #88), in an
isolated worktree on `feature/secrets-004-openbao-systemd`.

The first campaign ran `6536b8f4c81069e31f3600da62ee67f99e6c60f7`, tree
`ccab901fc82e1bbae1f00fda1b254ee189f041f6`. It finished in 9 min 42 s with one pass
marker, clean before and after, and status 0 for all twelve commands. The guest gate took
237.3 s (179.617 s for the eleven tests). The separate fault controls exposed a timing
assumption, so this is **not** the last guest result.

The **pre-R1 guest implementation** was `3beb64d2fa08d3dc162a83883c7e5801fb26e352`,
tree `224a3a02ec98a82376386bacbf193f1e84024342`. The correction changes only guest
observations, their interpretation, offline tests and the README. The dev and persistence
checks, all their inputs and the collector are unchanged. Their original results apply.

The release is the one that [SECRETS-002](SECRETS-002.md#verified-release) recorded. It was
downloaded again with the README's steps: both `gpg` signatures were good and made by the
recorded key, the archive matched `checksums.txt`, and `bao` has the recorded digest
`5c89a3f9548bcde54f33f2c55b7eb378814d100c63a7ce8f332ba9330f9ec04a`. The Sigstore bundles were not checked.

The earlier `test_systemd.py` loads plaintext credentials for its collection. That test
is unchanged and is not part of this evidence.

## What was built

| File | Purpose |
| --- | --- |
| `disposable.py` | The guard. Checks the firmware nonce, disk serial, OS, PID 1, mounts, interfaces and installation before running |
| `machine.py`, `guest-image.json` | The host's side: disks, files, start and end of the virtual machine; the recorded image |
| `guest.py` | In the guest: administrator, clients, loopback provider and the scenarios. Reports, but does not judge |
| `adapter.py` | In the guest: the provisioning identity as its own process, with a bounded TLS client |
| `evidence.py` | On the host: what the reports have to show |
| `integration_systemd.py` | The check: eleven required tests, two interrupted runs, the verdict |
| `test_guest.py`, `guest_double.py` | Offline regressions with invented reports; run in CI through `test-openbao-example` |

`provisioning.py`, `supervision.py`, the policy, the unit, the worker, the protocol and the
provider code are unchanged. `qualification.py` only passes one more variable to its child.

### Trust boundaries

| Identity in the guest | Has | Not supplied |
| --- | --- | --- |
| Administrator (root) | Root token, shares, CA key, in a directory of its own | |
| Provisioning process (root, for the host key) | CA certificate, RoleID, one wrapped SecretID that works once | Root token, shares |
| OpenBao (`openbao`) | Its storage, TLS key and audit log | |
| Collector (`marketdata`) | Two delivered files | Vault address, token, SecretID, share |
| Client (`mddev`), outsider (`mdoutside`) | The socket; nothing | Any private file, the delivered copy |

The administrator's directory shares the vault's virtual disk to survive reboot. These are
separate roles, not a boundary between root processes. A real deployment must keep shares
and administrative material off this disk.

## Environment

| Item | Value |
| --- | --- |
| Host | Debian 13, Linux 6.12.122+deb13-amd64, x86-64, KVM, unprivileged user |
| Virtual machine | QEMU 10.0.13 (Debian 1:10.0.13+ds-0+deb13u1), OVMF 2025.02-8+deb13u1, 4 CPUs, 4 GiB, no network device |
| Image | `debian-13-nocloud-amd64-20261217-2695.qcow2`, SHA-256 `f0f0feb398f6af34a3e14396a4a81b89c3a2de2561ad3cb7df01d824529efe5f`, SHA-512 as published by Debian |
| Guest | Debian 13.8, Linux 6.12.122+deb13-amd64, systemd 257.13-1~deb13u1, Python 3.13.5, OpenSSL 3.5.10 |
| Guest file system | ext4 on `/dev/vda1`, `rw,relatime,discard,errors=remount-ro`, no swap |
| Virtual disk | virtio-blk, qcow2 overlay on the image, QEMU's default cache mode (`write back` in the guest) |
| Host file system of the overlay | ext4, `/var/tmp`, a file without a name |
| Toolchain | Alire 2.1.1, `gnat_native=14.2.1`, `gprbuild=25.0.1` |

The unprivileged launcher runs in private namespaces. It checks a sealed in-memory copy
of the base and supplies only allowlisted regular files on a separate read-only disk.
The 3 GiB virtual root disk uses a qcow2 overlay opened with `O_TMPFILE`. It survives the
guest reboot, not the end of the machine. No network device, shared directory or host
service is used. Both the provider and the TLS 1.3 Raft server listen on guest loopback.
The server runs from a second verified sealed copy under `openbao`, with file audit and
three-of-five Shamir unsealing. The provisioner uses a one-use wrapped SecretID, AppRole
and the existing read-only policy for one version of the KV v2 pair.

The image comes over HTTPS with checksums that are not signed. With SeaBIOS its boot loader
resets in a loop here, so the machine uses UEFI.

**Dependencies.** No new runtime or build dependency. The optional check runs QEMU (mainly
GPL-2.0) and OVMF (mainly BSD-2-Clause-Patent) as separate programs from the host's packages,
and boots Debian's image. OpenBao (MPL-2.0) is a separate executable. No binary, image,
log, key or downloaded dependency is distributed here. New framework code is Apache-2.0.

## Results (pre-R1)

| Mandatory check | Outcome | Command time |
| --- | --- | ---: |
| `ACTUAL_OPENBAO_QUALIFIED` | 6 passed, 0 skipped | 2.2 s |
| `ACTUAL_OPENBAO_PERSISTENCE_QUALIFIED` | 8 passed, 0 skipped | 65.1 s |
| `ACTUAL_OPENBAO_SYSTEMD_QUALIFIED` | 11 passed, 0 skipped | 182.3 s |

The guest time includes two supervised interruption rehearsals. The eleven tests took
144.243 s, including startups and shutdowns. The nine timings below are for the individual
lifecycle steps, not for the whole machines. The other two tests have no separate timings.

| Scenario | Result | Guest seconds |
| --- | --- | ---: |
| Initial provisioning | Pass: fresh host key, private generation 1, production unit ready without a provider request | 4.39 |
| Encrypted collection | Pass: one loopback request, both headers match version 1, one observation and complete archive | 0.42 |
| Rotation | Pass: refuse publish and rollback while running; stopped refresh gives 2, preserves 1 | 1.58 |
| Outage and sealed restart | Pass: refused refresh, collect version 2 before and after collector restart in both states | 3.3 |
| Rollback | Pass: stopped exchange restores 1, keeps 2, ledger and archives preserved | 0.59 |
| Rejected refreshes | Pass: all 17 expected outcomes, no generation changed and collector ready | 11.84 |
| Interrupted provisioning | Pass: SIGKILL at all seven boundaries, complete live pair, recovery and collection with 2 | 4.27 |
| Guest reboot | Pass: old ledger enforced; collect 2 while sealed; after unseal refresh and collect 8 | 60.89 |
| Audit, isolation and cleanup | Pass: access refusals, logs of both boots, audit and file checks, services stopped | 7.72 |
| Failed guest | Pass: deliberate failure reported, not accepted; guest exited and storage released | — |
| Disposable storage | Pass: no disk links, retained descriptors or live machine | — |

The 17 cases cover zero and negative versions, missing, deleted and destroyed versions,
a spent wrapper, unknown role, wrong CA, missing, extra and invalid fields, failed encryption,
damaged and substituted ciphertext, competing operations, an unavailable and a silent server.
The interruption points are recovery, before staging, after each encrypted file, validation,
before and after publication. After exchange but before retirement, the replaced generation
is in staging. Recovery moves it to the rollback slot.

### Delivery and reboot evidence

- The unit digest is `9b58d2d88eef98159c42dbccff0d5d9b0e9175b66113d33ed655897bc5a65f28`.
  The check verified the installed file and running executable, sandbox and D-Bus properties:
  empty `LoadCredential` and exactly `alpaca-key` and `alpaca-secret` via
  `LoadCredentialEncrypted` from `/etc/marketdata/credentials/*.cred`. The host-key sealer
  decrypted and checked both files. A client could not read the delivered key even in the
  service mount namespace. The host compared digests of both headers received by the loopback peer.
- Kernel boot IDs: `3b2618fe-b065-40c3-b950-ef9d07c63c24` then `83053430-8a24-44dc-a03f-8c6cb417abe7`.
  The second start reported 3.33 s of uptime. The host compared the host key digest, generations,
  archives, attempts ledger and vault fingerprint across boots. No new pair was needed.
- OpenBao health was 503 after boot and still 503 after collection, then 200 after explicit
  unseal. The production executable reported ready. The loopback build got `rate_limited`
  before 60 s with no request or state change, then collected version 2 after uptime exceeded
  63 s. These checks are enforced by `guest_reboot` in the guest and host validator; the
  summary log records the boot IDs and test outcome, not a dump of the guest reports.

## Negative controls (pre-R1)

### Independent real-guest controls

The original unmodified control passed. The first run also reported archive failures in the
journal and permissions cases. The service publishes the directory, sends its answer and
**then** removes `archives/.work` (`Complete` in `market-data_access-service.adb`). A snapshot
taken at the reply could include a temporary file. The guest now waits up to 20 s for the
stage to disappear; it does not ignore that directory. Neither spurious archive failure
recurred. A deterministic offline test both exposes `.work/reply` without the wait and
rejects a stage that never disappears.

In the second run, disabling the wait triggered **only a ledger failure**. Deleting the
ledger at reboot also produced an earlier ledger error. Neither error counts as detection.
The original reports lack timestamps, so the precise cause of those two errors cannot be
recovered. Independently, the old validator always expected one more entry, but `Rate.Reserve`
prunes stamps at 60,001 ms. The new validator bounds the possible reservation time with
monotonic milliseconds, requires the surviving suffix unchanged and one fresh stamp, and
checks the boot and count. An offline case exercises both sides of the expiry boundary.

Every full guest uses this collection check. The controls therefore ran again from the
qualified Git sources, with one fault per disposable copy. The no-wait case and a paired
control additionally recreate a transient `.work/reply` after the first reply, without
changing the Ada service. This tests the ordering deterministically rather than hoping for
a scheduling accident. The separate unmodified control has no such injection.

| Fault | Required observation | Actual detection | Other effects | Cleanup |
| --- | --- | --- | --- | --- |
| None | Accept | Accepted, encrypted only, health 503 → 503 → 200 | None | Clean |
| Add plaintext `LoadCredential` | Reject plaintext | Yes, effective load properties | Same check in four scenarios | Clean |
| Write a value to the journal | Reject log leak | Yes, journal check | None | Clean |
| Write root token to an extra file | Reject extra location | Yes, token file list | None | Clean |
| Open administrator state to readers | Deny private reads | Yes, private file readable | None | Clean |
| Bypass stopped check | Refuse running publication | Yes, `done` instead of `service_running` | Later generation mismatches | Clean |
| Delete live then rename instead of exchanging | Detect lost rollback generation | Yes, rotation report missing previous version 1 | Guest later failed on a missing private path | Clean |
| Remove ledger on second boot | Detect changed durable state | Yes, reboot changed `kept` | None | Clean |
| Snapshot without waiting | Detect staging in archives | Yes, `.work/reply` | Also changed the snapshot on the limited request after reboot; not credited | Clean |
| Power off instead of rebooting | Require second boot | Yes, sequence stopped at `rebooting` | None | Clean |
| Same staging overlap with wait | Accept | Accepted | None | Clean |

For the non-atomic replacement, the top-level failure alone was insufficient. Applying the
unchanged rotation assertion to the already received report independently showed the missing
previous generation. This is evidence of lost rollback state, not a measurement of the gap
between filesystem operations. No unrelated failure, launch failure or timeout earned credit.
Clean means QEMU exited zero and was reaped, disk link count zero, no held descriptors or
open report socket, the namespaced child exited zero and its temporary copy was removed.

### Offline mutation audit

The old runner printed only an aggregate. It treated any nonzero status and even a 100 s
external timeout as detection. That total is **not** evidence. The replay used separate Git
copies, the relevant test class or focused probe for each edit and a record of its exit,
assertion and duration. The optimized guard probe ran with a simulated refusal under `-O`;
it did not run an unguarded installer. The numbers below are one-based in injection order.

| Classification | Original 59 edits | With a valid KVM edit instead |
| --- | ---: | ---: |
| Intended non-timeout checks | 57 | 58 |
| Explicit deadline check | 1 | 1 |
| Inconclusive (malformed injection) | 1 | 0 |
| Survived | 0 | 0 |

- **49, timer disabled:** reproduced on the old test. A stack capture showed the peer waiting
  for EOF and the client waiting for an HTTP status. The old external timeout proves nothing.
  With a 200 ms operation limit the peer now has an independent 2 s backstop. If it fires,
  even a subsequent `ConnectionError` fails the test: “the operation deadline did not close
  the socket”. The timer mutation hit that assertion, not the runner's timeout.
- **45, missing KVM check:** the original edit also flattened a tuple. It raised `TypeError`
  before checking access. Not credited. Removing only the KVM requirement while preserving
  the tuple failed `test_missing_prerequisites`: expected `/dev/kvm`, got an empty list.
- **51, missing guard before connect:** a mock initially caused an incidental `TypeError`.
  A direct assertion at the intercepted connection now reports “connect before guard”.
  The unmodified adapter refuses before the call. No connection was made.
- The other checks exercise the disposable guard, report completeness, boot and release
  identity, pairing, sandbox, archives, ledger, interruption, refusal categories, leak checks,
  machine isolation, client limits, trust, stopped-state checks and the verdict. A few
  deliberately check **which** refusal fired: a later refusal is not a substitute.

## Cleanup

- The complete run, a run that fails midway, one that is killed and one that is abandoned
  each left no process and no file, as confirmed by the parent.
- The overlay never had a name, and no process has it open afterwards.
- In the guest, the search of regular files on the root filesystem, `/run` and `/tmp` found values only in the control
  file that shows that the search works. Tokens, shares and keys were only in the
  administrator's directory and in the server's own key file.
- No matching leak was detected in the two-boot journal, audit log, reports or console.

## Readiness

| Stage | State |
| --- | --- |
| Offline provisioning proof | Done, in CI ([SECRETS-001](SECRETS-001.md)) |
| Actual OpenBao, dev mode | Qualified ([SECRETS-002](SECRETS-002.md)) |
| Actual persistent OpenBao | Qualified, in memory ([SECRETS-003](SECRETS-003.md)) |
| Actual encrypted systemd delivery | **Qualified here** |
| Disk-backed guest reboot | **Qualified here**, orderly reboot, ext4 on a virtual disk |
| TrueNAS deployment | **Not started** |
| Production credential migration | **Not started, not authorized** |

## Next task

For a separately authorized TrueNAS preparation task, evaluate a **dedicated Debian VM first**, and adopt the official container image
only after the same checks have passed with it. The VM differs least from what was tested
here. The [README](../../deploy/examples/openbao/README.md#suggested-architecture-on-truenas)
compares both and lists what remains to be tested. This is a recommendation, not a result.

## Commands and results (pre-R1)

Run from the repository root. Follow the [release verification](../../deploy/examples/openbao/README.md#optional-check-against-a-disposable-openbao)
and [image verification](../../deploy/examples/openbao/README.md#running-it) instructions.
Keep the verified executable for all three invocations. Use absolute paths for `OPENBAO_BIN`
and `GUEST_IMAGE`. `test-openbao-provisioning` builds the three Ada programs. Do not run
the guest scripts on a host or on an installed service.

| Command | Result |
| --- | --- |
| `make test-openbao-example` | Pass; safety, persistence harness, platforms, mock, guest harness and isolated `systemd-creds` |
| `alr -n exec -- make test-openbao-provisioning` | Pass; includes the above and two Ada service checks |
| `alr -n exec -- make test-data-access` | 7 passed |
| `alr -n exec -- make test-https` | 7 passed |
| `make test-docs docs-guard` | 113 passed, no regressions; Makefile flagged for review |
| `make docs-check docs-inventory` | Site built; 162 specifications and 294 bodies classified |
| `alr -n exec -- make docs-coverage` | Zero gaps; existing GNATdoc warning categories remain |
| `make docs-browser` | Chromium verified sources and 77 guides on loopback |
| `git diff --check origin/main HEAD` | Clean |
| `make qualify-openbao OPENBAO_BIN=…` | Dev mode verdict above |
| `make qualify-openbao-persistent OPENBAO_BIN=…` | Persistence verdict above; 25,625-byte snapshot, recovery in 8.88 s in memory |
| `make qualify-openbao-systemd OPENBAO_BIN=… GUEST_IMAGE=…` | Guest verdict above |

The first campaign ran 31 offline guest tests. The correction adds two, covering the staging
race and ledger expiration. Subsequent edits only clarify the README, make the offline
connection mock fail explicitly and add this task record. None is a guest payload or changes
a real qualification. The pull request records final checks and integration trees.

No Ada interface, published guide or published source changed, so the documentation site's
evidence pins are unchanged. No workflow changed. CI runs the new offline tests through the
existing step and never starts a virtual machine or OpenBao.

## Limitations

- **An orderly reboot only.** Power loss, a crash of the guest's kernel, a full or failing disk,
  ZFS and TrueNAS were not tested. Killing the provisioning process is not a disk crash.
- **The production executable never collected.** The collections used the test executable, whose
  only difference is the loopback destination. Whether a provider accepts a pair was not tested.
- One image, kernel, systemd and OpenBao release, on one host. Only KVM; software emulation is
  refused. Host-key sealing only, not a TPM.
- `adapter.py` is not a client for real use. The administrator's steps ran over HTTPS, not with
  the README's `bao` commands.
- One harness held every role and all shares. The guest's clock came from the host.
- The host may swap the guest's memory, and the freed blocks of the overlay are not
  overwritten. All values are invented, and every token, share and key died with the guest.
- The leak search knows text, hex and Base64 forms of the invented values, and literal
  known tokens in guest files and logs. The host also checks reports and console for value,
  token and key patterns. This does not exclude other encodings, memory or deleted files.
- The limitations of [SECRETS-003](SECRETS-003.md#limitations) about upgrades, auto-unseal and
  restores on another host still apply.
