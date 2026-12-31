# SECRETS-005 — Prepare an OpenBao VM for TrueNAS and qualify network isolation

**Status: `ACTUAL_OPENBAO_NETWORK_QUALIFIED` for OpenBao 2.7.4 and these files, on isolated networks inside one
disposable Debian 13 guest, with invented data.** Independent manual ChatGPT technical review is pending.

Nothing was deployed. No TrueNAS system, existing vault, credential, installed service, provider or
physical network was contacted. The deliverables are the [operator guide](../../deploy/examples/openbao/truenas-vm/README.md),
its [worksheet](../../deploy/examples/openbao/truenas-vm/WORKSHEET.md) and files, and the
[network check](../../deploy/examples/openbao/README.md#optional-check-of-the-network-isolation).

## Baseline

`origin/main` at `3ce0d890567e7a90e93ced6fe7231a97b88a050f`, tree
`6a55484e19cdd272d0c765d1832d6dbca53e33e8` (merge of PR #98), in a new worktree on
`feature/secrets-005-truenas-openbao-preparation`.

## Decision

**A dedicated Debian 13 VM with one OpenBao node, four zvols, a fixed private IPv4 address and
unsealing by hand.** It differs least from what SECRETS-004 tested, has its own kernel and firewall,
and needs no change to the NAS's own network. For a single collector, systemd-only provisioning
remains the simpler and recommended choice; central storage stays optional.

| Question | Decision | Reason |
| --- | --- | --- |
| Size | 2 vCPU, 2 GiB fixed; at least 1 and 1 GiB | Estimate, well above the [measured use](#resource-use) |
| Disks | System, Raft, audit and snapshots separately | A full audit log or a restored system disk leaves the vault alone; an empty disk is noticed |
| Sync writes | *Standard*, never *Disabled* | Raft relies on completed writes |
| Network | Listener on one IPv4 address, cluster port on loopback, default-deny nftables in both directions, no IPv6 | One node has no peer. Nobody but administrators and the provisioning host needs it |
| Bridge | Not needed | The VM and the NAS do not have to reach each other |
| Audit | A file on the audit disk, and syslog to the journal on the system disk | Different disks and mechanisms, but one VM and one pool, so not independent of the NAS |
| Unsealing | Shamir, three of five, by people | A key on the same NAS would open copies of its disks |
| Root token | Revoked after setup. A named administrator replaces it | Since OpenBao 2.6 a new root token or new shares need a login **and** three shares |
| Release | 2.7.4 stays | Latest upstream; no published advisory lists it as affected on 2026-12-29 |

## What was built

| File | Purpose |
| --- | --- |
| `truenas-vm/README.md`, `WORKSHEET.md` | Operator guide; decisions and share custody |
| `truenas-vm/site.conf.example`, `prepare.py` | Site values; renders and checks the files, installs nothing |
| `truenas-vm/files/` | `server.hcl`, `openbao.service`, accounts, mounts, `nftables.conf`, rotation, start check, snapshot job, certificate check |
| `truenas-vm/policies/` | Named administrator, writer, snapshot job. The provisioner's policy is unchanged |
| `network_guest.py` | In the guest: networks, installation by the guide, scenarios. Reports, but does not judge |
| `network_evidence.py`, `integration_network.py` | On the host: what the reports have to show; the check and its faults |
| `guest-packages.json` | Five recorded Debian packages for the guest |
| `test_truenas_vm.py`, `test_network.py`, `network_double.py` | Offline regressions, in CI through `test-openbao-provisioning` |

**Changed:** `machine.py` and `disposable.py` can start a second named script with more files and empty
disks, `guest.py` can search more file systems, and `qualification.py` has another comment. The guard's
conditions are unchanged: a guest with any network device is still refused. As these files are shared,
all three earlier qualifications ran again.

### Failing safely

`prepare.py` writes nothing until every value is filled in and the result matches the design. It decides
about packets as the rules would and refuses a rule or setting that it does not know. `bao operator
validate-config` cannot do this: 2.7.4 accepted a remaining placeholder, `tls99`, no certificate and no
audit device. On the VM, `openbao.service` needs its firewall and both mount points, and a start check
refuses a placeholder, a foreign or emptied disk, a key that others can read, and a certificate that is
expired or has another name, key or CA.

## Environment

Host, machine, image and toolchain are those of [SECRETS-004](SECRETS-004.md#environment). In addition:

| Item | Value |
| --- | --- |
| OpenBao | 2.7.4, SHA-256 `5c89a3f9548bcde54f33f2c55b7eb378814d100c63a7ce8f332ba9330f9ec04a`, the copy verified for SECRETS-004 |
| Packages | nftables and libnftables1 1.1.3-1, libjansson4 2.14-2+b3, libedit2 3.1-20250104-1, logrotate 3.22.0-1 |
| Their origin | Digests from the `Packages` index of Debian 13.8, whose digest is in an `InRelease` file with three good signatures by Debian's archive and release keys (`gpgv`) |
| Data disks | Three empty virtio disks of 256, 64 and 64 MiB, files without a name on the host's ext4 |

No runtime or build dependency was added. nftables and logrotate (GPL-2) are installed in the guest from
Debian's packages and are not distributed here.

## Sources

Read on 2026-12-29. OpenBao's pages were those for 2.7.x.

- OpenBao: [configuration](https://openbao.org/docs/configuration/), [Raft](https://openbao.org/docs/configuration/storage/raft/),
  [TCP listener](https://openbao.org/docs/configuration/listener/tcp/), [declarative audit](https://openbao.org/docs/configuration/audit/),
  [audit devices](https://openbao.org/docs/audit/), [seal](https://openbao.org/docs/concepts/seal/),
  [operator raft](https://openbao.org/docs/commands/operator/raft/), [generate-root](https://openbao.org/docs/commands/operator/generate-root/),
  [releases](https://github.com/openbao/openbao/releases), [advisories](https://github.com/openbao/openbao/security/advisories)
- TrueNAS 25.10: [virtual machines](https://www.truenas.com/docs/scale/25.10/scaletutorials/virtualmachines/),
  [screens](https://www.truenas.com/docs/scale/25.10/scaleuireference/virtualmachinesscreens/),
  [bridge](https://www.truenas.com/docs/scale/25.10/scaletutorials/network/containernasbridge/);
  [27](https://www.truenas.com/docs/scale/27/virtualmachines/managingvms/); [software status](https://www.truenas.com/docs/software-status/)
- Debian 13: [image verification](https://www.debian.org/CD/verify),
  [systemd.unit](https://manpages.debian.org/trixie/systemd/systemd.unit.5.en.html) 257.13, [nft](https://manpages.debian.org/trixie/nftables/nft.8.en.html) 1.1.3

## Results

Campaign on `0734e34fe3fb89dbfd551895074eb8e05945bf12`, tree `4afcb5cea90234760bcc29f91b92f281f6c59981`, with `origin/main` at `3ce0d890567e`. All 14 commands passed in
275 s, several at a time; the commit and worktree were unchanged. Exactly one marker, `CAMPAIGN_PASSED`.

| Mandatory verdict | Pass / skip | Wall seconds |
| --- | --- | ---: |
| `ACTUAL_OPENBAO_QUALIFIED` | 6 / 0 | 1.8 |
| `ACTUAL_OPENBAO_PERSISTENCE_QUALIFIED` | 8 / 0 | 63.6 |
| `ACTUAL_OPENBAO_SYSTEMD_QUALIFIED` | 11 / 0 | 182.3 |
| **`ACTUAL_OPENBAO_NETWORK_QUALIFIED`** | 18 / 0 | 275.1 |

### Network check, complete run

| Scenario | What passed | Guest seconds |
| --- | --- | ---: |
| `installation` | Rendered files installed as the guide says; owners, modes, digests and four real syntax checks | 3.5 |
| `refused_starts` | Server stays down without the audit mount, with a foreign disk, a placeholder or a readable key | 0.9 |
| `startup` | New Raft storage, one initialization, three shares; effective sandbox, listeners and both audit destinations | 3.0 |
| `trust` | TLS 1.3 accepted; other CA, other name, bare address, another server identity, TLS 1.2 and plain HTTP refused; renewal without unsealing | 0.6 |
| `provisioning` | Writer cannot read; provisioner reads exactly versions 1 and 2 with one-use credentials; 11 other operations refused | 1.5 |
| `effective_firewall` | Rules in the kernel equal the file and mean the design; a reload keeps the server | 0.1 |
| `network_denials` | Eight connections: succeed without the rules, dropped and counted by the intended rule with them | 19.8 |
| `sealed_restart` | Emptied storage refused; sealed after the restart; same records and settings after three different shares | 2.3 |
| `audit` | API cannot add a destination; values hashed; rotation; a full audit disk leaves the journal recording | 1.4 |
| `snapshot_and_restore` | Three jobs, two kept, a failed one deletes nothing; restore in a namespace of its own needs the original shares | 18.4 |
| `guest_reboot` | Sealed, disks mounted, records kept; root token revoked; the named administrator makes and revokes another with three shares, and new shares | 6.0 |
| `leaks_and_cleanup` | No value or token outside the expected files; nothing left | 9.4 |

Boot IDs `6c72381f-af92-41d9-a893-e961e25505eb` and `463ab942-3fd9-4d90-9821-49b8505ff977`. The other two of the eighteen tests are a guest that
fails on request and the release of all disks.

### Firewall evidence

Each row was tried twice against the same listeners. Right before and after each denial the authorized client
connected to port 8200, and no counter grew while nobody connected.

| Client | To | Without rules | With rules | Packets counted by |
| --- | --- | --- | --- | --- |
| unauthorized | IPv4 port 8200 | connected | no answer | `denied_api` (2) |
| unauthorized | IPv4 port 8201 | connected | no answer | `denied_cluster` (2) |
| authorized | IPv4 port 8201 | connected | no answer | `denied_cluster` (2) |
| unauthorized | IPv4 port 22 | connected | no answer | `denied_other` (2) |
| authorized | IPv6 port 8200 | connected | no answer | `denied_ipv6` (2) |
| unauthorized | IPv6 port 8200 | connected | no answer | `denied_ipv6` (2) |
| authorized | IPv6 port 8201 | connected | no answer | `denied_ipv6` (2) |
| unauthorized | IPv6 port 8201 | connected | no answer | `denied_ipv6` (2) |

### Fault controls

One fault in one guest each, in otherwise unchanged files. All scenarios before it passed.

| Fault | Detected as |
| --- | --- |
| Firewall admits everyone to port 8200 | network: unauthorized to 198.51.100.10 port 8200: connected instead of no answer |
| Certificate for another name | the server did not start: openbao-check-certificate: certificate identity: not issued for vault.openbao.test; openbao-preflight: REFUSED, the certificate cannot be used |
| Second audit destination missing | audit: the effective destinations are ['file/'] |
| Listener on `[::]:8200` | listener: the server listens on [['tcp', '127.0.0.1', 8201], ['tcp6', '::', 8200]] |

The permissive firewall was also refused by the comparison of the kernel's rules with the design. `prepare.py`
refuses all but the certificate, which it never sees, before anything is installed.

### Resource use

Measured in the complete run, with a handful of requests: peak memory of the service 61 MiB (its cgroup, with
file cache), Raft storage 386 KiB, one snapshot 48 kB. It says nothing about months of use.

### Offline checks and their sensitivity

`test_truenas_vm.py` (17 tests) and `test_network.py` (19) need no privilege, network or OpenBao and run in
hosted CI. To see whether they notice a lost check, each of the 112 conditions in `network_evidence.py` and
`prepare.py` was disabled alone in a disposable copy. The first pass missed 16 and had one unusable edit. After
adding tests for those, **all 112 are detected by a failed assertion**. No timeout or crash counted.

### What went wrong on the way

- **The first campaign is `CAMPAIGN_FAILED`**, on `c936701ff649`. Its documentation commands ran another GNATdoc build
  than the pinned one and had no Playwright, which were mistakes in the runner. `test_platforms.py` still
  expected 25 optional tests instead of 43. No guest input changed afterwards.
- Exploratory guests found that the leak search could not read namespace files, that systemd lists
  `RequiresMountsFor` in no fixed order, and that its `AssertResult` was `no` even after a job that had
  succeeded. The check now reads systemd's own messages about failed assertions instead.
- The guide's own commands were tried against a dev server in private namespaces. `bao token create -orphan`
  was refused for the named administrator, so the guide now uses `auth/token/create-orphan`. The documented
  certificate commands gave a certificate that the start check and a TLS 1.3 client accept.

### Commands

From the repository root, with absolute paths to the
[verified inputs](../../deploy/examples/openbao/README.md#optional-check-of-the-network-isolation):

```sh
make test-openbao-example test-openbao-truenas
alr -n exec -- make test-openbao-provisioning
alr -n exec -- make test-data-access
alr -n exec -- make test-https
make test-docs docs-guard
make docs-check docs-inventory
alr -n exec -- make docs-coverage
make docs-browser
git diff --check origin/main HEAD
make qualify-openbao OPENBAO_BIN=...
make qualify-openbao-persistent OPENBAO_BIN=...
make qualify-openbao-systemd OPENBAO_BIN=... GUEST_IMAGE=...
make qualify-openbao-network OPENBAO_BIN=... GUEST_IMAGE=... GUEST_PACKAGES=...
```

No Ada interface, published guide, published source or workflow changed, so the documentation pins are
unchanged. Only this record and
wording in the operator guide changed after the qualified commit; neither enters a guest.

## Cleanup

- The parent process of the check found no process and no named file left by the complete run, or by two
  runs that it interrupted on purpose while they were writing: one killed, one abandoned.
- Every machine exited with 0. None of its four disks ever had a name or was still open, and its report
  socket was closed.
- In the guest no service, account's process, namespace, mount or extra interface was left. Tokens, shares
  and keys were only in the administrator's directory and the server's key file; values were only in the
  control file that shows that the search works.
- The host's network, firewall, packages and services were not touched. The packages were unpacked in the
  guest only.

## Readiness

| Stage | State |
| --- | --- |
| Offline provisioning proof | Done, in CI ([SECRETS-001](SECRETS-001.md)) |
| Actual OpenBao qualification | Qualified ([SECRETS-002](SECRETS-002.md)), again here |
| Persistent OpenBao qualification | Qualified in memory ([SECRETS-003](SECRETS-003.md)), again here |
| Encrypted systemd delivery qualification | Qualified ([SECRETS-004](SECRETS-004.md)), again here |
| Network isolation qualification | **Qualified here**, in namespaces inside one disposable guest |
| TrueNAS VM preparation materials | **Prepared here**. The files ran in the guest; the TrueNAS steps are documentation only |
| Actual TrueNAS installation | **NOT STARTED** |
| Actual ZFS durability testing | **NOT STARTED** |
| Physical power-loss behavior | **NOT STARTED** |
| Independent share custody | **NOT STARTED**. One program held all shares |
| Production credential migration | **NOT STARTED, not authorized** |
| Live provider acceptance | **NOT STARTED, not authorized** |

## Operator checklist

1. Fill in `WORKSHEET.md` privately. Decide first whether central storage is needed at all.
2. Fill in a copy of `site.conf.example` outside Git and render the files with `prepare.py`.
3. Verify the Debian image and the OpenBao release. Create the VM with four zvols and no bridge.
4. Install the files. Run `prepare.py installed` and the four tool checks. Enable the firewall with
   the console open.
5. Initialize once, hand out five shares, unseal with three, set up the identities, revoke the root token.
6. Restart the VM and unseal. Restore a snapshot, copied to another system, on an isolated machine.
7. Connect the alerts. Use synthetic records until all of this has passed.

**Decisions that stay with the operator:** trust in the NAS administrator; addresses, name and VLAN; pool,
encryption and who unlocks it; holders and places of the shares; where the CA key is; retention, and the
system that receives copies of snapshots and audit logs; the alert channel.

## Limitations

- **No TrueNAS, ZFS, real network adapter, switch or power loss.** Clients and server shared one kernel,
  and the guest's clock came from the host.
- The outgoing rules, forwarding and the permission for DNS, NTP and updates were judged from the rules
  in the kernel, not tried with packets. SSH was a stand-in listener on port 22.
- Stand-ins also listened on the cluster port and on IPv6, because OpenBao does not. That the server itself
  listens only on its IPv4 address and loopback was read from the kernel.
- A firewall list names addresses, not people. A machine that takes over an allowed address passes it.
- Both audit destinations and all snapshots are in one VM until the operator copies them. A *blocking*
  audit destination was not tested, only a full one.
- The timers were verified but did not elapse. Upgrades, monitoring and `journald` limits were not
  tried. In the guest most setup went through the HTTP API; the guide's `bao` setup commands ran only against a
  dev server.
- VM and disk sizes are estimates.
- The leak search has the [limits](SECRETS-004.md#limitations) of SECRETS-004.

## Next task (proposed, not started)

**SECRETS-006 — Operator-supervised installation and synthetic acceptance on the real TrueNAS VM.** It needs
its own authorization. The operator performs every step on the NAS and in the VM; an agent may prepare and
review, but gets no session, token or share. Proposed scope:

1. Settle the worksheet. Record the actual versions privately and check the advisories again.
2. Install by the guide, with **synthetic records only**. Report each deviation from it.
3. Acceptance: `prepare.py installed`; an allowed and a refused client from real machines; IPv6 and port 8201
   from outside; both audit destinations; a NAS restart with a real unsealing by three holders; certificate
   renewal; elapsed timers; an alert that arrives.
4. Restore a snapshot from the other system on a machine that is not the NAS, with the original shares, and
   time it.
5. Decide separately on tests of ZFS rollback and power loss with disposable data.
6. Publish only pass or fail and versions, no addresses or names. Real credentials and provider requests
   remain a further, separate decision.
