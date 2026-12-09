# INFRA-001 — Ada HTTPS client dependency qualification

**Selection:** retain system libcurl. Neither Ada candidate meets the mandatory
transport contract. Neither is in the production graph. See the
[HTTPS transport guide](../https-transport.md) for the baseline and the resulting
credential, connection and runtime ownership policies.

## Baseline and tools

Fetched `origin/main` at `af64c04d0c4c2d68d38d0664c0ca9f7970031321` (merged PR #7).
Before changes, direct Debian `make test` and `make demo` passed (43 Ada core
checks, CLI checks, four invented bars across two symbols). The host did not
have SQLite development headers, so the full Alire baseline ran in an isolated
Debian 13 x86-64 container: build, the same core suite, 465 fake Alpaca checks
plus native receipt/verifier/CLI, SQLite storage, 77 synchronization checks
plus CLI/SQLite, and seven web test groups all passed.

Qualification used Alire **2.1.1**, GNAT Native **14.2.1** (binary banner
14.2.0), and GPRbuild **25.0.1** (banner 25.0.0, 2025-05-16). Verified the
effective Alire executable paths. In a fresh environment, setting only Alire's
local default initially resolved GNAT Native 16.1.0; the baseline and Sparrow
probe were rebuilt and retested with the effective 14.2.1 toolchain after
setting the default and updating the solution. Native versions in the
container: libcurl **8.14.1** (OpenSSL, threaded resolver), OpenSSL **3.5.10**,
SQLite **3.46.1**. No operator credentials, datasets, databases or accounts
were used. No request was sent to Alpaca.

## Capability matrix

**T** = supported and tested; **S** = supported by source inspection only;
**N** = unsupported as-is; **Q** = requires additional qualification. The
libcurl column applies to the retained adapter; baseline exceptions are noted.
For UtilAda, the default build failed under GNAT Native 14.2.1; the high-level
runtime results use its documented GPR scenario `UTIL_TIME_64=no`.

| Requirement | libcurl wrapper (baseline → retained) | Sparrow Client 1.0.0 | UtilAda Curl 2.9.0 |
| --- | --- | --- | --- |
| Compiles with qualified compiler | T | T; solves alongside production Sparrow components | T with `UTIL_TIME_64=no`; default N |
| Fixed HTTPS GET and auth headers only | T (fixed production composition by inspection; wire contract loopback) | T for HTTPS GET and custom headers; fixed URL would be app policy | S; app must supply fixed URL and headers |
| Chain, hostname and expiry | T | T on DNS hostname | T untrusted chain; Q hostname and expiry |
| No proxy, redirect, hidden HTTP/2 retry | T on wire; fresh handles and HTTP/1.1 forced | T proxy and redirect; S HTTP/1.1 and fresh connection | N ambient proxy and no explicit HTTP/1.1 control; S no redirect by default |
| No credential trace / reject TLS key logging | T; no key-log creation, output or archive disclosure in controls | N does not reject `SSLKEYLOGFILE`; test observed no file; malformed input messages can include input | N logs URLs and debug response headers; Q TLS keylog controls |
| Millisecond connect and request deadlines, including delayed DNS | Baseline N on tested threaded resolver shutdown; retained T with `QUICK_EXIT`, including stalled TLS | N synchronous resolver exceeded deadline; millisecond settings alone insufficient | N; 100 ms became zero (no total timeout); DNS behavior Q |
| Bounded body during transfer; binary and framing | T sized, chunked, EOF, NUL, exact/over, incomplete, malformed and streaming abort | T decoded-body cap, tested all three framing modes and binary; S bounded read-ahead and amortized allocation beyond the logical cap | N no receipt cap; accumulated 128 KiB unconditionally; binary/framing Q |
| Aggregate 64 KiB header budget including interim blocks | T (single-block exact/over and aggregate) | N per-head limit; two 40,000-byte interim heads accepted | N no app cap |
| Duplicate retry fields, huge values, final-block hints | T | N first-value accessor makes duplicates indistinguishable; huge values Q | S field iteration; duplicate/large/interim behavior Q |
| Typed TLS vs transient vs oversized; retain interrupted error status | T with selected numeric `CURLcode` classification | N one `Request_Error`; partial 429 throws, with no supported interrupted-status contract | N one `Connection_Error`; get status follows the successful perform check |
| Stable credential snapshot and response/path protection | T (Ada; the baseline used independent environment reads) | Would require app policy; not required to qualify once disqualified | Would require app policy; not required to qualify once disqualified |
| Concurrent ownership and cleanup | T four independent Ada clients with overlapping requests and repeated recovery | S per-exchange cleanup; concurrent runtime Q | Q high-level lifetime; low-level API not available to normal consumer |

## Upstream evidence

**Sparrow Client, MIT** — Alire resolves [commit `0ae415da`](https://github.com/michael-hardeman/sparrow/tree/0ae415dade34b1ae5e9a932459a958f530fa3a49).
The isolated manifest includes the production dependency constraints: Client,
Core, Crypto, IO, JSON, HTTP and SQLite all resolved to **1.0.0**, with the same
native crates listed above. No production crate settings were changed to build it.

- `sparrow_client/src/sparrow-client.adb:232–276`: a connect budget is computed
  before `Resolve_All`; `sparrow_io/src/posix/sparrow-io-sockets.adb:95–142`
  calls blocking `getaddrinfo` without any deadline. The test shim slept 1 s at
  that boundary: a 300 ms request returned `Request_Error` in 1.006 s. A separate
  injected name-not-found also raised `Request_Error`.
- `sparrow-client.ads:9–11,76` and `sparrow-client.adb:397–474`: TLS rejection,
  connection refusal, incomplete HTTP 200/429, malformed framing and cap
  rejection are not distinct public outcomes. Exception text is not a stable
  classification API. TLS lives in
  `sparrow_crypto/src/sparrow-tls.adb:247–278,330–357` (peer trust and host check).
- `sparrow-client.adb:19–20,320–369,395–479`: one 64 KiB head limit, no aggregate
  charge across interim responses. Sized bodies are checked before reading over
  the declared limit, EOF receipt is checked on each read, and the chunk decoder
  bounds decoded content and framing work. The 16 KiB buffer reserve/read-ahead
  and doubling in `sparrow_core/src/sparrow-buffers.adb:105` mean allocated
  capacity need not equal the configured maximum; oversize is not checked only
  after buffering a whole hostile response. Exact/plus-one, interim, oversized
  head, incomplete and malformed cases were exercised over TLS.
- `sparrow-client.adb:498–510` and `sparrow-client_wire.adb:382–390`: the
  public accessor hides duplicates; both retry fields gave identical values
  with and without a conflicting field. A dependency-private child could reach
  parsed header bookkeeping but would couple production to private layout and
  still would not fix DNS or expose stable typed errors. No child was added.

**UtilAda Curl, Apache-2.0** — Alire resolves `utilada_curl=2.9.0` and
`utilada=2.9.0`, both at [commit `bd635f55`](https://github.com/stcarrez/ada-util/tree/bd635f55729b99ca1d2633fb487fe17f935e7d6b),
plus system libcurl 8.14.1. `utilada_base.gpr` selects
`util-dates-to_ada_time_64.adb` by default, which references GNAT runtime
conversion APIs absent on the qualified compiler. The existing
`UTIL_TIME_64=no` switch compiled without changing upstream sources.

- `curl/src/util-http-clients-curl.adb:39–49,83–119,144–189,561–573`:
  `Check_Code` raises general `Connection_Error`; GET gets status after
  successful transfer, logs the URL at INFO and headers at DEBUG, and the
  callback appends the body with no application cap. Timeout is converted to
  whole seconds. A 100 ms configured timeout returned HTTP 200 after 0.756 s
  on plain loopback; 131,072 bytes were accumulated. TLS untrusted-chain
  rejection was tested without modifying system trust.
- `curl/src/util-http-clients-curl.ads:12–54,132–210`: only `Register` is
  public. Compiling the negative control from a normal Ada unit rejected
  `CURL`, `Curl_Easy_Init` and `Curl_Easy_Cleanup` as invisible. The private
  bindings have typed varargs wrappers but a response-specific callback
  pointer and only `CURLE_OK` defined. The private `…-constants.ads` lacks
  millisecond, verification, HTTPS-only, proxy, separate header callback and
  quick-exit options. Reaching them via a child and adding more bindings would
  increase coupling and the dependency graph without providing the contract.

## Reproduce the isolated probes

Install the README prerequisites. Run from the repository root (the global
toolchain selection is for the isolated qualification account/container):

```sh
set -eu
tests="$PWD/providers/alpaca/tests"
probe=$(mktemp -d)
trap 'rm -rf "$probe"' EXIT
cp -R "$tests/probes/." "$probe/"
alr -n toolchain --select gnat_native=14.2.1 gprbuild=25.0.1
for candidate in sparrow utilada; do
  (
    cd "$probe/$candidate"
    alr -n toolchain --select --local gnat_native=14.2.1 gprbuild=25.0.1
    alr -n update
    alr -n with --solve
    alr -n exec -- which gnat gprbuild
    alr -n exec -- gnat --version
    alr -n exec -- gprbuild --version
    if [ "$candidate" = utilada ]; then
      UTIL_TIME_64=no alr -n build
    else
      alr -n build
    fi
  )
done
cc -std=c11 -Wall -Wextra -Werror -shared -fPIC "$tests/https_resolver.c" -o "$probe/resolver.so" -ldl
PYTHONPATH="$tests" python3 -B "$probe/test_candidates.py" sparrow \
  "$probe/sparrow/bin/sparrow_probe" --resolver "$probe/resolver.so"
PYTHONPATH="$tests" python3 -B "$probe/test_candidates.py" utilada \
  "$probe/utilada/bin/utilada_probe"
(
  cd "$probe/utilada"
  # Expected: CURL and Curl_Easy_Init/Cleanup are not visible.
  ! UTIL_TIME_64=no alr -n exec -- gprbuild -p -P utilada_probe.gpr low_level_probe.adb
)
```

Resolution/build may fetch public crates; the resulting probes and all runtime
regressions use only loopback and synthetic input. Probe code is not imported
by production or needed in CI.

## Regression and delivery

The original public `Client`, `Check_Environment` and `Get` profiles remain;
one overload binds preflight to a client. The collector and sync interfaces
remain unchanged. Physical production C lines (including blanks/comments):
HTTPS **213 → 179**; whole repository **447 → 413**. Ada-to-C HTTPS imports
**3 → 2** (curl init and fetch; credential reads/search removed). The three
filesystem imports remain unchanged (**6 → 5** project-owned C entry points
overall).

The clean direct `make test` and `make demo` passed. With the qualified tools,
`alr build` and `alr exec -- make` for `test`, `test-alpaca` (New York TZ),
`test-storage`, `test-sync` (New York TZ), `test-web`, and `test-https` all passed,
as did `git diff --check`. The Debian core lane stays dependency-independent.
The new Alire CI check runs native receipt tests and seven offline HTTPS groups,
including an interrupted 429, collector retry,
encoded pagination, and byte-exact raw publication. See the
[HTTPS guide](../https-transport.md#loopback-qualification) for remaining
qualification limits.

The HTTPS tests and both compiled dependency probes also passed in a Linux
network namespace with only loopback enabled.