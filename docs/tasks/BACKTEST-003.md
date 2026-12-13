# BACKTEST-003 — Interactive graphical backtesting terminal

## Baseline and composition

Branch `feature/backtest-003-research-terminal` starts at fetched `origin/main`
`b744f026ae6657a74b3285eb4c8a529ea2cd203a`, tree
`4a903363962a2d7e1ea481c82a30474ad2ba5b69`. It includes the requested
STRATEGY-002 merge `f073ff0c818d221ae863109239b443053e872c9e` (tree
`8c0e871656148ffd49b46545a72d561fd1bf2982`) and the subsequently merged
documentation examples from PR #33. No dependency pins changed.

See the [operator guide and six invented screenshots](../research-terminal.md)
and the [API contract](../research-api.md). `market-backtest` and
`market-backtest-terminal` share one typed Ada parser, reference strategy
dispatch and report/hash implementation. Portfolio execution, analytics and
indicators stay in Ada. The new terminal has no provider adapter, authenticated
collection client, libcurl, or brokerage linkage. Sparrow's existing native
dependencies (including libssl/libcrypto) are unchanged. The executable does
not need Node.js at runtime.

One protected slot transfers immutable settings to one execution worker;
the reactor handles authorization, admission, status and bounded read-only
encoding. The worker releases the SQLite transaction and connection before
simulation, then hashes and projects the one successful run before publication.
It retains a snapshot and portfolio, a projection of indicator values and fill
indices, one drawdown series and one bounded summary; a failure publishes no
result. The instance and monotonically increasing revision fence all jobs and
data; the separate research digest commits to content independent of both.

## Offline qualification

- HTTP tests exercise the actual embedded binary. Independent STRATEGY-002
  oracle comparisons cover complete summaries, all hashes, exact equities,
  cash/invested curves, closing marks, full decision/event order and fill
  provenance. SMA and Wilder RSI samples are independently checked against
  the complete admitted prefix. Tests use only invented data.
- A test-only interposer checks read-only SQLite connection ownership and
  transaction boundaries. It pauses between series queries, proves health
  and status remain available, then coordinates a compatible external writer.
  The retained chart and financial result match the pre-write admitted input;
  the next explicit run sees the import and changes the replay digest. It also
  rejects any outbound `connect` from the executable. Database bytes and schema
  are checked, and shutdown drains a deliberately held native run.
- Native/HTTP coverage includes conflicting and lost submissions, retired and
  obsolete instance IDs, missing-policy and late simulation failures, an empty
  interval, exact byte limits, maximum-width series/financial fields and finite
  CAGR beyond binary64. The STRATEGY-002 CLI oracle and idealized and portfolio
  regression suites preserve their schemas and trace framing.
- TypeScript validates the selection and each response; tests cover exact
  monetary grammar, extended ratios, pagination/identity mismatches and
  current vs obsolete authorization responses. Chromium and Firefox exercise
  the native embedded shell, all four explicit runs, exact totals, charts,
  fill inspection, deferred and decision pages, delayed replies, active Lock,
  reload recovery and the smaller viewport. Neither browser sends a request
  outside the same origin during the fixture.
- GNATdoc inventory classifies the shared research and private-auth components
  and the terminal application. Pinned GNATdoc coverage checked 25 packages,
  zero gaps; generated documentation is byte-identical on regeneration.
- The full requested direct/Alire serial matrix ran, including embedded
  research on pinned Chromium and Firefox, the other terminal profiles, and
  the merged `test-examples`/`test-examples-storage` checks. The optional
  previous-binary export/import case skipped because reviewed binaries were
  not supplied. `git diff --check` passed.

The production manifest qualifies exactly four embedded assets: `/research`
(893 bytes), `terminal.css` (1,671), `terminal.js` (221,623) and `notices.txt`
(13,524), all under `/charts-assets/` except `/research`. Combined: 237,711
bytes. The embedder checks exact bytes and SHA-256 against the Vite output,
with 393,216 individual and 524,288 aggregate ceilings.

## Performance

`alr exec -- make benchmark-backtest-terminal JOBS=4`, Debian 13 x86-64,
Ryzen 9 7945HX, Alire 2.1.1, GNAT Native 14.2.1, pinned GPRbuild, normal `-O0`
build with checks. One process per invented workload. Worker timings are whole
milliseconds, with SQLite capture including admission and simulation including
the replay content digest. Projection includes drawdown/indicator traversal,
fill indices, opening/run hashes and bounded summary encoding. Response timings
are loopback request-to-read measured on the first page, not CI thresholds.

| Sessions × series | SQLite capture | Simulation | Financial-trace hash | Projection | Admission to completion | Peak RSS KiB |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 2,520 × 10 | 24 ms | 36 ms | 22 ms | 8 ms | 91 ms | 27,144 |
| 4,096 × 32 | 116 ms | 199 ms | 96 ms | 40 ms | 455 ms | 71,732 |
| 4,096 × 32, dense | 117 ms | 212 ms | 353 ms | 53 ms | 735 ms | 71,732 |

| Sessions × series | Summary | Equity | Prices + SMA | Events |
| --- | ---: | ---: | ---: | ---: |
| 2,520 × 10 | 7,151 B / 0.16 ms | 54,485 B / 0.51 ms | 75,419 B / 0.63 ms | 28,722 B / 0.27 ms |
| 4,096 × 32 | 18,359 B / 0.25 ms | 54,674 B / 0.64 ms | 75,434 B / 0.85 ms | 28,844 B / 0.31 ms |
| 4,096 × 32, dense | 20,895 B / 0.19 ms | 55,944 B / 0.47 ms | 77,629 B / 0.73 ms | 28,280 B / 0.30 ms |

The dense fixture admits all 131,072 bars and produces 131,008 actual settlement
events; the benchmark reads one 64-row event page, not the complete log.
The independent wide-value fixture (32 × 300) produced 21,616 B summary,
72,457 B equity page and 75,296 B price page. The native portfolios' retained
payload is bounded by its existing ~25 MiB full-capacity calculation. The
additional indicator/fill projection has at most 131,072 cells (48 bytes per
cell with this GNAT layout), and a drawdown curve of at most 64 KiB. The RSS
figures include replay storage, framework/SQLite allocations, task stacks in
use and HTTP overhead; configured response buffers can add demand at other
connection concurrency levels. The browser holds one equity curve, one selected
instrument, and one current ledger page, and renders at most 64 table rows at a
time (plus 32 positions). The optional Playwright maximum probe, with
`BENCHMARK_RESEARCH_BROWSER=1` and `--grep 'bounded maximum'`, measured confirm
to visible charts in 1,425 ms (Chromium) and 1,408 ms (Firefox), including
simulation and active-status polling. Each transferred 2,147,799 decoded body
bytes across 34 responses: summary, 16 equity pages, 16 single-instrument price
pages and one event page. These are end-to-end observations, not renderer-only
latency or memory guarantees. No timing gates were added to CI.

## Limits

There is no persistence, parallel work, hard native cancellation deadline,
viewport-triggered rerun, corporate-action processing or real trading. Clear
retires the result; a restart changes the server instance. Position marks are
modeled close provenance, not provider acquisition vintage. Local authorization
does not protect against the operator's own privileged or compromised processes.

## BACKTEST-003-R1 — Drawdown projection correction

On Debian 13 x86-64 with Alire 2.1.1, GNAT Native 14.2.1 and GPRbuild
25.0.1 (Alire release), the regression ran the uncorrected embedded terminal
with invented observations: USD `10^27` starting capital, a target of 1,000,000
shares filled at USD `100` on the next open, zero costs, and closes of
`7303862278.47392629`, `314160042.53050149`, `9985522992.71404961`, and
`2995820756.75188080` after the fill session. The server returned
`finalization_failed`, with no result published.

An independent integer-fraction calculation finds the second loss fraction
larger by approximately `1.09771072144E-31`. The pinned Ada toolchain's
`Ratio (loss) / Ratio (peak)` with a 64-bit significand gives, at 24 decimal
places in the mantissa, first `6.989702235892372978454880E-12` and second
`6.989702235892372978060449E-12`: the opposite order. At REST precision both
curve losses serialize as `-6.98970223589237298E-12`. The corrected terminal
completes and reports the second pair: peak `2000-01-07T21:10:00Z` and trough
`2000-01-10T21:10:00Z`. The test checks exact equity and independently generated
content hashes as well as the curve and report. Native tests also cover equal
peak equity, equal maximum loss fractions at different peaks, zero loss, and
ordinary drawdown.

The projection checks the running peak and the signed ratio at the trough
selected by the portfolio, rather than ranking approximate curve values.
For a no-loss summary it checks that every exact loss is zero. There is no
tolerance in this runtime check. Exact portfolio selection, ledger accounting,
canonical traces, research identities, and CLI v1 are unchanged. See the
[approximate projection convention](../research-api.md#immutable-result-resources).

Local qualification passed from the repository root:

- `TEST_FIREFOX=1 alr exec -- make test-backtest test-portfolio test-backtest-terminal test-backtest-cli JOBS=4`
  (includes embedded asset verification, research HTTP, 27 frontend unit tests,
  and Playwright 1.65.2 on pinned Chromium and Firefox).
- `make docs-check docs-coverage docs-inventory` with the checksum-pinned
  GNATdoc 26.0.0 binary (41 tooling tests, byte-identical regeneration, zero
  coverage gaps, 87 specifications classified).
- `git diff --check` passed. Refreshed `origin/main` was still
  `b744f026ae6657a74b3285eb4c8a529ea2cd203a`, an ancestor of the corrected branch;
  the clean merge candidate has the same tree as the qualified branch tip.

The qualification used only invented data. No approval, merge, or deployment
was performed.
