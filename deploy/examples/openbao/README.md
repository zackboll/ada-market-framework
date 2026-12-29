# Central provisioning of the collector's credential pair (example)

This directory shows how an operator could keep a provider key pair in OpenBao
and provision one consistent version of it for the existing `marketdata.service`.
It is a design note and an offline proof with invented data. It is **not** an
installed tool, a deployment procedure or permission to move real credentials.
The unit, worker, socket protocol and provider client are unchanged, and nothing
in the framework depends on a vault.

Rerun the proof, offline and unprivileged, from the repository root:

```sh
alr -n exec -- make test-openbao-provisioning
```

`make test-openbao-example` and `make test-openbao-truenas` run the parts that need no Ada build.

## What each part proves

| File | Evidence | Real components |
| --- | --- | --- |
| `test_safety.py` | **The proof itself.** Real-tool tests do nothing outside isolation; only a complete run of the recorded executable qualifies; the marker check reads only published files | Git, in a disposable repository |
| `test_persistence.py` | **The persistence check itself.** Missing prerequisites, incomplete runs, leftovers, wrong reports, and lost or leaked data never qualify | Stand-in processes, and an [in-memory double](vault_double.py) of the server |
| `test_platforms.py` | **Other systems.** Without process ownership, file seals, programs or namespaces the offline tests still pass and leave no process, and the mandatory checks refuse without a verdict. For the latter it copies nine named files and opens nothing else here | The unchanged files, in a [Python that lacks the names](platform_double.py) |
| `test_provisioning.py` | **Mock.** Response validation, pairing, injected failures, killed and competing processes, rollback, redaction | Local filesystem, processes and locks |
| `test_systemd_creds.py` | **Actual `systemd-creds`.** Round trip, name binding, damage, wrong host key, pair rotation | `systemd-creds` with a throwaway host key in private namespaces |
| `test_service.py` | **Actual Ada service.** Value contract, restart without a vault, rotation, rollback, preserved rate ledger and archives | Unmodified service, client and worker on loopback |
| `integration_openbao.py` | **Actual OpenBao 2.7.4, optional.** The policy, versions, deletion, rotation, outage, revocation, AppRole, audit redaction | The [recorded release](openbao-release.json), which you download and verify |
| `integration_persistence.py` | **Actual OpenBao 2.7.4, optional.** TLS, initialization, unsealing, restarts on Raft storage, snapshot and restore, audit, cleanup | The same release, and `openssl` |
| `test_guest.py` | **The systemd check itself.** Refusal outside the disposable guest, and more than 400 altered reports that must not qualify | [Invented reports](guest_double.py); nothing is started |
| `integration_systemd.py` | **Actual OpenBao, `systemd-creds`, systemd and collector together, optional.** The [whole delivery](#optional-check-of-the-whole-delivery) with rotation, outage, rollback, refusals, interruption and a reboot | The same release, the unmodified unit and service, in a disposable Debian 13 virtual machine |
| `test_truenas_vm.py`, `test_network.py` | **The files for a VM on TrueNAS, and the network check itself.** Unsafe configurations and altered reports are refused | `openssl` and the three scripts; the rest is [invented](network_double.py) |
| `integration_network.py` | **Actual OpenBao, systemd and nftables, optional.** The [files for the VM](truenas-vm/README.md) on [isolated networks](#optional-check-of-the-network-isolation) | The same release and guest image, and recorded Debian packages |

Only the two checks in a virtual machine start a systemd unit, so the offline proof does not exercise
`LoadCredentialEncrypted=` itself. A part whose tools or namespaces are missing prints
`NOT RUN`.

### What the system has to offer

The offline proof needs Linux, Python 3.11 or later with `os.memfd_create`, and Git. The
rest is optional for it, but not for the checks against a real OpenBao:

| Capability | Without it, the offline proof | Without it, a check against OpenBao |
| --- | --- | --- |
| Owning processes: `/proc/self/task/*/children` (a kernel with `CONFIG_PROC_CHILDREN`), process handles (`os.pidfd_open`, `signal.pidfd_send_signal`, `os.waitid` with `os.P_PIDFD`), `prctl` with `PR_GET_CHILD_SUBREAPER` and `PR_SET_CHILD_SUBREAPER`, `socket.send_fds` and `recv_fds` | Skips the tests in `test_persistence.py` whose processes outlive their parent, and names what is missing. Without `PR_SET_CHILD_SUBREAPER`, see below | The persistent and systemd checks are `NOT RUN`; dev mode does not use it |
| File seals: `os.MFD_ALLOW_SEALING` and the `F_SEAL_*`, `F_ADD_SEALS` and `F_GET_SEALS` of `fcntl`, which some portable builds lack | Skips nothing: the tests use the kernel's numbers | All three are `NOT RUN`. An unsealed copy is never run |
| Unprivileged user, mount, PID and network namespaces | Prints `NOT RUN` for `test_systemd_creds.py` | All three are `NOT RUN` |
| `systemd-creds` | Prints `NOT RUN` for the same file | Only the systemd check uses it, inside the guest |
| `openssl`, `mount`, `umount` | Not used; `test_service.py` needs `openssl` | The persistent check needs all three on the host. All checks need `mount` for isolation |
| KVM, QEMU, OVMF, recorded image and collector binaries | Not needed | Only the [systemd check](#running-it) needs them |

**A skip is acceptable only offline.** The last line of each file counts the skipped tests.
A mandatory check never skips: it ends with status 1 and prints no verdict if anything is
missing, and every scenario has to run and pass. On a system that offers everything, the
offline proof skips nothing, and a test verifies that support is recognized.

A kernel or a filter, such as that of a container, can answer `PR_GET_CHILD_SUBREAPER` and
still refuse `PR_SET_CHILD_SUBREAPER`. So the setting is tried, and put back, before
anything starts. Where it is refused, `test_platforms.py` cannot tell whether a process was
left either. It still checks everything else, but then reports those tests as skipped.

Run the real-tool files directly, as the commands here do. Each starts a child
in private namespaces, and its tests are enabled only if the kernel's own tables
show that child's user namespace and its empty, disposable mounts. Under test
discovery, or when imported, they are skipped before any setup. An argument or
environment variable cannot enable them.

`provisioning.py` holds the demonstrated rules. It deliberately has no vault
client: `fetch` is a parameter. `adapter.py` supplies one for the systemd check only. It
refuses to run outside the disposable guest, and a client for real use remains to be
designed and reviewed.

## Trust boundary

```text
OpenBao KV v2 --one read, one version--> provisioning identity (operator side)
                                              | validate, seal, verify, publish
                                              v
                       /etc/marketdata/credentials (root only, ciphertext)
                                              | LoadCredentialEncrypted at start
                                              v
                       marketdata.service worker (reads two files)
```

- The **provisioning identity** reads one record for one provider and one
  environment. It needs root on the collector's host to seal with the host key
  and write the directory, so its session belongs to the administrator.
- The **collector** receives two files. It has no vault address, token or client.
- The market GUI, analysis, build agents, CI and other integrations get no
  policy, token or file. The GUI never accepts provider credentials and offers
  no vault administration.
- The history, research and collection bearer tokens are separate local
  permissions. Do not store them in this record or derive them from it.
- **Isolation is a precondition, not a result.** A running service or an
  operator's workstation does not provide it. If an agent shares the operator's
  UID, it can reach what that session can reach, including a vault token. See the
  [accepted limitation](../../../docs/tasks/DATA-ACCESS-002.md). Use a session,
  and preferably a machine, that agents cannot reach.

Future integrations each need their own record, policy, identity and review:

| Integration | Separate policy | Must not read |
| --- | --- | --- |
| Data collection | One data-only or dedicated paper record, as here | Trading or personal finance records |
| Paper trading | Its own record for its own process | The collector's record, any live-trading record |
| Private Empower integration | Its own record, preferably its own mount, kept in the private repository | Every market-data and trading record |

Keep real addresses, mounts, role names and host names out of Git.

## Policy

[`marketdata-provisioner.hcl`](policies/marketdata-provisioner.hcl) grants `read`
on one exact `data/` path. [Policies deny by default](https://openbao.org/docs/concepts/policies/),
and KV v2 uses [separate prefixes](https://openbao.org/docs/secrets/kv/kv-v2/) for
metadata, delete, undelete and destroy, so none of those are granted.

- The identity cannot list versions. The operator passes the version number that
  the writer reported.
- The number must be at least 1. OpenBao answers a read of version 0 or of a
  negative version with the **latest** one, so the example refuses such a number
  before it sends a request.
- A version number is not a permanent name. Deleting the record's metadata restarts
  the numbers at 1, and `max_versions` removes old versions so completely that they
  look as if they had never been written.
- `read` covers every readable version of the record. A policy on this path does
  not limit it to the newest one; destroy versions that must not be read.
- A response includes the record's `custom_metadata`, even without access to the
  metadata path. Put nothing sensitive there.
- OpenBao attaches the `default` policy unless told otherwise. Exclude it.
- Without `default`, the token cannot look up, renew or revoke itself. It ends by
  use, by expiry or by the administrator.
- The policy does not hide the mount. Any token that can reach a record can read the
  mount's name and settings from `sys/internal/ui/mounts`. Choose a name that says
  nothing sensitive.

### Bootstrap, expiry and recovery

Three roles, held separately where possible: a **vault administrator** manages
policies and roles, a **secret writer** updates the record, and the
**provisioner** reads it. One person may hold all three, but not in one token.

The administrator creates the role once. The optional check creates the same role
through the HTTP API; the commands themselves are untested here:

```sh
bao policy write marketdata-provisioner policies/marketdata-provisioner.hcl
bao write auth/approle/role/marketdata-provisioner \
  token_policies=marketdata-provisioner token_no_default_policy=true \
  token_ttl=5m token_max_ttl=5m token_num_uses=1 \
  secret_id_ttl=10m secret_id_num_uses=1
```

- For each run, the administrator issues one SecretID, response-wrapped with a
  short TTL. If unwrapping fails because the wrapper was already used, treat it as
  an incident and revoke.
- The token expires after one request or five minutes. There is no standing
  provisioning credential to store, renew or steal later. A denied request also uses
  it up, so check the path and version first.
- To recover from a lost or expired SecretID or token, issue another one. Never
  fall back to a root token. Revoke the initial root token after setup.
- Pass tokens and SecretIDs through owner-only files or stdin, never arguments,
  environment variables or shell history.
- The writer must store both fields in **one** write with check-and-set. Two
  patches create an intermediate version that pairs an old value with a new one,
  and no reader can detect that.

## Rotation as a pair

`/etc/marketdata/credentials` is one generation: both `.cred` files and a
`generation.json` with the version, a random ID and ciphertext digests. A new
generation is built and verified beside it, then the two directories are swapped
by one `renameat2` call. Renaming two files is not a transaction: a crash between
them leaves a key from one version with a secret from another.

The swap makes the directory change atomic. It does not make systemd's two reads
atomic, so the unit must be stopped. On Debian 13 the equivalent command is
`mv --exchange -T`; both directories must be on the same filesystem.

Only one operation may change the directories at a time, because every refresh
clears leftovers of an interrupted one. The example takes a kernel lock on
`credentials.lock`, beside the exchanged directories, before any cleanup and holds
it until the operation ends. This covers recovery, staging, verification, the swap,
retirement and rollback. A competing run ends at once as `store_busy` and changes
nothing. The kernel releases the lock if the process dies; never delete the file,
because a new file is a different lock. The lock excludes only programs that take
it, and it does not stop systemd from starting the unit.

The example reads the vault before it takes the lock, so a run that ends as busy
has already used its single-use token. Issue another one to repeat it.

An operator procedure would be:

1. Create the new pair at the provider. Keep the old pair valid if the provider
   allows it. If compromise is suspected, revoke first and accept the outage.
2. Write both fields as one version and note its number.
3. Read that version once. Reject it unless the number matches, it is neither
   deleted nor destroyed, and it has exactly the two named fields with valid values.
4. Seal each value under its own name into a staging directory (root only, `0700`,
   files `0600`). Unseal both and compare them with the values read.
5. Stop the unit. Confirm that its workers and socket are gone.
6. Swap the directories. Keep the old one as the previous generation.
7. Start the unit, wait for the socket and check `market-data-request status`.
   Ready means that both values are well formed. It does **not** show that the
   provider accepts them; that needs a separately authorized request.
8. To roll back, stop the unit, verify the previous generation, swap again and
   start. Rollback only helps while the provider still accepts the old pair.
9. Afterwards revoke the old pair at the provider, then delete the previous
   generation and any copies.

Never touch `/var/lib/marketdata`. Its rate ledger and archives must survive
rotation and rollback; the service test checks this.

If a run is interrupted, the live directory is complete at every point. A
leftover staging directory is either the replaced generation, which is kept for
rollback, or was never live, which is deleted.

### When the vault is unavailable

| Situation | Result |
| --- | --- |
| First provisioning, vault unreachable or sealed | Nothing is published. The unit cannot start without its files. |
| Refresh, vault unreachable, sealed or denying access | The refresh fails. The live generation is untouched. |
| Unit running | Unaffected. It uses the copy systemd made at start. |
| Unit restart or host reboot | Works from local ciphertext, without the vault. |

The provisioned copy remains usable while all of these hold: the provider still
accepts the pair, the host key (and TPM, if bound) is unchanged, and no
`--not-after` time set at sealing has passed. Deleting, destroying or replacing
the stored version, or revoking the vault token, does **not** disable it.

## Operating burden

| Concern | systemd alone | With central OpenBao |
| --- | --- | --- |
| Moving parts | One host, two encrypted files | The same, plus a server, storage, policies, identities and upgrades |
| TLS trust | None for provisioning | A CA to protect, distribute and renew; the client must verify it |
| Initialization, unseal | None | Shamir shares or auto-unseal; a restart leaves a Shamir-sealed server sealed until people act |
| Backup, restore | Reprovision from the provider; ciphertext needs the same host key | Storage snapshots plus whatever unseals them ([below](#restoring-a-vault-backup)), with rehearsed restores. A restore can bring back old versions and policies |
| Audit | Host logs of administrator actions | Per-request records, but only once an audit device is declared in the server's configuration. By default the API refuses to add one; leave the exception, [`unsafe_allow_api_audit_creation`](https://openbao.org/docs/configuration/), off. If no enabled device can record, requests fail |
| Service authentication | None; systemd delivers files | A provisioning identity to bootstrap, expire and recover |
| Revocation at the provider | Manual | **Still manual** |
| Local copies | Delete the credential directory and backups | The same, plus stored versions and snapshots |

OpenBao cannot revoke a stored static key. Writing a new version changes only what
the next reader gets; the provider accepts the old pair until it is revoked there.

### Restoring a vault backup

A storage snapshot is encrypted. What opens it depends on the
[seal](https://openbao.org/docs/concepts/seal/) in use when it was taken:

| Seal | Needed to unseal a restored backup | Keys that people hold |
| --- | --- | --- |
| Shamir | A threshold of the **unseal shares**, which reconstruct the unseal key | Unseal shares. They decrypt the root key |
| Auto-unseal | The **same seal mechanism and its key**, such as the KMS key, HSM or static key, reachable by the restored server | Recovery keys. They only authorize operations such as generating a root token |

**Recovery keys cannot unseal a backup.** They cannot decrypt the root key. If the
auto-unseal key is permanently lost, the data is lost too, even with intact
backups and every recovery key. Protect and back up that key, or its provider's
access and deletion controls, separately from the snapshots, and include it in
restore rehearsals.

Only the Shamir row was tested, by the [persistence check](#backup-and-restore).

### Recommendation

For one collector on one host, systemd alone is the smaller and sufficient
option. Central storage starts to pay off with several hosts or integrations, or
when a per-read audit trail is required. Adopting it is a separate decision.

## Before a production deployment

Nothing here deploys a vault. The optional checks below use disposable servers with
invented data, so each of these still needs a design, a rehearsal and approval:

| Area | Needed |
| --- | --- |
| Client | A reviewed `fetch` that verifies the server's certificate against a named CA, refuses redirects, bounds time and size, and takes its SecretID from a file or stdin |
| Storage | [Integrated storage](https://openbao.org/docs/configuration/storage/raft/) on a dedicated, access-restricted dataset, and a test of that disk's durability |
| Network | A listener on one address behind a firewall that names each client ([files and test](truenas-vm/README.md)) |
| TLS | A certificate for the listener, its private CA, and rehearsed renewal. No plain HTTP listener outside loopback |
| Initialization | A supervised, one-time step. Hand each unseal share to its holder, then revoke the root token |
| Unsealing | Who does it after each restart, or an auto-unseal key kept on another system |
| Audit | At least two devices in the server's configuration, with rotation and space limits, because a full or blocked device can stop the vault |
| Backup, recovery | Scheduled `bao operator raft snapshot save`, copies on another system, and a timed restore on an isolated host ([procedure](#backup-and-restore), [what opens a backup](#restoring-a-vault-backup)) |
| Upgrades | A new release is recorded, verified and passes all four optional checks before use |

### Suggested architecture on TrueNAS

[`truenas-vm/`](truenas-vm/README.md) has an operator guide, configuration files and a checker for
**a dedicated Debian 13 VM with one OpenBao node**. No TrueNAS system was contacted, and nothing is
installed. The files themselves ran in the [network check](#optional-check-of-the-network-isolation).

- **One node is enough.** The collector starts from its local generation, so a sealed or stopped vault
  delays only the next rotation. For the same reason people can unseal it by hand. A
  [static key](https://openbao.org/docs/configuration/seal/static/) on the same NAS would let anyone who
  copies its disks open the vault.
- **A VM rather than the container image:** it differs least from what was tested, and it has its own
  kernel and firewall. In return a whole operating system needs updates. The image as a
  [custom app](https://apps.truenas.com/managing-apps/installing-custom-apps/) would first need its own
  digest, signature check and all four optional checks.
- **A NAS administrator can read the vault's memory and replace its program**, in an app or a VM. Use
  another machine if that is not acceptable.
- Raft snapshots are for recovery, and ZFS snapshots are at most a second copy
  ([why](#raft-snapshots-and-zfs-snapshots)). Keep unseal shares and the CA key away from both.

## Optional check against a disposable OpenBao

This is not part of CI or of any other Make target. It needs Linux on x86-64 with
unprivileged user namespaces, `curl` and `gpg`. Download and verify the release that
[`openbao-release.json`](openbao-release.json) records, outside Git:

```sh
umask 077
bao_dir=$(mktemp -d)
(
  set -eu
  cd "$bao_dir"
  archive=openbao_2.7.4_linux_amd64.tar.gz
  for file in "$archive" "$archive.gpgsig" checksums.txt checksums.txt.gpgsig \
    openbao-gpg-pub-20240618.asc; do
    curl -fsSLO "https://github.com/openbao/openbao/releases/download/v2.7.4/$file"
  done
  mkdir gnupg
  trap 'gpgconf --homedir gnupg --kill all' EXIT
  gpg --homedir gnupg --batch --import openbao-gpg-pub-20240618.asc
  for file in checksums.txt "$archive"; do
    gpg --homedir gnupg --batch --status-file status --verify "$file.gpgsig" "$file"
    grep '^\[GNUPG:\] GOODSIG ' status
    grep '^\[GNUPG:\] VALIDSIG .* 66D15FDD87287219C8E15478D200CD702853E6D0$' status
  done
  grep " $archive\$" checksums.txt | sha256sum --check --strict
  tar -xzf "$archive" bao
)
```

The block ends at the first step that fails. That includes `gpg`, whose exit status no
pipe hides. If it leaves no `bao` file in the directory, stop. Compare the fingerprint
with the one in OpenBao's [installation guide](https://openbao.org/docs/install/).
Then, from the repository root:

```sh
make qualify-openbao OPENBAO_BIN="$bao_dir/bao"
rm -r "$bao_dir"
```

This is the mandatory qualification. Inside the namespaces the script copies the
executable into sealed memory, refuses it unless its SHA-256 digest is the recorded
one, and starts every server from that copy. It prints `ACTUAL_OPENBAO_QUALIFIED` only
if every scenario named in the script passes, cleanup and leak checks included, and
nothing is skipped. A missing test counts as a failure.

To try another build, set `OPENBAO_BIN` and run `integration_openbao.py` without an
argument. That run is exploratory: its result line always says `SUPPLIED bao
executable, UNQUALIFIED` and is not evidence about a release.

The script accepts no server address. It starts its own in-memory dev server in a
private network namespace that has only loopback, loads the example policy and checks:

- every other operation tried and every unrelated record is denied;
- versions are read by number, and missing, deleted, destroyed, scheduled and trimmed
  ones are refused;
- pairs rotate and roll back as a whole, and no refused, sealed, stopped or revoked
  read changes the live generation;
- the documented AppRole works once per SecretID and once per token;
- the server's log and audit log hold no value, and the audit log no token.

Values travel in request and response bodies only. The dev server prints its root
token and unseal key to its log, so that log stays in the run's scratch directory and
output holding a token is withheld. The scratch directory is private memory: it and
the server disappear with the namespaces, even if the run is killed.

Dev mode has no TLS, keeps nothing on disk and starts unsealed. The check says nothing
about TLS, initialization, unsealing, persistent storage, backup or upgrades; the
next one covers all of these except upgrades.
[SECRETS-002](../../../docs/tasks/SECRETS-002.md) records the results.

Where the system lacks [what a check needs](#what-the-system-has-to-offer), it prints
`NOT RUN` and names what is missing.

## Optional check of a persistent server

This check uses the same verified executable, isolation and rules, but a server that is
set up as a real one would be. It also needs `openssl` and takes about a minute:

```sh
make qualify-openbao-persistent OPENBAO_BIN="$bao_dir/bao"
```

It prints `ACTUAL_OPENBAO_PERSISTENCE_QUALIFIED` only if all eight scenarios pass and
the parent process, outside the namespaces, finds no process or file of the run left.
Before the real run it starts two others, each with keys, shares, a token and a
snapshot on hand, and ends them midway: it kills one and closes the other's link to the
parent, as the kernel does when the parent dies. Both must leave nothing.

The parent looks only at its own descendants. The kernel hands it every one whose parent
has ended, detached or not, so it needs no list of other processes. It never reads
another process's environment or command line, and it signals only processes that the
kernel confirms as its own children. It starts nothing where Python or the kernel lacks
what this needs. If a process survived the cleanup, the check would fail and say so.
Afterwards the parent's own setting for orphans is as before.

[SECRETS-003](../../../docs/tasks/SECRETS-003.md) records the results.

**Persistence here means across server processes.** The files are in a private `tmpfs`,
not on a disk. The check is no evidence about disks, ZFS, a power loss, a container or
TrueNAS.

The kernel may move `tmpfs` pages to swap, and it does not let an unprivileged mount
prevent that. The values are invented and every key, share and token dies with the run,
but on a host with unencrypted swap, traces of them can stay there. None of the checks
searches swap or overwrites freed disk blocks.

### Tested configuration

`CONFIG` in [`integration_persistence.py`](integration_persistence.py) is the complete
server configuration: one node with integrated Raft storage, `api_addr` and
`cluster_addr` set explicitly, a TLS 1.3 listener and a declared file audit device.
Configuration, storage and audit log have separate directories. The listener is on
loopback, and `performance_multiplier = 1` is OpenBao's recommendation for production.

### TLS trust

The client trusts exactly one CA, given as a file, and requires the server's name in the
certificate. System CAs play no part, and there is no option to skip verification. Both
Python's client and `bao` refuse another CA, another name, the bare IP address, and an
expired or not yet valid certificate. The listener answers plain HTTP with an error, and
a server without its certificate does not start.

The server reads a renewed certificate and key on `SIGHUP`, without a restart and
therefore without unsealing. Renew before expiry: clients rightly refuse an expired
certificate, which looks like an outage.

### Initialization, unsealing and restarts

- Initialization happens once. It returns five shares and the root token, and the server
  never shows them again. Whoever runs it hands each share to its holder and stores none
  of them on the server. A second attempt is refused.
- **Every restart leaves the server sealed.** Three of the five shares open it; the check
  uses three different combinations. Fewer, or one share repeated, do not.
- A graceful stop and a killed process both kept the values of both versions, the
  metadata, policies, mounts and AppRole settings, and a new login with the role worked.
- While the vault is sealed or stopped, a refresh fails and the collector's provisioned
  generation stays byte-identical.

### Backup and restore

Save with an administrator's token, and copy the file to another system:

```sh
bao operator raft snapshot save vault.snap
```

The file is encrypted by the vault, but treat it as sensitive: with three shares it
discloses every version it holds.

**On the same server**, `bao operator raft snapshot restore vault.snap` returns it to
the saved state and it stays unsealed.

**After losing the server:**

1. Install the same release with the same configuration, including the audit device's
   path, and empty storage. The audit device is part of the stored state: with another
   path the server unseals but never becomes active.
2. Initialize and unseal it. These new shares and this root token are temporary.
3. Restore with `-force`. Without it the server refuses, because the snapshot belongs to
   other unseal keys. A damaged file is refused either way and changes nothing.
4. Wait until the server reports that it is sealed. It takes some seconds to notice that
   its keys no longer fit, and its health is misleading until then.
5. Unseal with three of the **original** shares. The temporary ones no longer work, and
   neither does the temporary root token. Without the original shares the backup is
   worthless.
6. Verify versions, policies and roles before anyone uses the vault.

A restore brings back the whole earlier state, so afterwards:

- **Revoke again** what was revoked after the snapshot. Such tokens work again until
  they expire. Changed policies are back in their old form too.
- **Compare version numbers.** Versions written after the snapshot are gone, and the next
  write reuses their numbers for other values. A collector may hold a newer generation
  than the vault. It keeps working; write the current pair again and provision it.
- The provider knows nothing of the restore. A pair revoked there stays revoked.

### Raft snapshots and ZFS snapshots

| | Raft snapshot | ZFS snapshot of the storage dataset |
| --- | --- | --- |
| Made by | OpenBao, through its API, with a token | The file system, unknown to OpenBao |
| Content | One consistent state with checksums that a restore verifies | The files as they were on disk at that moment, as after a power loss |
| Restored into | A running server, also a new one | The same dataset or a clone, with the server stopped |
| Protects against | Loss of the server, a wrong change, a damaged file system | A wrong change or a failed upgrade, but not loss of the pool unless replicated |
| Needs the original shares | Yes | Yes |
| Tested here | Yes | **No** |

### Audit log

The device survives restarts and appends to its file. Values appear only as HMACs, and
tokens, shares and values were found in neither log. To rotate, rename the file and send
`SIGHUP`. If the audit file system is full, requests fail until there is space again, so
monitor it.

## Optional check of the whole delivery

The checks above each replace something: the sealer, systemd or the vault. This one replaces
none of them. In a disposable Debian 13 virtual machine a real OpenBao supplies the pair,
the real `systemd-creds` seals it with the guest's own host key, and systemd delivers it
through `LoadCredentialEncrypted=` to the existing Ada collector.

```text
host, unprivileged: integration_systemd.py --> private namespaces --> QEMU/KVM
        ^ reports, judged by evidence.py                 | no network device, no shared directory
        |                                                v
guest:  administrator (root token, shares) --> OpenBao, own user, 127.0.0.1, TLS, Raft on ext4
                | CA, RoleID, one wrapped SecretID       | one read, one version
                v                                        v
        provisioning identity, adapter.py --> seal, verify, exchange /etc/marketdata/credentials
                                                         | LoadCredentialEncrypted at start
                                                         v
        marketdata.service, unmodified --> loopback HTTPS fixture
```

### Running it

It needs Linux on x86-64 with `/dev/kvm`, QEMU 10 or a similar version with `qemu-img`, the
UEFI firmware of Debian's `ovmf` package, about 7 GB of free memory, 3 GB in `/var/tmp`, and
what the [persistent check](#optional-check-of-a-persistent-server) needs. It uses no
privileges on the host and installs nothing there.

Download the image that [`guest-image.json`](guest-image.json) records, outside Git. The
check itself compares the SHA-256 digest:

```sh
image_dir=$(mktemp -d)
(
  set -eu
  cd "$image_dir"
  version=20261217-2695
  image=debian-13-nocloud-amd64-$version.qcow2
  for file in "$image" SHA512SUMS; do
    curl -fsSLO "https://cloud.debian.org/images/cloud/trixie/$version/$file"
  done
  grep " $image\$" SHA512SUMS | sha512sum --check --strict
)
alr -n exec -- make build-data-access
make qualify-openbao-systemd OPENBAO_BIN="$bao_dir/bao" \
  GUEST_IMAGE="$image_dir/debian-13-nocloud-amd64-20261217-2695.qcow2"
```

Debian publishes the checksums over HTTPS without a signature. The recorded digest pins what
was tested, but does not prove who made it.

Keep the verified `bao` until all four checks have finished. If you removed its directory
in the first example, repeat the download and verification before running the others.
The target does not build the collector; it reports the digests of the files that it used.
It prints `ACTUAL_OPENBAO_SYSTEMD_QUALIFIED` only if all eleven scenarios pass and nothing of
the run is left. Where a real guest cannot be made, it names what is missing, prints
`OPENBAO_SYSTEMD_QUALIFICATION_BLOCKED` and ends with an error. There is no fallback to a
container, to emulation or to the host's systemd.

### What keeps it in the guest

- **The guard.** Before the first change, `disposable.py` requires root, systemd as process 1,
  QEMU, Debian 13, only loopback, no shared directory and no trace of an earlier
  installation. It also needs a random name from the virtual firmware that matches the
  serial number of the disk with the root file system. No argument or variable can stand in
  for these, and they are not assertions, so `python -O` keeps them.
- **The disk.** The image is copied into sealed memory and only read. What the guest writes
  goes to a file on the host's disk that never has a name, so the kernel frees it when the
  machine ends, even after a crash.
- **The files.** Only the regular files named in `PAYLOAD` plus the verified `bao` enter
  the payload. The launcher pins the root and walks each relative component with Linux
  `O_PATH` and `O_NOFOLLOW`. It checks the final descriptor before reading through it,
  never a second lookup by name. This excludes symlinks, not hard links or a malicious
  build. Use a trusted checkout and build. The offline workflow check reads regular Git
  index blobs, not local directory entries.
- **Time and cleanup.** The report stream, buffered lines and normal process exit share
  one 900 s monotonic deadline. Forced cleanup has a separate bounded wait. The host
  checks the actual anonymous disk's device and inode, not unrelated files in `/var/tmp`.
- **The verdict.** The guest only reports what it saw. The host derives every expected digest,
  order and refusal itself. A report that is missing, repeated, out of order, from another
  run or without the reboot fails the whole check. The deliberate failure must instead
  show startup, verified initial provisioning and exactly the requested failure on one boot.
  The complete run requires two distinct kernel boot UUIDs, matching SHA-256 host-key
  digests and consistent client exits, success flags, dispositions and refusal categories.
  Each collector start reports the executable, unit, encrypted loads, drop-ins, sandbox,
  access and environment names. Each request must have exactly one of each credential
  header, counting field names without regard to case. Only digests of the pair are reported.

### What it showed

| Situation | Result in the guest |
| --- | --- |
| First provisioning, production executable | Ready with encrypted credentials only, and no request to a provider |
| Rotation | Refused while the collector runs. After a stop both headers belong to version 2, and version 1 stays for a rollback |
| Vault stopped, or running but sealed | The refresh fails and changes no byte. The collector goes on, restarts and collects |
| Rollback | Both headers belong to version 1 again. Archives and the rate ledger continue |
| 17 refused refreshes | Each has its own category, leaves both generations byte-identical and the collector ready |
| Killed at seven stages | One complete generation is live each time, and recovery keeps the right one for a rollback |
| Reboot | The vault returns sealed with its data. The collector starts and collects before anyone unseals |

The production executable is checked for readiness without collecting. For collections a
runtime drop-in selects the loopback TLS test executable, port and CA. It does not change
the credential directives or sandbox. After each reply the check waits for `archives/.work`
to disappear before comparing published files. It checks the ledger against the collector's
60,001 ms rolling window, so a slow guest may prune expired attempts but not recent ones.
Rotation and rollback start from the preceding collection's exact state, not a fresh
baseline. Old archives must remain byte-identical through cleanup. Only the first successful
collection on the new boot can replace the previous boot's ledger.

Two things to know for operation:

- **After a reboot the collector refuses collections during the first minute of uptime** if its
  ledger is from the previous boot. This is the documented
  [rate limit](../../../docs/data-access.md#bounds-and-lifecycle), not a credential problem.
- **A provisioning process killed right after the exchange** leaves the new generation live and
  the replaced one in `credentials.staging`. Run the recovery before a rollback, because until
  then `credentials.previous` is one generation older. The next operation also recovers first.

[SECRETS-004](../../../docs/tasks/SECRETS-004.md) records the results. The reboot was an
orderly one on a virtual disk. It is no evidence about a power loss, ZFS or TrueNAS.

## Optional check of the network isolation

The checks above reach the server over loopback. This one takes the files for the
[VM on TrueNAS](truenas-vm/README.md), fills them in with documentation addresses and runs them behind
their own firewall, with clients elsewhere on a network:

```text
disposable guest, no network device; its own namespace has only loopback
   authorized 198.51.100.20 ---+
   unauthorized 198.51.100.30 -+-- bridge -- server 198.51.100.10: nftables, openbao.service
   restore, without a neighbour: a replacement server for the snapshot
```

It needs what the [systemd check](#running-it) needs, except the collector, plus five Debian packages
that the image lacks. Download those that [`guest-packages.json`](guest-packages.json) records:

```sh
package_dir=$(mktemp -d)
python3 - deploy/examples/openbao/guest-packages.json <<'END' | (cd "$package_dir" && xargs -n 1 curl -fsSLO)
import json, sys
record = json.load(open(sys.argv[1]))
print(*(record["mirror"] + package["path"] for package in record["packages"]), sep="\n")
END
make qualify-openbao-network OPENBAO_BIN="$bao_dir/bao" GUEST_PACKAGES="$package_dir" \
  GUEST_IMAGE="$image_dir/debian-13-nocloud-amd64-20261217-2695.qcow2"
```

The check compares each package with its recorded SHA-256 digest, which came from Debian's signed
package index. The packages are installed in the guest only, and the guest stays without a network
device: the guard of the systemd check is unchanged.

It prints `ACTUAL_OPENBAO_NETWORK_QUALIFIED` only if all eighteen scenarios pass and nothing is left:
twelve of the complete run with its reboot, four deliberate faults, a failed guest and the disks. If
something is missing it prints `OPENBAO_NETWORK_QUALIFICATION_BLOCKED` and ends with an error.

**When does a blocked connection count?** Silence alone proves nothing: a wrong route or a missing
listener is silent or refused, too. For each connection the host therefore requires all of these:

1. The same connection **succeeds without the rules**, so route and listener exist. OpenBao does not
   listen on the cluster port or IPv6 there, so stand-ins do.
2. With the rules it gets no answer, and **exactly the counter of the intended rule** grows. Without a
   connection no counter grows.
3. Right before and after it, the authorized client connects to port 8200.
4. The kernel names the source address, and the rules read back from it equal the rendered file.

**The faults** are put in after `prepare.py`, which would refuse three of them: a firewall that admits
everyone, a certificate for another name, a missing audit destination and a listener on all addresses.
Each has to be noticed for its own reason after everything before it has passed.

[SECRETS-005](../../../docs/tasks/SECRETS-005.md) records the results. No verdict is about TrueNAS, and
[what differs](truenas-vm/README.md#what-was-tested) from a real installation is listed there.

## Handling of synthetic values

Values are derived in memory from a hash, so their text appears in no published
file. Tests search for them in plain, hexadecimal and Base64 form in exactly these
places:

- **Published files:** the path and content of every regular file in this
  repository's Git index, read from Git's object store. Ignored, untracked and
  unstaged content, symlink targets, submodules, local databases and build trees
  are never opened. Stage a change to include it. Without Git metadata the check
  fails; it never walks the directory instead.
- **The proof's own output:** its scratch directories, the arguments and
  environments of the tools it starts, errors, captured output, and the logs of the
  optional servers. Output is shown only after it has been checked. The persistence
  check also searches every file of its servers and the unpacked snapshots, and looks
  for tokens, unseal shares and TLS keys too. The systemd check searches regular files on the
  guest's root filesystem, `/run` and `/tmp`, the journal of both boots, the audit log,
  its reports and the console.

If a value appears, the run fails and names the place but withholds the text.
`test_service.py` briefly writes the pair to an owner-only scratch directory,
because the service reads files.
