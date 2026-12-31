# OpenBao in a dedicated VM on TrueNAS: operator guide

Preparation for a later, separately approved installation. **Nothing here was run on a
TrueNAS system.** The configuration files were run in a disposable Debian 13 machine with
isolated networks and invented data ([what was tested](#what-was-tested)). The TrueNAS steps
come from its documentation only. There is no installer: a person does each step.

For one collector on one host, [systemd alone](../README.md#recommendation) is simpler and
sufficient. Read on only if you want central storage or an audit trail for each read.

```text
TrueNAS ── Debian 13 VM: OpenBao, Raft storage, TLS 1.3, Shamir unsealing by hand, firewall
                 ▲ HTTPS 8200, only from the addresses in the worksheet
Collector host ──┘ provisioning run by the administrator ─► encrypted systemd credentials
                                                          ─► marketdata.service, unchanged
```

The collector never gets an address, token, RoleID or SecretID of the vault, and it keeps
working while the vault is sealed, stopped or gone. Cline, CI, the GUI and the collector's
worker need no access, so none of them belongs in the firewall's lists.

| File | Purpose |
| --- | --- |
| [`WORKSHEET.md`](WORKSHEET.md) | Decisions and custody records to settle before the installation |
| [`site.conf.example`](site.conf.example) | Site-specific values. Fill in a copy outside Git |
| [`prepare.py`](prepare.py) | Renders and checks the files, on any machine with Python 3.11. Installs nothing |
| [`files/`](files) | Server, unit, accounts, mounts, firewall, rotation, snapshots, certificate checks |
| [`policies/`](policies) | Named administrator, writer, snapshot job. The provisioner's is [the existing one](../policies/marketdata-provisioner.hcl) |

## Versions

Checked on 2026-12-29. Check again before installing.

| Component | Version | Status |
| --- | --- | --- |
| OpenBao | 2.7.4 | The recorded and tested release, and upstream's latest. It fixes the advisories published with it on 2026-12-17 ([release](https://github.com/openbao/openbao/releases/tag/v2.7.4), [advisories](https://github.com/openbao/openbao/security/advisories)) |
| Debian | 13.8, amd64 | Tested as a cloud image, not with the installer |
| TrueNAS | 25.10.10 | [Recommended for general use](https://www.truenas.com/docs/software-status/); the steps below follow [its VM guide](https://www.truenas.com/docs/scale/25.10/scaletutorials/virtualmachines/). Not tested |
| TrueNAS | 27.0.1 | For early adopters. [Its wizard](https://www.truenas.com/docs/scale/27/virtualmachines/managingvms/) is described the same way. Not tested |
| TrueNAS | 25.04 | VMs made on the *Instances* screen of 25.04.0 and 25.04.1 need a manual migration later. Update to 25.10 first |

A newer OpenBao is a separate decision: record its digest and signature, run all four
qualifications with it, and only then follow [Upgrade](#upgrade-and-rollback). Do not install
a release with an open advisory that applies to this use.

## 1. Plan

**These are engineering estimates, not measurements**, for one node, a few records and a few
requests a day. The [task record](../../../../docs/tasks/SECRETS-005.md#resource-use) has what
the test measured.

| | Minimum | Recommended |
| --- | --- | --- |
| vCPU | 1 | 2 |
| RAM, fixed | 1 GiB | 2 GiB |
| System disk, with the journal | 12 GiB | 20 GiB |
| Raft disk | 2 GiB | 8 GiB |
| Audit disk | 2 GiB | 8 GiB |
| Snapshot disk | 2 GiB | 8 GiB |

- The processor needs hardware virtualization (Intel VT-x or AMD-V), enabled in its firmware.
- **The VM's memory is taken from the NAS**, mostly from the ZFS cache. Leave *Minimum Memory
  Size* empty: a fixed size avoids ballooning. If 2 GiB would hurt the NAS, use the minimum.
- Raft keeps old versions and a log, so its file grows with writes and does not shrink by
  itself. Audit files grow with requests. Alert at 70 % of each disk and act at 85 %.
- Growing: enlarge the zvol, then `resize2fs` in the guest. Never shrink one.
- Keep at least 20 % of the pool free. If the pool is full, the guest gets write errors.

### Storage layout

| | One disk with directories | One zvol for each purpose (recommended) |
| --- | --- | --- |
| Effort | Least | Three more disks, once |
| A full audit log | Also stops Raft and the system | Stops only the file destination; the journal goes on |
| Restoring the system | Also rolls the vault back | Leaves the vault alone |
| Wrong or empty disk | Hard to notice | Label, mount point and deployment name are checked at each start |

Use four zvols: system, `raft`, `audit`, `snapshots`. All are on one pool, so this separates
space and restores, **not failures**.

- Leave the zvols' *Sync* at *Standard*, and never use *Disabled*: OpenBao relies on its
  writes being on disk when the disk says so.
- **A ZFS snapshot does not replace a Raft snapshot.** It is what a power loss would leave, and
  OpenBao does not verify it. Raft snapshots carry checksums and restore into a new server.
- Snapshot or replicate the four zvols together if you do so at all. Never roll back one of
  them while the VM runs. Replicas hold encrypted vault data and the TLS key of the server.
- Old ZFS snapshots and Raft snapshots keep old versions of secrets until they are deleted.

### Who can reach the vault anyway

A NAS administrator controls the VM's memory, disks and console. They can read the vault while
it is unsealed, replace the program, or roll the disks back. Sealing protects a *stopped*
vault and copies of its disks. If that is not acceptable, use a separate machine. A pool or
zvol without encryption also exposes the server's TLS key to whoever takes the disks.

### Network

| Direction | Allowed | Rule |
| --- | --- | --- |
| In, TCP 8200 | `API_CLIENTS`: administrators and the provisioning host | HTTPS, TLS 1.3 |
| In, TCP 22 and ping | `ADMIN_CLIENTS` | SSH with keys only |
| In, TCP 8201 | Nobody. One node has no peer, and it listens on loopback | Dropped and counted |
| In, IPv6 | Nobody. The server has no IPv6 listener either | Dropped and counted |
| In, the rest | Nobody | Dropped and counted |
| Out | DNS and NTP to the listed servers; TCP 80 and 443 for Debian updates | The rest is dropped |

- Give the VM a fixed private address in the guest's own configuration, and one DNS name. The
  rules allow no DHCP, so a lease would run out. The certificate has to contain that **name** as a
  DNS entry; an address or the common name is not enough. Clients use the name.
- Do not forward a port on the router, publish the name in public DNS, or put a proxy that ends
  TLS in front.
- Firewall lists name addresses, not people. Another machine that takes over an address passes
  the firewall, but still needs a credential. A separate VLAN helps where you have one.

**A bridge is only needed if the VM and the NAS itself have to talk to each other.** This design
does not need that, so attach the VM's adapter to the existing interface and leave the NAS's
management interface alone. Pull snapshots from a third machine instead of writing to a share.

If you decide on a [bridge](https://www.truenas.com/docs/scale/25.10/scaletutorials/network/containernasbridge/)
anyway, it is **disruptive**: it moves the NAS's own address, and apps and VMs have to stop. Have
console access to the NAS, write down the current settings, and use *Test Changes*: TrueNAS
reverts by itself unless you save within the test time, 60 seconds by default. To roll back
later, remove the bridge and give the address back to the interface, again with a test.

## 2. Create the VM

Names are those of TrueNAS 25.10. If your screens differ, stop and read the guide for your
version rather than guess.

1. **Check the installation image** on a trusted machine. Download `debian-13.8.0-amd64-netinst.iso`,
   `SHA512SUMS` and `SHA512SUMS.sign` from
   [Debian](https://cdimage.debian.org/debian-cd/current/amd64/iso-cd/), or the current release.
   Compare the key's fingerprint with [Debian's list](https://www.debian.org/CD/verify); this file
   was signed by `DF9B 9C49 EAA9 2984 3258 9D76 DA87 E80D 6294 BE9B`.

   ```sh
   gpg --verify SHA512SUMS.sign SHA512SUMS
   sha512sum --check --ignore-missing --strict SHA512SUMS
   ```

2. **Datasets:** create one dataset for this VM, exported by no share. Encrypt it if the pool is
   not encrypted, and remember that TrueNAS then has to unlock it before the VM can start.
3. **Virtual Machines > Add:** guest *Linux*; boot method *UEFI*; *Start on Boot* on; *Shutdown
   Timeout* 120 s, because a VM that takes longer is powered off. Secure Boot can only be chosen
   here; Debian supports it.
4. **Display:** needed for the installer only. Bind it to one management address, never
   `0.0.0.0`, and set a password.
5. **CPU and memory:** the values from the plan, *Minimum Memory Size* empty.
6. **Disks:** *Create new disk image*, *VirtIO*, for the system. Add the other three later under
   *Devices*, one at a time, and write down which is which.
7. **Network:** *VirtIO*, attached to the existing interface. *Trust Guest Filters* stays off.
8. **Media:** the checked image. Install Debian without a desktop, with only *SSH server* and
   *standard system utilities*, on the system disk.
9. Afterwards remove the CD-ROM and the display device. Keep *Serial Shell* working for the time
   when the network does not: in the guest, `systemctl enable --now serial-getty@ttyS0.service`.
10. Set the static address and the resolvers. Update (`apt update && apt full-upgrade`), allow SSH
    with keys only, and install `nftables logrotate openssl`. Restart the VM once and confirm that it
    comes back.

**If the VM's network fails:** use *Serial Shell*. `nft list ruleset` shows the rules and their
counters. `systemctl stop nftables` removes all of them, and stops OpenBao too, on purpose.

**Undoing this section:** delete the VM. *Delete Virtual Machine Data* also destroys its zvols, so
leave it off unless the vault is meant to go.

## 3. Install the files

Work through [`WORKSHEET.md`](WORKSHEET.md) first. The commands in this and the next sections are
for a person to read and run one by one. The test did the same steps, partly through the API
([differences](#what-was-tested)).

1. **Render** on a trusted machine, outside Git:

   ```sh
   cp site.conf.example /private/site.conf    # then replace every <...>
   python3 prepare.py render /private/site.conf /private/openbao-files
   ```

   It writes nothing unless every value is filled in and the result matches the design. After an
   edit run `prepare.py check`. `bao operator validate-config` is not enough: 2.7.4 accepts a
   remaining placeholder, an unknown TLS version and a server without audit devices.
2. **OpenBao:** follow the [download and signature check](../README.md#optional-check-against-a-disposable-openbao),
   compare the binary with [`openbao-release.json`](../openbao-release.json), and copy it to
   `/usr/local/bin/bao`, `root:root`, `0755`.
3. **Accounts:** install `openbao.sysusers`, run `systemd-sysusers`.
4. **Data disks.** Formatting destroys what is there, so check each device with `lsblk -o
   NAME,SIZE,SERIAL,LABEL,FSTYPE` first; a new disk has no label and no file system. Then, for each:

   ```sh
   mkfs.ext4 -L openbao-raft /dev/disk/by-id/THE-RAFT-DISK    # openbao-audit, openbao-snap
   ```

   Append `fstab.openbao` to `/etc/fstab`, create the mount points, `systemctl daemon-reload`, `mount -a`.
   On each *mounted* disk write the `DEPLOYMENT_ID` into a file `deployment-id`. The server
   refuses to start on a disk without it.
5. **Directories and files:** the paths, owners and modes are `DIRECTORIES`, `OTHERS` and
   `INVENTORY` in `prepare.py`. Use `install -o ... -g ... -m ...`. Set the owners of the three data
   directories after mounting.
6. **Certificate.** The CA's key stays on another machine. Make the server's key on the VM and
   carry only the request:

   ```sh
   openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:P-256 -noenc -keyout server.key \
     -out server.csr -subj "/CN=$name" -addext "subjectAltName=DNS:$name"          # on the VM
   openssl x509 -req -in server.csr -CA ca.crt -CAkey ca.key -days 365 -copy_extensions copy \
     -out server.crt                                                              # at the CA
   ```

   Read the request before signing it. Install `server.crt`, `server.key` and `ca.crt`, and give the
   CA certificate to each client over a trusted channel.
7. **Journal:** it is the second audit destination, so bound it below the system disk's size and
   keep it over restarts, in `/etc/systemd/journald.conf.d/openbao.conf`:

   ```ini
   [Journal]
   Storage=persistent
   SystemMaxUse=4G
   ```

8. **Check, still without starting OpenBao:**

   ```sh
   python3 prepare.py installed
   systemd-analyze verify openbao.service openbao-snapshot.timer openbao-certificate.timer
   nft -c -f /etc/nftables.conf
   bao operator validate-config -config=/etc/openbao/server.hcl
   logrotate -d /etc/logrotate.d/openbao
   ```

9. Keep the serial console open, then `systemctl enable --now nftables`. Confirm that SSH from an
   administrator's address still works and that another machine is refused.

## 4. First start

Two people are better than one here. Run `bao` on an administrator's machine, with `BAO_ADDR` set to
the server's name and `BAO_CACERT` to the CA file. Use no recording terminal.

1. `systemctl enable --now openbao`. If it refuses, `journalctl -u openbao` names the reason.
2. **Initialize once:** `bao operator init -key-shares=5 -key-threshold=3`. It shows five shares and the
   root token a single time. With `-pgp-keys` each share is already encrypted for its holder.
3. **Hand out the shares** as the worksheet says. No share, and not the root token, goes on the VM,
   the NAS, a backup of either, or into a photo or chat.
4. On the VM: `touch /etc/openbao/initialized`. From now on empty storage is refused.
5. **Unseal:** three holders each run `bao operator unseal` and type their share at the prompt, never as
   an argument.
6. `bao login` with the root token, then set up mounts, policies and identities:

   ```sh
   bao audit list                                   # both: file/ and journal/
   bao secrets enable -path=YOUR-MOUNT -version=2 kv
   bao policy write administrator policies/administrator.hcl
   bao policy write marketdata-writer policies/marketdata-writer.hcl
   bao policy write openbao-snapshot policies/openbao-snapshot.hcl
   bao auth enable userpass
   bao write auth/userpass/users/YOUR-NAME password=- token_policies=administrator token_ttl=1h token_max_ttl=1h
   ```

   Copy the policies outside Git and replace the invented mount and record names first. Create the
   provisioner's policy and AppRole as [described](../README.md#bootstrap-expiry-and-recovery):
   response-wrapped, short-lived, one use.
7. **Log in as the named administrator**, repeat `bao audit list`, and only then revoke the root token:
   `bao token revoke -self` in the session that holds it. A new one needs three shares **and this
   administrator's login** (`bao operator generate-root`), and so do new shares, so keep a second
   named administrator.
8. **Snapshot job:** as the administrator, create its token and seal it on the VM without showing it:

   ```sh
   bao write -field=token auth/token/create-orphan policies=openbao-snapshot no_default_policy=true period=72h |
     systemd-creds encrypt --name=.vault-token - /etc/openbao/credentials/snapshot-token.cred
   systemctl start openbao-snapshot.service && systemctl enable --now openbao-snapshot.timer
   systemctl enable --now openbao-certificate.timer
   ```

   Run this on the VM, or carry the token over SSH's standard input. Each run renews the token. If the
   vault is sealed for more than 72 hours the token expires: create another.
9. Restart the VM. It must come back sealed, unseal with three shares, and still hold everything.
   Then restore a snapshot on an isolated machine ([Recovery](#6-recovery)) **before** any real
   credential goes in.

## 5. Operation

| Task | How |
| --- | --- |
| Rotate a credential | [As a pair](../README.md#rotation-as-a-pair): the writer stores both fields with check-and-set, the provisioner reads that version once. **Then revoke the old pair at the provider**; the vault cannot |
| Restart, NAS update | `systemctl stop openbao`, shut the VM down, work, start, then three holders unseal. Until then only new provisioning waits |
| Renew the certificate | From 30 days before its end `openbao-certificate.service` fails each day. Repeat step 6 of section 3, then `systemctl start openbao-certificate.service` and, once that passes, `systemctl reload openbao`. No unsealing is needed |
| Change the firewall | Edit the worksheet, render, `nft -c -f`, install, `systemctl reload nftables`. **Do not restart it**: that restarts OpenBao, which seals it |
| Update Debian | Monthly, and for security updates. A restart needs three holders, so plan it; do not enable automatic restarts |
| Compromised client | Remove its address and reload the firewall. Provisioning tokens end after one use or five minutes; destroy unused SecretIDs, change the password of an administrator who used that machine, and revoke the pair at the provider. The audit log shows accessors only as HMACs, so it does not name a token to revoke |

### Watch

Nothing here sends a message by itself. Connect these to the alerts that you already use:

- `systemctl --failed`, which shows a missed snapshot and a certificate that is due;
- the vault being sealed or stopped: `bao status` from an administrator's machine exits with 2 or 1;
- free space on all four disks and in the pool;
- the age of the newest snapshot **on the other system**;
- the counters: `nft list counters`. Growing `denied_api` means that someone else tries.

### Audit

`server.hcl` declares two destinations: a file on the audit disk and, through syslog, the journal on
the system disk. The API cannot add another, and that stays so.

- **A request succeeds if at least one destination records it.** So one that fails is easily missed.
  In the test a full audit disk stopped the file, and only the journal went on. Read both.
- **If all fail, no request is answered.** If one *blocks* instead of failing, all requests
  [hang](https://openbao.org/docs/audit/#blocked-audit-devices), whatever the others do.
- Both destinations are in one VM on one pool. They protect against a full disk, not against losing
  the NAS or against its administrator. Two files on one disk would not even do the first. Copy the
  audit log to another system if you need it as evidence.
- `logrotate` keeps `AUDIT_ROTATIONS` files, one a day or for each 64 MiB. It runs once a day, so a
  busy day can exceed that. Values and tokens are recorded as HMACs, but paths, times and client
  addresses are in clear text. Treat the logs as private.
- Changing or removing a destination in `server.hcl` changes the stored state. With another path the
  server unseals but [does not become active](../README.md#backup-and-restore).

### Snapshots

The job saves one, compares its checksum, and only then deletes the oldest beyond `SNAPSHOT_KEEP`. A
failed run deletes nothing. **All of these copies are on the NAS.** Pull them to another system, for
example from an administrator's machine over SSH, and keep them there longer. With three shares, a
snapshot discloses every version that it holds.

### Upgrade and rollback

1. Read the release notes and advisories. Verify the release, record it, and pass all four
   qualifications with it.
2. Save a snapshot and copy it away. Keep the old binary as `/usr/local/bin/bao-2.7.4`.
3. Stop the server, replace the binary, validate the configuration, start, unseal, check versions,
   policies and audit.
4. **To go back, do not start the old binary on storage that the new one has written.** Restore the
   snapshot into empty storage with the old binary, as for a lost VM. Later writes are lost.

Upgrades were not tested here.

## 6. Recovery

The collector goes on with its provisioned files in every case below.

| Lost | What to do |
| --- | --- |
| The network of the VM | *Serial Shell*; the vault itself is untouched |
| The system disk | Reinstall it and mount the three data disks again. No restore is needed |
| The VM or the Raft disk | New VM, sections 2 and 3, then restore the newest snapshot |
| The NAS | The same on any Debian 13 machine, from the **copies elsewhere**. New address: change DNS and the worksheet. The certificate stays valid for the name if its key was kept; otherwise issue another |
| One or two shares | While three holders remain, a named administrator makes five new ones with them: `bao operator rotate-keys -init -key-shares=5 -key-threshold=3`, then once for each share. Older snapshots still need the old shares |
| Three or more shares, vault unsealed | It cannot be unsealed again. Before any restart, read the records out or create new credentials at the providers, and build a new vault |
| Three or more shares, vault sealed | **Its data and all its snapshots are lost.** Create new credentials at the providers and a new vault |
| All administrator logins | Nobody can change the vault, and shares alone do not help since OpenBao 2.6. Restore an older snapshot or build a new vault |
| Trust in the NAS or its administrator | Treat every record as disclosed: revoke at the providers first |

**Restoring a snapshot.** Rehearse this on a machine without a network:

1. Install the same release and files, with empty data disks and **without** `/etc/openbao/initialized`.
2. Start, initialize and unseal. These shares and this root token are temporary.
3. `bao operator raft snapshot restore -force FILE`, and wait until `bao status` says sealed.
4. Unseal with three of the **original** shares. The temporary ones and the temporary token are void.
5. Compare versions, policies and identities, and [revoke again](../README.md#backup-and-restore)
   what was revoked after the snapshot. Then `touch /etc/openbao/initialized`.

## What was tested

`make qualify-openbao-network` renders these files with documentation addresses and runs them in a
disposable Debian 13 machine without a network device
([how](../README.md#optional-check-of-the-network-isolation), [results](../../../../docs/tasks/SECRETS-005.md)).
The files are installed unchanged. These things differ from a real installation:

| Here | In the test |
| --- | --- |
| A network with a switch and routers | Namespaces and a bridge inside one kernel. A drop-in `NetworkNamespacePath=` puts the firewall, the server and the snapshot job into one of them |
| DNS and NTP servers | A line in `/etc/hosts`; the clock comes from the host. The outgoing rules were read back from the kernel and judged, but not tried with packets |
| Zvols on ZFS | Small virtual disks in a file on the host's ext4 |
| Debian from the installer | Debian's cloud image plus the recorded packages; no waiting for a network at boot |
| `bao` commands of an administrator | Mostly the same requests through the HTTP API. The restore used `bao` |
| Timers | The jobs were started directly. The timers were only verified |
| Five holders, a CA on another machine | One program held everything |
| Restore with these units | The replacement ran the same configuration as a plain transient unit |

Not tested at all: TrueNAS, ZFS, a power loss, a real NIC, SSH, upgrades, monitoring and real
credentials.
