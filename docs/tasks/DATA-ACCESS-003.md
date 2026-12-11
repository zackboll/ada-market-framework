# DATA-ACCESS-003 — Normalized export and development SQLite import

- Starting commit: `937df42aea225687c66330454354f1f8e0e29209` (reviewed `origin/main`).
- Starting tree: `f698d98951ecc6e9f8fd24ee009bef1ba4318f27`, clean.
- Previous documentation and operator qualification preserved in the merged
  [DATA-ACCESS-002 documentation PR](https://github.com/zackboll/ada-market-framework/pull/12)
  and its [operator acceptance record](DATA-ACCESS-002.md#operator-only-authenticated-acceptance).
  The operator reported three historical SIP symbols, twelve exact observations,
  one HTTP attempt, original archive validation, repeat import, and post-reboot
  unprivileged access. No private archive or qualification database was opened
  for this task.
- Security disposition: `OPERATOR_ACCEPTED_SHARED_DEVELOPMENT_IDENTITY`. This is
  procedural separation, not a boundary against an agent with administrative
  authority. This work does not authorize deployment, authenticated requests,
  or normalized disclosure. Credentials and production artifacts were not used.

## Design

- Protocol v1 framing and status/collect/legacy export remain supported.
  `export_dataset` is a distinct operation under the same export opt-in. See
  [schema and identity](../data-access.md#normalized-dataset-export-schema-1).
- The service's verified archive view takes metadata and CSV from the same checked
  buffers. No second parser, upstream request, or private archive disclosure.
- `Market.Data_Access.Client` transports one request. `Market.Data_Access.Exports`
  encodes/validates the envelope and provenance and reuses `Market.Fixtures` and
  `Market.Bars` for exact CSV. `market_storage_export.gpr` adds a backend-neutral
  adapter; `market-storage import-export` opens its explicitly selected DB only
  after validation. No Python or provider network client in the import executable.
- Storage schema v1 is unchanged. Canonical export provenance hashes separately
  from the original manifest. Original and export provenance coexist without
  duplicating observations. One conflict rolls back the whole new dataset.

## Reproduce synthetic checks

Use the [pinned Alire setup](../../README.md#build-with-alire-recommended). Run:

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
alr exec -- make test-export-import
alr exec -- make test-frontend
git diff --check
```

`test-export-import` runs TLS collection, verified export, actual CLI imports,
independent SHA-256/SQLite oracles, maximum-sized export, denial, corruption,
restart/idempotency, mixed provenance, conflict and malformed wire cases.
Set `MARKET_TEST_LEGACY_BIN` to a directory containing the reviewed baseline's
`market-data-service-tls-test` and `market-data-request` to also test actual old
binaries. Build them from the starting commit with `make test-data-access` in
the pinned Alire environment. Only the isolated TLS composition is used for
collection. Hosted CI also checks legacy protocol shapes and old-service
rejection without fetching a historical executable.

For the [systemd/DAC guest harness](DATA-ACCESS-001.md#reproduce-the-synthetic-checks),
also copy `build/bin/market-storage` and install SQLite 3.37+ in the disposable
guest. Enable export **only in this guest** as the harness does. No guest network
other than loopback; no host service, credential store or private data mounts.
See the [administrator upgrade/rollback checklist](../deployment/marketdata-service.md#upgrade-for-normalized-dataset-export).

## Candidate results

- Local matrix passed with Alire 2.1.1, selected `gnat_native=14.2.1` and
  `gprbuild=25.0.1`, and unchanged dependency versions. Both Chromium tests
  passed. The old CLI worked with the new service; the new importer rejected the
  actual old service without falling back and imported a pre-upgrade archive
  after restart with the upgraded synthetic service.
- Maximum synthetic round trip: 3,000 rows, ten 32-byte symbols, maximum
  supported source numeric widths, and 256-byte build identifier. The JSON
  payload was 511,195 bytes (excluding the four-byte frame header), below
  1,048,576. All five scaled integer values in every row matched the independent
  oracle; the small two-page case also matched exact historical Ada CLI queries.
  There were no upstream connections or HTTP attempts during export.
- Disposable Debian 13 systemd/KVM, no NIC: encrypted startup with export off,
  plaintext synthetic TLS collection, credential/state DAC and client immutability,
  denied export, authorized import, repeat import after restart, and exact SQLite
  values passed. The guest is not evidence of workstation deployment.
- Candidate ELF audit: `market-data-service`, `market-data-request`, and
  `market-storage` embedded only `/usr/lib`; clean-environment dependencies
  resolved to system libraries. Only the service linked libcurl; only the
  storage CLI linked SQLite. Operators must repeat the trusted build, hash and
  dependency checks on their actual installation.

## R1 — Integration with the DATA-ACCESS-002 documentation

R1 merges reviewed `main` at `4cd140fbda547e63dce125cb4131185e5603e129`
(PR #12) into the published feature branch without rewriting prior HEAD
`88469d705b7e5a849f62bb498d8c9c2eec2c96be`. The only unmerged file was
`docs/data-access.md`: the accepted shared-identity limitations and authorization
rules were retained, and the earlier proposal was replaced by the implemented
normalized export contract. The administrator guide retains the trusted upgrade
and rollback steps and now audits the normal linker output, without a manual
storage-only relink. The DATA-ACCESS-002 record distinguishes historical build
evidence from the later export implementation and retains the operator's result.

All tracked paths outside these four documentation files are identical to the
previously qualified HEAD. The full local regression matrix above passed again,
including both data-access targets, actual baseline binary compatibility, and
Chromium. The final HEAD/tree, guest requalification and hosted checks are
recorded on [PR #13](https://github.com/zackboll/ada-market-framework/pull/13).