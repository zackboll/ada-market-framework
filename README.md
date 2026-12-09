# Ada Market Framework

An Ada-first foundation for personal market-data research. The first provider
is Alpaca, beginning with historical bars for US-listed stocks and ETFs.
The framework is intended to remain independent of a particular data provider,
strategy implementation, GUI, or brokerage account.

## Current status

**The core inspector and bounded Alpaca collector are implemented.** The
collector is tested offline; an authenticated Alpaca download has not been run.

This repository currently provides:

- A reusable Ada library with distinct decimal price and volume types.
- An immutable-through-the-public-API bar value with checked OHLC, symbol,
  UTC timestamp, and source/feed/adjustment fields.
- A streaming CSV inspector that rejects malformed rows, mixed provenance,
  duplicate bars, and non-increasing timestamps within an instrument.
- A loader for small datasets that preserves input ordering.
- A command-line inspector, invented fixtures, and offline regression checks.
- A separate `market-alpaca` command for historical daily bars and dataset provenance.
- Direct Debian and Alire builds that require no provider credentials.

Neither command accesses an account endpoint, places orders, runs a strategy,
or displays a GUI.

## Build with Alire (recommended)

Alire manages the compiler/build-tool environment and provider dependencies.
The existing GPR projects remain the source of build settings. The tested
baseline is GNAT 14 with Ada 2022. Toolchain selection is explicit.

Install **Alire 2.1.1** from its
[official release](https://github.com/alire-project/alire/releases/tag/v2.1.1)
and put `alr` on your `PATH`. On an x86-64 Debian workstation:

```sh
sudo apt-get update
sudo apt-get install --no-install-recommends ca-certificates curl git libc6-dev \
  libcurl4-openssl-dev make python3 unzip
(
set -eu
alire_download_dir=$(mktemp -d)
trap 'rm -rf "$alire_download_dir"' EXIT
curl --fail --location --output "$alire_download_dir/alire.zip" \
  https://github.com/alire-project/alire/releases/download/v2.1.1/alr-2.1.1-bin-x86_64-linux.zip
printf '%s  %s\n' \
  09c66bcd8c35dd4b97b72c3d9b76e44caa6964a2db35aba069f396f00f1f64c7 \
  "$alire_download_dir/alire.zip" | sha256sum --check
unzip -q "$alire_download_dir/alire.zip" -d "$alire_download_dir"
mkdir -p "$HOME/.local/bin"
install -m 755 "$alire_download_dir/bin/alr" "$HOME/.local/bin/alr"
)
export PATH="$HOME/.local/bin:$PATH"
alr --version
```

The installation block stops if the download or checksum verification fails.
Keep `$HOME/.local/bin` in your shell's `PATH` for future terminals. Debian 13's
[`alire` package](https://packages.debian.org/trixie/alire) is older than the
version used here; installing `gnat` and `gprbuild` from Debian remains a
supported alternative for the core and inspector below.

Clone the repository, or enter your existing checkout, then select a toolchain
for this project and build:

```sh
git clone https://github.com/zackboll/ada-market-framework.git
cd ada-market-framework
alr toolchain --select --local gnat_native=14.2.1 gprbuild=25.0.1
alr update
alr build
alr exec -- make test
alr exec -- make test-alpaca
alr run market --args="inspect tests/fixtures/synthetic_bars.csv"
```

These toolchain versions are also selected in CI. `alr update` resolves the
dependencies with those selections, including on hosts with a system GNAT.
Toolchain and dependency installation need network access. Tests use only
synthetic responses and never need credentials. Python 3 is used only by the
offline provider tests to cross-check JSON and SHA-256, not by either executable.
`alr exec -- make test` exposes the selected
tools to the Makefile; plain `make test` uses tools already on your shell's
`PATH`. Alire does not globally add its managed toolchains to that path.

The manifest exposes `market_framework.gpr`, `market_cli.gpr`, and
`market_alpaca.gpr`. Only the provider projects use Sparrow JSON 1.0.0 and
system libcurl (7.85+ with asynchronous DNS and system CA certificates).
The provider's small C bindings require Linux/glibc and a filesystem supporting
no-replace rename. See [dependency details](docs/tasks/ALPACA-001.md#dependencies-and-verification).
A future private application should explicitly `with "market_framework.gpr";` in its
GPR file. Local toolchain settings and the generated lockfile stay under the
ignored `alire/` directory. No publication to the Alire community index is
needed to work from this Git checkout.

## Build directly on Debian 13

Install the distribution toolchain once:

```sh
sudo apt-get update
sudo apt-get install --no-install-recommends git gnat gprbuild make
```

Then clone and run the offline example:

```sh
git clone https://github.com/zackboll/ada-market-framework.git
cd ada-market-framework
make test
make demo
```

The project uses Ada 2022. `gprbuild` builds the public library, CLI, and tests
directly; this path does not require Alire. If `make` reports
`gprbuild: No such file or directory`, install the packages above or use
`alr exec -- make test` after selecting an Alire toolchain. Check
`command -v gprbuild` to see whether your shell can find the direct-build tool.

## Expected demo output

The demonstration inspects invented observations:

```text
bars=4
symbols=2
first_timestamp=2026-01-05T14:30:00Z
last_timestamp=2026-01-05T14:31:00Z
source=synthetic
feed=synthetic
adjustment=raw
```

Run the command directly with:

```sh
./build/bin/market inspect tests/fixtures/synthetic_bars.csv
./build/bin/market --help
```

Exit codes are `0` for success, `1` for an invalid/unreadable dataset, and `2`
for invalid command syntax. Successful summaries are written to standard
output; dataset errors go to standard error. `make clean` removes build output.

## Collect Alpaca historical daily bars

`market-alpaca collect --request REQUEST.json --output-dir DIRECTORY` accepts
the [non-secret example request](examples/alpaca-request.json): AAPL, MSFT,
and SPY for January 2–5, 2024. The supported profile is daily (`1Day`), SIP,
raw, USD, ascending, with explicit timestamps and a fixed `asof` mapping date.
Symbols, time window, and bounds are configurable within the
[request contract](docs/tasks/ALPACA-001.md#request-contract). The collector
does not change the feed or dates if your subscription refuses the request.

For an optional manual download, configure `APCA_API_KEY_ID` and
`APCA_API_SECRET_KEY` in your local process environment before running the
following. Use a trusted local credential mechanism; don't paste keys into
command lines, save them in the request file, or enable HTTP/shell tracing.
Use a private local output path outside any Git checkout; never publish the
downloaded data. This example is **not** an automated check:

```sh
(
  set -eu
  umask 077
  run_dir=$(./build/bin/market-alpaca collect --request examples/alpaca-request.json \
    --output-dir "$HOME/private-market-data/alpaca")
  ./build/bin/market inspect "$run_dir/bars.csv"
)
```

The command prints the completed run path on stdout and reports missing
symbols on stderr. An entirely empty result is an error. Invalid command
syntax exits `2`; failed collection exits `1`. Exit `0` means a validated run
was published, not that every symbol or exchange session had bars.

Each completed `run-*` contains `raw/page-000001.json` (and subsequent pages),
the original successful response bodies; `bars.csv`, sorted by symbol and UTC
time; and `manifest.json`, with request settings/bounds, run times, counts,
timestamp ranges, missing symbols, and SHA-256 hashes. No existing run is
overwritten. Only consume final `run-*` directories with a manifest; a crash
can leave a hidden `.incomplete-*` directory. Publication is atomic, but
files/directories are not `fsync`ed and power-loss durability is not guaranteed.

## Dataset contract and current limits

The small CSV format is documented in
[`Market.Bars`](src/market-bars.ads). It has an exact ten-column header, no quoted
fields, UTC whole-second timestamps, and at most eight fractional decimal
places. Unsupported precision is rejected rather than silently rounded. Prices
must be positive; volume must be nonnegative. Both types currently have a
maximum magnitude of `9,999,999,999.99999999`.

This is a normalized bootstrap interchange format, not a general CSV parser
or an Alpaca response format. The Alpaca adapter checks provider precision and
quantity range before using the core model; vendor-only fields remain in raw pages.

The inspector checks record validity and per-symbol ordering. It does not
establish that all exchange sessions are present, infer a bar's timeframe,
verify data entitlement, or certify point-in-time backtest correctness. Daily
timestamps label intervals, not when completed bars first became available.
The manifest holds timeframe, currency, request symbols, and `asof` mapping
provenance, which are not part of the CSV. Stable instrument identifiers and
trading simulation are deferred.

## Public framework and private application

Reusable framework code and synthetic examples belong here. Real strategies,
research, tuning, and account-specific application composition belong in a
separate private repository that depends on this library. Credentials, licensed
market data, account records, and runtime logs remain outside both repositories.

- [Architecture and dependency direction](docs/architecture.md)
- [Privacy and publication rules](docs/privacy.md)
- [Security guidance](SECURITY.md)
- [Bootstrap scope and checks](docs/tasks/BOOTSTRAP-001.md)

New original framework code is licensed under [Apache-2.0](LICENSE).
