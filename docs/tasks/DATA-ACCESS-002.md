# DATA-ACCESS-002 — Deployment and authenticated market-data qualification

**Delivery: `AUTHENTICATED_QUALIFICATION_PASSED` (operator-reported).** The
operator qualified the installed service on the workstation outside agent
execution. The engineering checks below are separate from that qualification.

**Security disposition: `OPERATOR_ACCEPTED_SHARED_DEVELOPMENT_IDENTITY`.**
The restricted-development-identity qualification did **not** pass. The editor
and agent share the operator identity, so the workstation does not enforce an
administrative isolation boundary against a malicious or compromised agent.
The operator accepted that limitation for engineering without a second
development account, editor, checkout or toolchain. The dedicated service UID,
root-controlled credentials and installation, restricted socket, fixed historical
endpoint and persistent budgets remain required. The agent does not provision
credentials, run privileged commands, install or upgrade the service, or make
authenticated requests. The operator runs the acceptance below outside agent
execution. Future authenticated agent use still needs a separately verified
restricted execution boundary and explicit authorization.

See the [administrator checklist](../deployment/marketdata-service.md) and the
[client contract](../data-access.md). Hosted CI remains
synthetic and credential-free; the deployment workstation is not a CI runner.

## Source and build identity

- Refreshed `origin/main`: `937df42aea225687c66330454354f1f8e0e29209` (PR #11).
- Clean candidate Git tree: `f698d98951ecc6e9f8fd24ee009bef1ba4318f27`.
- Alire 2.1.1, `gnat_native=14.2.1` and `gprbuild=25.0.1` (effective toolchain
  paths verified; binaries report GNAT 14.2.0 and GPRbuild 25.0.0). Sparrow
  core, crypto, HTTP, I/O, JSON and SQLite all resolved to 1.0.0. System
  libcurl 8.14.1, SQLite 3.46.1, OpenSSL 3.5.10, glibc 2.41. Direct-build
  checks used the Debian GNAT/GPRbuild packages; production candidates used
  the pinned Alire toolchain from clean build outputs.
- Trusted commit/tree and artifact hashes: **not yet recorded by the operator**.
  Independently build and inspect as described in the administrator guide.
  Candidate hashes identify tested bytes, not privileged installation inputs
  or expected identical builds across filesystem paths and environments.

| Candidate artifact | SHA-256 |
| --- | --- |
| `market-data-service` | `0650fbdb530a1368d055c7486c3534e2541446661fceca3eaeba72ed47299ad9` |
| `market-data-request` | `665d209bc672ce6c3e493e32520e01f6e62f87d764b324cab02b42f0ab16d6d8` |
| `market-storage` (operator procedure relink) | `a080721bf1653c8dc6c65c3492383e3469ea6472fb0f7125e695546fb45809c2` |
| `deploy/systemd/marketdata.service` | `9b58d2d88eef98159c42dbccff0d5d9b0e9175b66113d33ed655897bc5a65f28` |
| `deploy/systemd/policy.json` | `3d88be83933394959e94c21fbec2265de039c7a451e641babd55df9a00751f94` |

### Historical candidate runtime dependency audit

This audit and the hashes above describe the DATA-ACCESS-002 candidate. For
DATA-ACCESS-003 builds the permanent storage CLI linker configuration
supersedes the manual relink. Follow the current
[review and staging procedure](../deployment/marketdata-service.md#review-and-stage)
and audit the normally linked artifacts.

All three x86-64 ELF candidates use `/lib64/ld-linux-x86-64.so.2` and embed only
`DT_RPATH=/usr/lib` after the documented storage-only relink. The default
`market-storage` link was **not** suitable for this procedure because it embedded
paths into build outputs and the Alire cache. No repository build profile was
changed. The service directly links `libcurl.so.4` and `libc.so.6`; the client
only `libc.so.6`; storage `libsqlite3.so.0` and `libc.so.6`. All directly list
the loader as well. Storage resolves `libm.so.6` transitively. The service's
remaining `ldd` closure (excluding the kernel vDSO):

```text
libnghttp3.so.9 libnghttp2.so.14 libidn2.so.0 librtmp.so.1 libssh2.so.1
libpsl.so.5 libssl.so.3 libcrypto.so.3 libgssapi_krb5.so.2 libldap.so.2
liblber.so.2 libzstd.so.1 libbrotlidec.so.1 libz.so.1 libunistring.so.5
libgnutls.so.30 libhogweed.so.6 libnettle.so.8 libgmp.so.10 libkrb5.so.3
libk5crypto.so.3 libcom_err.so.2 libkrb5support.so.0 libsasl2.so.2
libbrotlicommon.so.1 libp11-kit.so.0 libtasn1.so.6 libkeyutils.so.1
libresolv.so.2 libffi.so.8
```

No unresolved library or resolution outside the system library directories.
Resolved libraries, the explicit search directory, checked loader cache/config
and their parents were root-owned and not directly writable by the unprivileged
session. This did not exercise delegated privileges or verify installed artifacts,
unit drop-ins, or trust stores. The operator repeats the broader audit on the
actual deployment. No test-only destination or fixture is to be installed.

## Candidate regression

All commands passed in a minimal environment with only loopback networking.
The network namespace kept this run offline; it was not an agent containment
boundary. `alr` was invoked non-interactively. No real credentials, observations
or systemd installation were needed. The full matrix is:

```sh
make test
make demo
alr build
alr exec -- make test
TZ=America/New_York alr exec -- make test-alpaca
alr exec -- make test-storage
TZ=America/New_York alr exec -- make test-sync
alr exec -- make test-web
alr exec -- make test-https
alr exec -- make test-filesystem
alr exec -- make test-data-access
git diff --check
```

- Seven data-access integration groups passed: production-binary local status
  and credentials/validation negatives; loopback TLS collection, rotation and
  export verification; timeout/busy handling, pagination, retry/byte bounds,
  persistent rate limits and archive capacity; worker lifecycle, shutdown/socket
  removal and restart; executable dependency and listener checks.
- The documented `market-storage` relink passed the SQLite integration suite.
  An additional synthetic loopback archive-to-SQLite round trip passed with
  one observation in one full series, exact OHLCV, an in-range and an empty
  out-of-range query, and repeat import `already_imported`. Test archives and
  the temporary database were not retained. No frontend qualification was
  required: no shared code, profiles or CI workflows changed.
- **Systemd/DAC guest qualification not rerun.** The matching source tree has
  prior Debian 13 guest evidence in [DATA-ACCESS-001](DATA-ACCESS-001.md#qualification-results).
  That is separate from this candidate run. The operator must run guest checks
  for the selected trusted build before real provisioning, including the
  exact policy/client identity and restart checks in the administrator guide.
- **No agent-run workstation acceptance.** The candidate engineering checks
  did not inspect or change installed credentials, binaries, the unit, archives
  or rate ledger. The separate operator-reported result is recorded below.

## Operator-only authenticated acceptance

1. Complete the guest and workstation checklists, accept the actual deployment,
   provision dedicated paper credentials privately and confirm historical SIP
   entitlement and no live keys. At `OPERATOR_AUTHORIZATION_REQUIRED`, do not
   collect until separately authorized. Do not treat paper keys as data-only.
2. Outside agent execution, as an approved client, submit **once** through the
   installed client and default socket:

   ```sh
   /usr/local/bin/market-data-request collect \
     --symbols AAPL,MSFT,SPY --start 2024-01-02 --end 2024-01-05 --asof 2024-01-05
   ```

   Expect `completed`, 3 requested, 3 received, 0 missing, 12 observations,
   one opaque run ID and 1–10 HTTP attempts within the collection budget.
   Keep the actual run ID private. If the result fails or is ambiguous, record
   the sanitized category and counts/timing if available. Do not automatically
   retry, change the request or feed, or check account/trading endpoints. A
   lost reply may still have published an archive; the operator checks privately.
3. The operator verifies and imports the exact completed service-owned `run-*`
   with the reviewed `market-storage` tool. Use a trusted operator session
   with existing administrative read access; never broaden archive access or
   run the tool in the agent session. Leave the archive unchanged. Create a
   fresh `0700` qualification directory and new database outside all Git
   worktrees; use `umask 077` and no personal database. With private absolute
   paths in `storage`, `db` and `run_dir`, run:

   ```sh
   "$storage" init --db "$db"
   "$storage" import --db "$db" --dataset "$run_dir"
   "$storage" summary --db "$db"
   "$storage" series --db "$db"
   "$storage" import --db "$db" --dataset "$run_dir"
   ```

   The importer checks exact inventory, manifest structure, recorded file
   hashes, raw-to-normalized equality and full series identity before its
   transaction. Privately compare the SHA-256 of the original manifest to the
   single stored `datasets.digest` (e.g. via a read-only SQLite query after the
   importer closes). Expect `imported` with 12 new bars, one dataset, 12 bars,
   three series and three symbols; repeat must return `already_imported` with
   zero new bars and unchanged counts.
4. For each expected symbol, run a bounded `market-storage query` as in the
   [storage guide](../storage.md#cli-and-zacks-local-import), specifying all
   series fields (`alpaca`, symbol, `sip`, `raw`, `1Day`, `USD`, `2024-01-05`).
   Use `2024-01-02T00:00:00Z` through `2024-01-05T23:59:59Z`; expect four bars
   each and zero for a disjoint range. In the owner-only directory, capture
   `--csv` privately and compare every symbol/timestamp and all five decimal
   OHLCV values to the already-verified archive CSV, with exact decimals or
   canonical CSV comparison (no floats). Report only pass/fail and counts.
   Do not share DBs, payloads, manifests, paths, identifiers or runtime logs.

The operator reported one HTTP attempt, three symbols and twelve historical SIP
observations. Original archive verification, SQLite import, repeat-import
idempotency and exact preservation of all twelve OHLCV observations passed.
Service restart and post-reboot unprivileged client access also passed. The
agent did not inspect the private run, qualification database or credentials.
Authenticated incremental synchronization remains deferred. Keep normalized
export disabled until the operator separately authorizes the data scope and
confirms provider data-use conditions. The later
[DATA-ACCESS-003 importer](DATA-ACCESS-003.md) was qualified synthetically and
requires a separately accepted service upgrade; it was not part of this
authenticated qualification.