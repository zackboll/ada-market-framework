# WEB-005B — Graphical historical collection and import

Started on `feature/web-005b-graphical-collection` from clean `origin/main` at
`7c38e981cd296938bed7704c0f319168844d06ca` (WEB-005A PR #16), tree
`c9a7739c44b1d7b44834d9296856a1ac4b188175`. No dependency, toolchain, SQLite
schema or installed-service protocol change. No production service, provider
credentials, archives, or downloaded data were used. The shared development
identity limitation remains an engineering disposition, not authorization.

## Design and verification

- The standalone Sparrow 1.0.0 probe confirmed buffered fixed-length POST
  dispatch, 413 above 2 KiB, 400 on contradictory lengths and 405 for GET/HEAD
  on a POST-only route. It also confirmed that Sparrow accepts chunked bodies
  and identical duplicate lengths. The application therefore checks header
  multiplicity, requires canonical Content-Length and rejects all transfer
  encoding or Expect in the handler. Sparrow may buffer a bounded chunked body
  or send a provisional `100 Continue` before the handler rejects it; neither
  can dispatch a collection. Application responses close the connection and
  no trailing/pipelined request is dispatched. A short body cannot reach the
  handler as a complete request.
- A protected Ada coordinator owns one current job and bounded admission
  ledger. Its worker performs typed IPC and owns the normalized import writer.
  The historical worker retains its original read-only connection. Unverified
  completion is unknown, requires operator reconciliation, and is not retried.
- The embedded frontend requires a separate in-memory collection unlock and
  explicit confirmation. Import is a second action. No browser field controls
  paths, limits or service policy. No alternate historical identity is selected
  when availability is refreshed. Details: [collection terminal](../collection-terminal.md).

## Reproduce

Use the pinned Alire environment and frontend tools. Run serially so system
and Alire GNAT builds do not compete for shared object files:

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
alr exec -- make test-history-web
TEST_FIREFOX=1 alr exec -- make test-frontend
TEST_FIREFOX=1 alr exec -- make test-history-terminal
TEST_FIREFOX=1 alr exec -- make test-collection-terminal
git diff --check
```

Firefox is optional locally; hosted CI uses the pinned Chromium. The new
target runs an isolated TLS service for end-to-end import, scripted Unix peers
for lost/malformed replies, an independent Python Decimal/SQLite oracle, and
the actual embedded terminal under Playwright. The SQLite interposer checks
distinct task ownership and a locked historical reader snapshot during import
opening and commit. Binary dependencies and embedded bytes are checked without
adding production instrumentation. Retained job recovery is process-local;
deployment, actual collection/disclosure and remote access are not qualified.

## Local evidence

- The existing regression targets passed with unchanged pins (Alire 2.1.1,
  GNAT 14.2.1, GPRbuild 25.0.1, Node 22.23.5, npm 10.9.9, Playwright 1.65.2).
  Optional old binary compatibility and root-only foreign ownership scenarios
  were not run locally. Both browser engines passed the synthetic and historical
  terminal suites.
- The collection workflow passed in Chromium and Firefox against the embedded
  executable and isolated TLS service: one explicit provider attempt, concurrent
  historical reads, browser Lock/reload, export denial, fixture-only export
  authorization, database contention, exact import and identity-preserving
  chart refresh. The same-process lock test reached commit while the historical
  snapshot was held, observed `database_busy` and no new rows, then verified the
  old and new read snapshots across the explicit retry.
- Symbol/link audits verified that only the collection executable links the
  local IPC client and none of the web executables links libcurl or the provider
  collector/service worker. Four embedded collection assets total 223,429 bytes
  (largest 199,301), below the existing 524,288/393,216-byte budgets.
- [Invented workflow screenshot](../images/web-005b-collection-terminal.png).
  The delivery PR records the final commit/tree and hosted checks.