// SPDX-License-Identifier: Apache-2.0
// Documents that compare one completed intraday run with its passive benchmark.
import { calendarDate, compareDecimal, decimal, record, timestamp } from './contracts.ts';
import { sameSeries, shape } from './history-contracts.ts';
import { minuteLabel } from './minute-contracts.ts';
import { digest, fields, flag, integer, list, money, nullable, oneOf, ratio, requireValue, runId, unsignedMoney } from './research-contracts.ts';
import { secondsBetween } from './research-minute-checks.ts';
import { decodeTarget, decodeView, minuteSeries, type MinuteSummary } from './research-minute-contracts.ts';

export const pairRows = 112;
export const outcomes = ['cash', 'no_decision', 'zero_target', 'pending', 'acquired'] as const;
export const digests = ['strategy_replay_sha256', 'benchmark_replay_sha256', 'strategy_trace_sha256', 'benchmark_trace_sha256',
  'benchmark_sha256', 'relative_sha256', 'comparison_sha256'] as const;
const balances = ['final_cash', 'final_invested_value', 'final_equity', 'net_profit', 'remaining_basis', 'realized_pnl', 'unrealized_pnl',
  'commissions', 'modeled_slippage', 'buy_notional', 'sell_notional'] as const;
const terms = ['starting_capital', 'maximum_target_quantity', 'fixed_commission', 'commission_bps', 'slippage_bps', 'sessions_per_year'] as const;
const amounts = ['notional', 'commission', 'slippage', 'cash_before', 'cash_after'] as const;
const counts = ['count', 'undefined', 'wins', 'losses', 'ties', 'winning_streak', 'losing_streak'] as const;

function bound(value: unknown, s: MinuteSummary, ...keys: string[]) {
  const data = shape(value, ['schema_version', 'run_id', 'run_sha256', 'comparison_sha256', ...keys]);
  requireValue(data.schema_version === 2 && runId(data.run_id) === s.who.id && digest(data.run_sha256) === s.who.hash
    && digest(data.comparison_sha256) === s.comparison);
  return data;
}
function decodePolicy(value: unknown, s: MinuteSummary) {
  const mode = oneOf(record(value).mode, ['cash', 'fixed_shares', 'allocated_capital']);
  if (mode === 'cash') { shape(value, ['mode']); return { mode, slot: 0, key: null, shares: null, allocation: null }; }
  const p = shape(value, ['mode', 'slot', 'series', mode === 'fixed_shares' ? 'shares' : 'allocation_bps']);
  const slot = integer(p.slot, 1, s.positions.length), key = minuteSeries(p.series);
  requireValue(sameSeries(s.positions[slot - 1]!.key, key));
  return { mode, slot, key, shares: mode === 'fixed_shares' ? decimal(p.shares, false) : null,
    allocation: mode === 'fixed_shares' ? null : integer(p.allocation_bps, 0, 10_000) };
}
function decodeAcquisition(value: unknown, s: MinuteSummary) {
  const a = shape(value, ['sequence', 'day', 'interval', 'opens_at', 'delay_seconds', 'quantity', 'open', 'price', ...amounts]);
  return { sequence: integer(a.sequence, s.warmup + 1, s.releases), day: calendarDate(a.day), interval: integer(a.interval, 1, 16_384),
    label: minuteLabel(a.opens_at), delay: integer(a.delay_seconds, 1, Number.MAX_SAFE_INTEGER), quantity: decimal(a.quantity, true),
    open: decimal(a.open, true), price: decimal(a.price, true), ...fields(a, amounts, unsignedMoney) };
}
function decodeRelative(value: unknown, count: number, valuations: number) {
  const v = shape(value, [...counts, 'mean', 'tracking_error', 'information_ratio', 'maximum_drawdown']);
  const d = shape(v.maximum_drawdown, ['fraction', 'peak', 'trough', 'recovery']), at = (low: number) => (x: unknown) => integer(x, low, valuations);
  const drawdown = { fraction: nullable(d.fraction, ratio), peak: nullable(d.peak, at(0)), trough: nullable(d.trough, at(1)), recovery: nullable(d.recovery, at(1)) };
  const result = { ...fields(v, counts, x => integer(x, 0, count)), mean: nullable(v.mean, ratio), tracking_error: nullable(v.tracking_error, ratio),
    information_ratio: nullable(v.information_ratio, ratio), drawdown };
  requireValue(result.count === count && result.undefined + result.wins + result.losses + result.ties === count
    && result.winning_streak <= result.wins && result.losing_streak <= result.losses);
  return result;
}
export type RelativeView = ReturnType<typeof decodeRelative>;

export function decodeComparison(value: unknown, s: MinuteSummary) {
  const c = shape(bound(value, s, 'comparison').comparison, ['policy', 'assumptions', 'identity', 'execution', 'account', 'costs', 'performance', 'relative']);
  const a = shape(c.assumptions, [...terms, 'execution_model', 'return_model']), e = shape(c.execution, ['outcome', 'passive_runs', 'desired',
    'decision_close', 'unresolved', 'acquisition', 'shares', 'buy_fills', 'cash_deferrals']);
  // One portfolio was funded and charged like the other.
  requireValue(a.starting_capital === s.capital && terms.slice(1).every(k => a[k] === (s.effective as Record<string, unknown>)[k])
    && a.execution_model === s.effective.execution_model && a.return_model === 'price-return-no-dividends-zero-interest' && e.passive_runs === 1);
  const goal = (v: unknown) => nullable(v, t => decodeTarget(t, s.releases, s.lag));
  const p = shape(c.performance, ['releases', 'sessions', 'sessions_with_stale', 'annualized_volatility', 'annualized_sharpe', 'cagr']);
  const r = shape(c.relative, ['excess_profit', 'excess_return', 'terminal_wealth', 'cumulative_return', 'releases', 'sessions',
    'annualized_tracking_error', 'annualized_information_ratio']);
  const optional = (v: unknown) => nullable(v, ratio);
  return { policy: decodePolicy(c.policy, s), identity: fields(shape(c.identity, digests), digests, digest),
    execution: { outcome: oneOf(e.outcome, outcomes), desired: goal(e.desired), decision_close: nullable(e.decision_close, v => decimal(v, true)),
      unresolved: goal(e.unresolved), acquisition: nullable(e.acquisition, v => decodeAcquisition(v, s)), shares: decimal(e.shares, false),
      buy_fills: integer(e.buy_fills, 0, 1), cash_deferrals: integer(e.cash_deferrals, 0, s.releases) },
    account: fields(shape(c.account, balances), balances, money),
    costs: fields(shape(c.costs, ['strategy', 'benchmark', 'difference', 'excess_before_costs']), ['strategy', 'benchmark', 'difference', 'excess_before_costs'], money),
    performance: { releases: decodeView(p.releases, s.valuations, s.valuations, s.warmup, s.lag),
      sessions: decodeView(p.sessions, s.sessions, s.valuations, s.warmup, s.lag), sessions_with_stale: integer(p.sessions_with_stale, 0, s.sessions),
      ...fields(p, ['annualized_volatility', 'annualized_sharpe', 'cagr'], optional) },
    relative: { excess_profit: money(r.excess_profit), excess_return: ratio(r.excess_return),
      ...fields(r, ['terminal_wealth', 'cumulative_return', 'annualized_tracking_error', 'annualized_information_ratio'], optional),
      releases: decodeRelative(r.releases, s.valuations, s.valuations), sessions: decodeRelative(r.sessions, s.sessions, s.valuations) } };
}
export type Comparison = ReturnType<typeof decodeComparison>;

export type PairedClock = 'releases' | 'sessions';
function decodeSide(value: unknown, s: MinuteSummary, last: number, sessions: boolean) {
  const p = shape(value, ['equity', 'change', 'period_return', 'drawdown', 'peak_evaluation', 'stale_held', 'stale_flat', ...(sessions ? ['any_stale'] : [])]);
  const stale = integer(p.stale_held, 0, s.positions.length);
  return { equity: unsignedMoney(p.equity), change: money(p.change), period_return: nullable(p.period_return, ratio), drawdown: ratio(p.drawdown),
    peak: integer(p.peak_evaluation, 0, last), stale, stale_flat: integer(p.stale_flat, 0, s.positions.length), any_stale: sessions ? flag(p.any_stale) : stale > 0 };
}
export type Side = ReturnType<typeof decodeSide>;
function decodePair(value: unknown, index: number, s: MinuteSummary, sessions: boolean) {
  const row = shape(value, ['index', ...(sessions ? ['first_evaluation', 'last_evaluation', 'count'] : []), 'sequence', 'day', 'interval', 'label', 'available_at',
    'strategy', 'benchmark', 'strategy_wealth', 'benchmark_wealth', 'relative_wealth', 'cumulative_return', 'active_return', 'relative_drawdown']);
  const first = sessions ? integer(row.first_evaluation, index, s.valuations) : index, last = sessions ? integer(row.last_evaluation, first, s.valuations) : index;
  const label = minuteLabel(row.label), available = timestamp(row.available_at);
  requireValue(row.index === index && row.sequence === last + s.warmup && secondsBetween(label, available) === 60 + s.lag && (!sessions || row.count === last - first + 1));
  return { index, first, last, count: last - first + 1, sequence: last + s.warmup, day: calendarDate(row.day), interval: integer(row.interval, 1, 16_384), label, available,
    strategy: decodeSide(row.strategy, s, last, sessions), benchmark: decodeSide(row.benchmark, s, last, sessions),
    ...fields(row, ['strategy_wealth', 'benchmark_wealth'], ratio),
    ...fields(row, ['relative_wealth', 'cumulative_return', 'active_return', 'relative_drawdown'], v => nullable(v, ratio)) };
}
export type Pair = ReturnType<typeof decodePair>;

// Every observation is present, so a page has exactly the rows after its cursor.
export function decodePairs(value: unknown, clock: PairedClock, s: MinuteSummary, after: number): { rows: Pair[]; next: number | null } {
  const data = bound(value, s, 'after', 'extent', 'rows', 'next_after'), sessions = clock === 'sessions', total = sessions ? s.sessions : s.valuations;
  const rows = list(data.rows, pairRows).map((row, i) => decodePair(row, after + i + 1, s, sessions)), end = after + rows.length;
  requireValue(data.after === after && data.extent === total && rows.length === Math.min(pairRows, total - after) && data.next_after === (end === total ? null : end)
    && rows.every((row, i) => !i || row.first === rows[i - 1]!.last + 1));
  return { rows, next: end === total ? null : end };
}

export interface CashBenchmark { mode: 'cash' }
export interface SharesBenchmark { mode: 'fixed_shares'; series: number; shares: string }
export interface CapitalBenchmark { mode: 'allocated_capital'; series: number; allocation_bps: number }
export type Benchmark = CashBenchmark | SharesBenchmark | CapitalBenchmark;
// The optional member of the settings. Only a selected series can be bought.
export function decodeBenchmark(value: unknown, ids: readonly number[], ceiling: string): Benchmark {
  const mode = oneOf(record(value).mode, ['cash', 'fixed_shares', 'allocated_capital']);
  if (mode === 'cash') { shape(value, ['mode']); return { mode }; }
  const b = shape(value, ['mode', 'series', mode === 'fixed_shares' ? 'shares' : 'allocation_bps']), series = integer(b.series, 1, Number.MAX_SAFE_INTEGER);
  requireValue(ids.includes(series));
  if (mode === 'allocated_capital') return { mode, series, allocation_bps: integer(b.allocation_bps, 0, 10_000) };
  const shares = decimal(b.shares, false);
  requireValue(compareDecimal(shares, ceiling) <= 0);
  return { mode, series, shares };
}
