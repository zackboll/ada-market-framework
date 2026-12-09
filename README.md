# Ada Market Framework

An Ada-first foundation for personal market-data research. The first provider
will be Alpaca, beginning with historical bars for US-listed stocks and ETFs.
The framework is intended to remain independent of a particular data provider,
strategy implementation, GUI, or brokerage account.

## Current status

**Bootstrap implemented; authenticated Alpaca collection is the next task.**

This repository currently provides:

- A reusable Ada library with distinct decimal price and volume types.
- An immutable-through-the-public-API bar value with checked OHLC, symbol,
  UTC timestamp, and source/feed/adjustment fields.
- A streaming CSV inspector that rejects malformed rows, mixed provenance,
  duplicate bars, and non-increasing timestamps within an instrument.
- A loader for small datasets that preserves input ordering.
- A command-line inspector, invented fixtures, and offline regression checks.
- Direct Debian and Alire builds that require no provider credentials.

The bootstrap does not download data, access an account, place orders, run a
strategy, or display a GUI. It establishes a small tested boundary before
adding authenticated HTTP and vendor JSON decoding.

## Build with Alire (recommended)

Alire manages the compiler/build-tool environment and future Ada dependencies.
The existing GPR projects remain the source of build settings. The tested
baseline is GNAT 14 with Ada 2022; there are no external Ada library dependencies
yet. Toolchain selection is explicit rather than a crate dependency.

Install **Alire 2.1.1** from its
[official release](https://github.com/alire-project/alire/releases/tag/v2.1.1)
and put `alr` on your `PATH`. On an x86-64 Debian workstation:

```sh
sudo apt-get update
sudo apt-get install --no-install-recommends ca-certificates curl git make unzip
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
supported alternative below.

Clone the repository, or enter your existing checkout, then select a toolchain
for this project and build:

```sh
git clone https://github.com/zackboll/ada-market-framework.git
cd ada-market-framework
alr toolchain --select --local gnat_native=14.2.1 gprbuild=25.0.1
alr build
alr exec -- make test
alr run --args="inspect tests/fixtures/synthetic_bars.csv"
```

These toolchain versions are also selected in CI. The first selection downloads
tools and needs network access. Tests
use only local synthetic fixtures. `alr exec -- make test` exposes the selected
tools to the Makefile; plain `make test` uses tools already on your shell's
`PATH`. Alire does not globally add its managed toolchains to that path.

The manifest exposes `market_framework.gpr` and `market_cli.gpr`. A future
private application should explicitly `with "market_framework.gpr";` in its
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

## First implementation task: Alpaca historical bars

Read [ALPACA-001](docs/tasks/ALPACA-001.md), which is written as a task for Cline
or another contributor. Its input is the non-secret
[example request](examples/alpaca-request.json).

The proposed first download is daily AAPL, MSFT, and SPY bars for January 2-5,
2024, with explicit SIP feed, raw prices, USD, and a fixed symbol-mapping date.
These instruments are engineering examples. The endpoint is the market-data
API, not an account or order endpoint.

The task first implements parsing, pagination, failure handling, and completed
dataset output using invented responses. Then it adds the HTTPS transport. A
real download is a separately reported manual integration check using locally
configured credentials; neither public CI nor repository setup needs a key.
The task document links the official Alpaca contract and access documentation.

Suggested instruction to paste into Cline:

```text
Implement docs/tasks/ALPACA-001.md in this repository. Read AGENTS.md and README.md
first. Preserve make test. Keep all automated checks offline with synthetic
responses, and keep credentials and downloaded data outside Git. Complete the
Ada collector and its tests, then report exactly what was verified. An
authenticated Alpaca download must remain explicitly unverified unless it was
separately requested and actually performed with locally configured credentials.
```

## Dataset contract and current limits

The small CSV format is documented in
[`Market.Bars`](src/market-bars.ads). It has an exact ten-column header, no quoted
fields, UTC whole-second timestamps, and at most eight fractional decimal
places. Unsupported precision is rejected rather than silently rounded. Prices
must be positive; volume must be nonnegative. Both types currently have a
maximum magnitude of `9,999,999,999.99999999`.

This is a normalized bootstrap interchange format, not a general CSV parser
or an Alpaca response format. Alpaca JSON parsing belongs in its future adapter.
Provider precision and quantity range must be checked explicitly there.

The inspector checks record validity and per-symbol ordering. It does not
establish that all exchange sessions are present, infer a bar's timeframe,
verify data entitlement, or certify point-in-time backtest correctness.
The current schema does not yet include timeframe, currency, or a full retrieval
manifest; ALPACA-001 must preserve those details along with request symbols and
the symbol-mapping date in its dataset provenance. Stable instrument identifiers
are deferred. No trading simulator is implemented.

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
