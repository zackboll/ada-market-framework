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

`make test-openbao-example` runs the part that needs only Python and Git.

## What each part proves

| File | Evidence | Real components |
| --- | --- | --- |
| `test_safety.py` | **The proof itself.** Real-tool tests do nothing outside isolation; the marker check reads only published files | Git, in a disposable repository |
| `test_provisioning.py` | **Mock.** Response validation, pairing, injected failures, killed and competing processes, rollback, redaction | Local filesystem, processes and locks |
| `test_systemd_creds.py` | **Actual `systemd-creds`.** Round trip, name binding, damage, wrong host key, pair rotation | `systemd-creds` with a throwaway host key in private namespaces |
| `test_service.py` | **Actual Ada service.** Value contract, restart without a vault, rotation, rollback, preserved rate ledger and archives | Unmodified service, client and worker on loopback |
| `integration_openbao.py` | **Actual OpenBao, optional.** The policy, versions, deletion, revocation | A `bao` executable that you supply |

No part starts a systemd unit, so the proof does not exercise
`LoadCredentialEncrypted=` itself. The existing
[guest harness](../../../docs/tasks/DATA-ACCESS-001.md#reproduce-the-synthetic-checks)
covers that. A part whose tools or namespaces are missing prints `NOT RUN`.

Run the two real-tool files directly, as the commands here do. Each starts a child
in private namespaces, and its tests are enabled only if the kernel's own tables
show that child's user namespace and its empty, disposable mounts. Under test
discovery, or when imported, they are skipped before any setup. An argument or
environment variable cannot enable them.

`provisioning.py` holds the demonstrated rules. It deliberately has no vault
client: `fetch` is a parameter, and TLS and login remain to be designed and
reviewed before any real use.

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
- `read` covers every readable version of the record. A policy on this path does
  not limit it to the newest one; destroy versions that must not be read.
- A response includes the record's `custom_metadata`, even without access to the
  metadata path. Put nothing sensitive there.
- OpenBao attaches the `default` policy unless told otherwise. Exclude it.

### Bootstrap, expiry and recovery

Three roles, held separately where possible: a **vault administrator** manages
policies and roles, a **secret writer** updates the record, and the
**provisioner** reads it. One person may hold all three, but not in one token.

The administrator creates the role once. These commands are untested here:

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
  provisioning credential to store, renew or steal later.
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
| Audit | Host logs of administrator actions | Per-request records, but only once an audit device is enabled. If no enabled device can record, requests fail |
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
restore rehearsals. None of this was tested here.

### Recommendation

For one collector on one host, systemd alone is the smaller and sufficient
option. Central storage starts to pay off with several hosts or integrations, or
when a per-read audit trail is required. Adopting it is a separate decision.

## Optional check against a disposable OpenBao

This is not part of any Make target or CI job. Obtain and verify a `bao` release
yourself, then run:

```sh
OPENBAO_BIN=/absolute/path/to/bao python3 -B deploy/examples/openbao/integration_openbao.py
```

The script accepts no server address. It starts its own in-memory dev server in a
private network namespace that has only loopback, loads the example policy, checks
that every other operation is denied, rotates, deletes, destroys and revokes, and
then ends the server. It passes values in request bodies only. Dev mode has no TLS
and starts unsealed, so this says nothing about TLS, unsealing, AppRole or audit.

The result line says that the supplied executable passed. It is evidence about
OpenBao only if you established that the executable is an OpenBao release. This
check has not been run against one.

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
  environments of the tools it starts, errors, and captured output. Output is
  shown only after it has been checked.

If a value appears, the run fails and names the place but withholds the text.
`test_service.py` briefly writes the pair to an owner-only scratch directory,
because the service reads files.
