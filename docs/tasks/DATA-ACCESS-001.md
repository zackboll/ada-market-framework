# DATA-ACCESS-001 — Credential-isolated local service

## Scope and baseline

Started from fetched `origin/main` at `7f1a2b04430823e3aba7ec53df304dea5f3cd481`
(merged PR #10). Baseline Debian `make test`/`make demo`, pinned `alr build`, and
core, Alpaca, storage, sync, web, HTTPS and filesystem regressions passed before
implementation. Dependency and toolchain constraints are unchanged: Alire
2.1.1, GNAT Native 14.2.1, GPRbuild 25.0.1, Sparrow 1.0.0 and system libcurl.

GNAT.Sockets supplies Unix streams, nonblocking I/O, selectors and `CLOEXEC`;
Sparrow JSON reads the wire and policy objects. A small Linux/glibc helper
provides flock, worker process/reaping/watchdog, socket mode and archive
accounting primitives not furnished by those Ada interfaces. There is no new
dependency, HTTP stack, TCP listener, shell execution, or runtime destination
override. A re-exec worker runs the existing `Alpaca.Collector`, work budget,
HTTPS, filesystem and offline archive verifier (no second collector).
Binary checks confirm the client links neither provider nor libcurl/SQLite,
and both installed executables use only `/usr/lib` as their embedded loader
path, not the checkout or Alire's implicit `LD_RUN_PATH`.

See [protocol and policy](../data-access.md) and [administrator procedure](../deployment/marketdata-service.md).
No real credentials or data were used and no production deployment was made.

## Reproduce the synthetic checks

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

Hosted CI runs the unprivileged synthetic suite; the only overridden production
unit in its loopback executable is the fixed HTTPS destination body. The test
uses the real wire, TLS transport, file snapshots, worker process and archive
format, plus production-binary no-network negative controls. Existing HTTPS
regressions cover TLS/DNS timeout, certificate, proxy and redirect behavior.
Never install the test executable in a production unit.

For separate OS qualification, use a **disposable, network-isolated Debian 13
guest with systemd PID 1** and only loopback. After building the tests, copy
only the following paths (preserving relative layout) into the guest:

- `build/bin/market-data-service`, `build/bin/market-data-request`,
  `build/bin/market-data-service-tls-test` (and `build/bin/market-storage` for
  the updated [DATA-ACCESS-003 harness](DATA-ACCESS-003.md#reproduce-synthetic-checks));
- `deploy/systemd/marketdata.service`;
- `services/market_data/tests/test_systemd.py`, `services/market_data/tests/test_data_access.py`,
  `providers/alpaca/tests/https_fixture.py`.

With native runtime dependencies, `python3`, `openssl`, and `nsenter` installed,
run as **guest root only**:

```sh
DISPOSABLE_MARKETDATA_GUEST=yes python3 -B services/market_data/tests/test_systemd.py
```

This script installs a synthetic fixture, creates distinct identities, checks
actual units and file permissions, and exercises both credential modes without
ever printing credential values. Discard the guest afterwards. It is not a
workstation installer and not part of the public hosted job.

## Qualification results

- The full command matrix above passed locally on Debian 13, including seven
  data-access integration groups. The optional frontend passed nine unit,
  three Ada terminal integration, and two Chromium browser tests with Node
  22.23.5 and npm 10.9.9.
- OS isolation passed separately in a disposable Debian 13 x86-64 KVM guest
  (Linux 6.12.121, systemd 257.13, ext4, no NIC, loopback only). Guest root
  provisioned invented credentials; `marketdata` ran the hardened unit,
  `mddev` was an authorized group member, and `mdoutside` was denied. The
  production executable passed encrypted-credential preflight and local
  status without provider I/O. Under a test-only destination and plaintext
  credential drop-in, the same unit restrictions allowed an actual loopback
  TLS collection with the rotated pair. Socket/runtime/state/manifest modes,
  DAC denial of credential and archive reads, denial of `/proc/PID/environ`,
  root-owned executable/config/unit writes, and actual `ProtectHome` denial
  all passed. Shutdown removed the socket and preserved the completed run.
  The minimal guest required normal shared mount propagation for systemd's
  credential mounts; a failed preflight never opened a listener.
- The hosted workflow runs the unprivileged integration groups without secrets;
  use the PR checks for the exact revision's hosted result.

## Limitations and subsequent task

No authenticated SIP entitlement, public DNS/network path, Alpaca data vintage
or real provider behavior was tested here. Deployment and authenticated
operation require a separately reviewed installation and operator authorization
under DATA-ACCESS-002. Authorized clients share a budget, exports are opt-in and
not per-user, and filesystem calls/OS failure can outlast application deadlines.
No power-loss durability or automatically rotated archives are promised.