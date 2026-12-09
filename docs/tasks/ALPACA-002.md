# ALPACA-002: Authenticated historical data qualification

**Authenticated integration: operator-reported `PASS`; exact tested revision not supplied.**
Zack reported `qualification=PASS symbols=3 bars=12 pages=1 AAPL=4 MSFT=4 SPY=4 sha256=OK raw_csv=OK market_inspect=OK`.
This records his local result, not an independent rerun or qualification of a
specific commit. Automated checks still use invented responses only. The
STORAGE-001 work did not access the downloaded dataset or credentials.
The starting `origin/main` commit after PR #3 was
`fd4a625ee9b85909e649d9efdae3c594517ef651`.

## Fixed request and expected sessions

Use [the checked-in example](../../examples/alpaca-request.json) **unchanged**:
`AAPL`, `MSFT`, `SPY`; `1Day`, SIP, raw, USD, ascending. The inclusive request
window is January 2–5, 2024 in `America/New_York`; `asof=2024-01-05` is a
symbol-mapping date, not a data vintage.

The [Nasdaq 2024 trading calendar][calendar] and [New Year's closure notice][holiday]
show Monday January 1 was closed and Tuesday January 2 through Friday January 5
were regular U.S. equity sessions. Alpaca [labels daily bars][faq]
with the start of the day in New York. In January that is midnight EST (`UTC−05:00`),
not the market open or the time the completed bar became available.

| Trading session (New York) | Expected normalized UTC timestamp |
| --- | --- |
| Tuesday, January 2 | `2024-01-02T05:00:00Z` |
| Wednesday, January 3 | `2024-01-03T05:00:00Z` |
| Thursday, January 4 | `2024-01-04T05:00:00Z` |
| Friday, January 5 | `2024-01-05T05:00:00Z` |

Expect one bar on each date for each symbol: four apiece, twelve overall. A
published run with fewer bars is not a qualification pass.

## Prepare locally (no credentials)

Use a trusted Linux workstation and follow the [Alire setup in the README][build].
From the repository root on the qualification branch, run the offline checks
before introducing credentials:

```sh
alr build
alr exec -- make test
alr exec -- make test-alpaca
```

The provider suite exercises the verifier on invented files produced by the
real collector with fake transport. The verifier uses only Python 3's standard
library and the already-built `build/bin/market` executable.
The start commit and the qualification changes passed all three commands in a
Debian 13 container with the documented Alire toolchain.

## Configure paper credentials and collect

1. Sign in at the [Alpaca dashboard][dashboard] in your own browser. Switch to
   your **Paper** account ([open one][paper] via the paper account selector if needed).
   In the **API Keys** panel, generate a paper API key ID and secret. If Alpaca
   shows the secret only once, retrieve it directly from the dashboard or your
   trusted local secret manager; use a matched pair from the same paper account.
2. Use a private, non-recorded local Bash terminal, not Cline, ChatGPT, CI, a
   shared terminal, or the Alpaca documentation's interactive request console.
   Do not put secrets in command text, request files, `.env` files, shell
   profiles, logs, or Git. Do not enable shell tracing, HTTP tracing, or TLS key
   logging. The collector reads only `APCA_API_KEY_ID` and `APCA_API_SECRET_KEY`
   from its process environment. It contacts `data.alpaca.markets` for market
   data, not the paper order/account endpoint.
3. Choose an absolute private output directory on a trusted local filesystem,
   **outside every Git checkout**, including private repositories and linked
   worktrees. The example assumes `$HOME/private-market-data/alpaca` meets those
   conditions; choose another location if not. The collector resolves symlinks
   and rejects destinations in worktrees. Do not choose cloud-synced or shared
   storage, even if it is outside Git.

From the repository root, run this block yourself in Bash. Enter the two values
only at the hidden terminal prompts. The shell passes them to the collector
only, unsets them before verification, and captures the private run path without
printing it. If collection fails, the verifier does not run.

```bash
(
  set +xa
  set -eu
  umask 077
  ulimit -c 0
  unset APCA_API_KEY_ID APCA_API_SECRET_KEY SSLKEYLOGFILE
  output_dir="$HOME/private-market-data/alpaca"
  IFS= read -r -s -p 'Alpaca paper key ID: ' APCA_API_KEY_ID </dev/tty
  printf '\n' >&2
  IFS= read -r -s -p 'Alpaca paper secret key: ' APCA_API_SECRET_KEY </dev/tty
  printf '\n' >&2
  run_dir=$(APCA_API_KEY_ID="$APCA_API_KEY_ID" APCA_API_SECRET_KEY="$APCA_API_SECRET_KEY" \
    ./build/bin/market-alpaca collect --request examples/alpaca-request.json \
    --output-dir "$output_dir")
  unset APCA_API_KEY_ID APCA_API_SECRET_KEY
  python3 providers/alpaca/tools/verify_qualification.py "$run_dir"
)
```

## Verify and report

To repeat **only** verification, find the completed `run-*` directory under your
chosen output directory and pass its path as one quoted argument from the checkout:

```sh
python3 providers/alpaca/tools/verify_qualification.py '/absolute/private/path/to/run-XXXXXX'
```

No credentials or network are needed. The verifier checks request and manifest provenance (including local bounds),
page inventory and continuation-token termination, SHA-256 of every raw page and the
CSV, all expected symbol/date pairs, per-symbol counts, ordering and uniqueness,
valid OHLC and nonnegative volume, exact raw-to-CSV numeric agreement, and a successful
`market inspect` with the expected summary. It compares JSON numbers as decimals or
integers, never binary floating point. `n` and `vw` are validated in the raw response,
not compared to nonexistent CSV columns. It does not print input values, tokens,
paths, hashes, or inspector diagnostics. Keep the run unchanged while verifying it.

Example successful output (the page count may differ):

```text
qualification=PASS symbols=3 bars=12 pages=1 AAPL=4 MSFT=4 SPY=4 sha256=OK raw_csv=OK market_inspect=OK
```

Share only that aggregate line and the tested commit (`git rev-parse HEAD`), or
on failure share only the fixed `qualification=FAIL check=...` line or a sanitized
collector category (e.g. `HTTP 403` or `price exceeds eight decimal places`). A
verifier pass on invented files is not an authenticated result. Manifest hashes
detect differences from the recorded bytes, not authenticity; request provenance
does not independently attest which feed Alpaca served or which URLs it received.

## Troubleshooting and provider compatibility

| Symptom | Local action |
| --- | --- |
| Missing or invalid environment variables, or HTTP 401 | Confirm both entries were supplied from the same current paper account. If they might be stale, revoked, or mismatched, regenerate the pair locally. Never report either value. |
| HTTP 403 | Check the current paper key pair and the account's market-data entitlement with Alpaca. The [FAQ][faq] allows historical SIP with an `end` at least 15 minutes old without a SIP subscription, but the [paper-only documentation][paper] describes IEX-only entitlement. This January 2024 request is outside the recency limit, which does not establish your account's access. Do not fall back to IEX or change the request to conceal the failure. |
| HTTP 429/5xx or timeout | The collector retries eligible failures within its configured bounds and follows retry hints. Let it finish, then retry manually later if needed. A failed or incomplete run is not a pass. |
| Decimal precision or schema failure | The current parser accepts JSON integer, decimal and exponent notation for prices, and requires signed-64-bit integer literals for volume and trade count. OHLC **and** VWAP must be exactly representable to eight decimal places within the supported range, even though VWAP is stored only in the raw page. Extra trailing zeros do not lose precision; a nonzero ninth place can cause collection to fail before publication. That failure is covered with invented VWAP. |
| Unexpected daily timestamp, count or pagination | The collector converts RFC3339 offsets to UTC and rejects nonzero subsecond fields. The verifier checks each expected daily label. Alpaca's [bars endpoint][bars] documents a page-wide limit, and even a short page may have a continuation token. The collector follows nonempty tokens until JSON null, within the existing caps; the verifier checks the saved page sequence without exposing tokens. |

If an authenticated attempt exposes a limitation, report only its category or a
structural description (field, JSON type, significant fractional places, offset
form, HTTP status, or page count). Reproduce it with an invented fixture before
changing code. Do not work around it by rounding normalized prices, switching feeds,
or relaxing validation. Do not retrieve an error body or enable HTTP traces for this task.

Keep `raw/`, `bars.csv`, and `manifest.json` local and private. Do not attach them
to a PR, issue, chat, CI run, public artifact, or screenshot. Do not use downloaded
data as a fixture. Ignore `.incomplete-*` directories for verification; remove any
leftovers privately when safe. Revoke or rotate any accidentally exposed key first.
See [repository privacy rules](../privacy.md) and [Alpaca's redistribution guidance][redistribution].

[build]: ../../README.md#build-with-alire-recommended
[calendar]: https://www.nasdaqtrader.com/content/technicalsupport/2024tradingcalendar.pdf
[holiday]: https://www.nasdaqtrader.com/TraderNews.aspx?id=ETA2023-67
[dashboard]: https://app.alpaca.markets/
[paper]: https://docs.alpaca.markets/us/docs/paper-trading
[bars]: https://docs.alpaca.markets/us/reference/stockbars
[faq]: https://docs.alpaca.markets/us/docs/market-data-faq
[redistribution]: https://alpaca.markets/support/redistribute-alpaca-api