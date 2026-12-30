# Continuous-capital execution cost sensitivity

Visit the baseline once for [training stability](parameter-stability.md).
Visit each completed ledger separately for [regime attribution](market-regimes.md)
on one aligned timeline. The [synthetic example](example-regimes.md) compares
actual fees and profits, not a hypothetical subtraction from the baseline.

Import `market_validation.gpr`, instantiate [`Market.Validation.Continuous`](api:Market.Validation.Continuous)
with the typed sweep, instantiate that instance's `Sensitivity` child, and
optionally instantiate its `Analysis` child. All use admitted offline replay.
See the [compiled synthetic example](example-continuous-sensitivity.md).

## Select once, then let each portfolio respond

Define ordered policies with [`Market.Validation.Sensitivity.Scenarios`](api:Market.Validation.Sensitivity.Scenarios), either
explicitly or on its fixed-fee, proportional-fee, and adverse-slippage grid.
Designate a baseline by ordinal; the cheapest scenario need not be first or
be the baseline. Only commissions and slippage override the common settings.
`Run_Fixed` and `Run_Account` use the existing continuous validator at that
baseline. Its training uses original research capital, explicit training-only
eligibility and ranking policy, and the original ordinal as the deterministic
tie breaker. If any fold lacks a winner, no experiment is published.

The completed baseline is retained as-is. Its owned schedule contains the
typed winners, their candidate ordinals and identities, complete training
ranking and eligibility evidence, and the exact chronological boundaries.
Nonbaseline scenarios reuse that schedule; they do not train, copy retained
rankings, or rerun the baseline. Only training may use bounded workers.

Every scenario receives the original capital once. Its fresh per-fold
strategies receive its effective costs and, for account strategies, its own
actual cash, positions, acquisition basis, marks, equity, and pending targets.
Targets, fills, exposure, and deferrals are **not** frozen. As in ordinary
[continuous validation](validation-continuous.md), the executor requires
adjacent evaluation and zero gap. It finishes outgoing strategies, retires
their active targets before the next opening, and carries holdings and basis.
Warm-up is cash-only, cannot place targets, and does not add ledger valuations.
The plan supports fixed holdout, adjacent rolling and expanding windows, and
the same incomplete-window policies as the original validator.

## Inspect completed evidence

`At_Ordinal` copies a scenario summary. `Visit` synchronously lends its
completed continuous result for positions, orders, valuations, cancellation
evidence, and canonical trace serialization; do not retain the reference.
`Compare_Fold` preserves each scenario's actual entry and exit balances and
compares the same frozen fold. Exact fold changes telescope to ledger net
profit; fees, slippage, and activity counts reconcile to the full portfolio.

`Align` owns one pair per matched evaluation release, verifying the exact
calendar and opening schedule and matching the original funding and
annualization. The strategy side is the observed cost scenario; the reference
side is the baseline, not a passive benchmark. The result includes wealth and
stale flags; use `Equity_Change` and `Excess_Return` for exact USD differences
and arithmetic cumulative excess respectively. No data is interpolated.
Undefined ratios remain unavailable. `Describe` and `Robustness` describe
only the observed cost set, including profitability transitions, adjacent
pairs, and sparse two-axis tables. No tested grid identifies a continuous
break-even point or automatically ranks a strategy's robustness.

Fees and modeled slippage are actual ledger amounts. A final-equity
difference includes changed decisions, purchases, exposure and marks, not
just direct transaction costs. Performance need not vary monotonically with
the cost inputs. The model does not include partial fills, market impact,
borrow costs, intraday execution, or live brokerage behavior.

## Optional post-processing

Within `Visit`, call the existing [`Market.Validation.Benchmarks`](api:Market.Validation.Benchmarks) instance with
the completed scenario, explicit passive definition and separately admitted
replay. Use the scenario's `Settings` for matched costs. Cash, fixed shares,
and allocated capital run the passive policy once without resetting. Supply
the benchmark's own `Budget` for each comparison. For whole-interval results,
`Analysis.Benchmark` also debits an explicit cumulative passive slot-release
budget on each successful call. No benchmark is executed implicitly.

Use `Analysis.Capture` for a standalone source or `Capture_Cost_Relative` for
a paired source whose provenance is explicitly marked cost-relative. For a
completed passive comparison, use [`Market.Validation.Statistics.Continuous`](api:Market.Validation.Statistics.Continuous).
Each captures owned observations without rerunning execution. Bootstrap work
is separately admitted, caller-controlled, and describes the sampled historical
path, not a causal cost effect or formal statistical significance.

## Identity and memory

The experiment digest binds the original continuous baseline identity,
the versioned frozen schedule digest, the ordered definition set (including
the explicit baseline), and the ordered scenario digests. Each scenario binds
its actual ledger and boundary-retirement trace, including effective finance.
Exact financial traces exclude approximate analytics; baseline selection
evidence includes the existing approximate ranking coordinates. Display labels,
wall times, ceilings on experiment resources, and worker scheduling are not
identity inputs. Optional benchmark comparison and statistical source/bootstrap
identities remain separate, produced only on request.

Supply cumulative scenario, fold, raw training row, training evaluation,
evaluation lifecycle, slot-release, ranking, financial-cell and valuation
ceilings. Admission includes every scenario's warm-up and boundary position
snapshots, but only one campaign's training and ranking evidence. Complete
ledgers cost more memory than compact summaries: retention is linear in
scenario count times `(slots × evaluation releases + slots × folds + releases)`,
plus the shared ranking evidence. Ledger storage is sized for possible events,
not only successful fills. Limits are count bounds, not byte limits on user
parameters, callback state, or additional caller-owned analytical copies.

Run `make test-validation-continuous-sensitivity test-external-validation-continuous-sensitivity`
for the offline oracle and public project probe; run
`make benchmark-validation-continuous-sensitivity` for bounded synthetic Linux
timings and peak RSS. No CLI, HTTP, browser workflow, or broker API is added.
The minute counterpart is
[continuous intraday cost sensitivity](intraday-continuous-cost-sensitivity.md).
