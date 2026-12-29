# SECRETS-005 — Prepare an OpenBao VM for TrueNAS and qualify network isolation

**Status: RESULTS PENDING.**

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

RESULTS
