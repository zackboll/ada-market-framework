// SPDX-License-Identifier: Apache-2.0
// Documents of the invented strict-timing run: a purchase at 14:33 for $10 and
// a sale at 14:34 for $9. Literal values; nothing is calculated.
import type { Documents, Reply } from './research-minute-controls.ts';

export const id = `${'1'.repeat(32)}-1`, hash = 'f'.repeat(64), day = '2024-01-02';
export const at = (m: number) => `${day}T14:3${m}:00Z`;
export const key = { provider: 'synthetic', symbol: 'INVENTA', feed: 'synthetic', adjustment: 'raw', timeframe: '1Min', currency: 'USD', asof: day };
const usd = (n: number) => `${n}.00000000`, times = { day, interval: 1 };
const labels = { replay_start: at(0), evaluation_start: at(1), replay_end: at(4), missing_policy: 'complete' };
const terms = { maximum_target_quantity: usd(10), fixed_commission: usd(0), commission_bps: 0, slippage_bps: 0, sessions_per_year: 250 };
export const settings = { schema_version: 2, series: [1], ...labels, starting_capital: usd(100), ...terms,
  strategy: { type: 'dual_sma', parameters: { target_shares: usd(1), fast_period: 1, slow_period: 2 } } };
export const configuration = { schema_version: 2, mode: 'minute', instance: '1'.repeat(32), approved_series: [key], calendar: { calendar_id: 'c', timezone: 'UTC',
  from_date: day, through_date: day, intervals: 1, sha256: hash }, availability_lag_seconds: 0, availability_cutoff: at(5),
  limits: { series: 32, releases: 4096, slots: 131_072 }, settings, size: { releases: 5, warmup_releases: 1, slots: 5, runnable: true } };

const place = (evaluation: number, equity: number) => ({ evaluation, sequence: 1 + Math.max(evaluation, 1), ...times, label: at(Math.max(evaluation, 1)),
  at: at(evaluation ? evaluation + 1 : 1), equity: usd(equity) });
const view = (count: number) => ({ count, undefined_returns: 0, stale_valuations: 0, net_profit: usd(-1), total_return: '-1.0E-02', mean_return: null, deviation: null,
  sharpe: null, maximum_drawdown: { loss: usd(1), fraction: '1.0E-02', peak: place(0, 100), trough: place(count === 1 ? 4 : 3, 99), recovery: null } });
const desired = { sequence: 5, label: at(4), available_at: at(5), target: usd(0) };
const summary = { schema_version: 2, run_id: id, run_sha256: hash, releases: 5, warmup_releases: 1, sessions: 1, events: 2,
  baseline: { capital: usd(100), opens_at: at(1), day }, report: {
    run: { strategy: 'dual_sma', strategy_version: 1, parameters: { target_shares: usd(1), fast_period: '1', slow_period: '2' }, run_sha256: hash, replay_sha256: hash,
      financial_trace_sha256: hash, ...labels, availability_lag_seconds: 0, availability_cutoff: at(5), execution_model: 'cash-constrained-next-eligible-minute-open',
      accounting_model: 'weighted-average-usd-v1', performance_model: 'release-and-session-returns-zero-risk-free-act365-v1', ...terms },
    portfolio: { starting_capital: usd(100), final_cash: usd(99), final_invested_value: usd(0), final_equity: usd(99), net_profit: usd(-1), remaining_basis: usd(0),
      realized_pnl: usd(-1), unrealized_pnl: usd(0), commissions: usd(0), modeled_slippage: usd(0), buy_notional: usd(10), sell_notional: usd(9) },
    performance: { releases: view(4), sessions: view(1), sessions_with_stale: 0, annualized_volatility: null, annualized_sharpe: null, cagr: null },
    execution: { scheduled_slots: 5, observations: 5, accepted_intentions: 4, buy_fills: 1, sell_fills: 1, cash_deferrals: 0, missing_openings: 0, unresolved_final_targets: 0 },
    positions: [{ series: key, shares: usd(0), remaining_basis: usd(0), invested_value: usd(0), realized_pnl: usd(-1), unrealized_pnl: usd(0),
      mark: { price: usd(8), sequence: 5, day, label: at(4), available_at: at(5), stale: false }, desired, unresolved: null }] } };

const bar = (n: number, open: number, high: number, low: number, close: number, slow: string | null, decision: number | null, event: unknown) => ({ index: n + 1, ...times,
  available_at: at(n + 1), warmup: n === 0, bar: { timestamp: at(n), open: usd(open), high: usd(high), low: usd(low), close: usd(close), volume: usd(100) },
  fast: `${(close / (close > 9 ? 10 : 1)).toFixed(1)}E+${close > 9 ? '01' : '00'}`, slow, decision: decision === null ? null : usd(decision), event });
const point = (n: number, cash: number, invested: number, change: number, loss: number) => ({ index: n, sequence: n + 1, ...times, label: at(n), available_at: at(n + 1),
  equity: usd(cash + invested), cash: usd(cash), invested: usd(invested), stale_held: 0, stale_flat: 0, change: usd(change), period_return: change ? '-1.0E-02' : '0.0E+00',
  peak_evaluation: 0, loss: usd(loss), drawdown: loss ? '-1.0E-02' : '0.0E+00' });
const event = (n: number, side: string, target: number, price: number, amounts: object) => ({ index: n, sequence: 3 + n, ...times, slot: 1, opens_at: at(2 + n), disposition: 'fill',
  intent: { sequence: 1 + n, label: at(n), available_at: at(n + 1), target: usd(target), delay_seconds: 60 },
  attempt: { side, quantity: usd(1), before: usd(1 - target), after: usd(target), open: usd(price), price: usd(price), notional: usd(price), commission: usd(0),
    slippage: usd(0), ...amounts } });
export const buy = event(1, 'buy', 1, 10, { cash_before: usd(100), cash_after: usd(90), basis_before: usd(0), basis_after: usd(10), released_basis: usd(0), realized_pnl: usd(0) });
export const sell = event(2, 'sell', 0, 9, { cash_before: usd(90), cash_after: usd(99), basis_before: usd(10), basis_after: usd(0), released_basis: usd(10), realized_pnl: usd(-1) });
export const envelope = (rows: unknown[], extent: number, more: object = {}) => ({ schema_version: 2, run_id: id, run_sha256: hash, after: 0, extent, slot: 0, series: null,
  disposition: null, rows, next_after: null, ...more });
export const bars = [bar(0, 10, 10, 9, 10, null, null, null), bar(1, 10, 12, 10, 11, '1.05E+01', 1, null), bar(2, 11, 11, 10, 10, '1.05E+01', 0, null),
  bar(3, 10, 10, 9, 9, '9.5E+00', 0, [1, 'buy', 'fill']), bar(4, 9, 9, 8, 8, '8.5E+00', 0, [2, 'sell', 'fill'])];
export const points = [point(1, 100, 0, 0, 0), point(2, 100, 0, 0, 0), point(3, 90, 9, -1, 1), point(4, 99, 0, 0, 1)];
export const session = { ...point(4, 99, 0, -1, 1), index: 1, first_evaluation: 1, last_evaluation: 4, count: 4, any_stale: false };
const decisions = [1, 2, 3, 4].map(n => ({ index: n + 1, sequence: n + 1, ...times, evaluation: n, slot: 1, label: at(n), available_at: at(n + 1), target: usd(n === 1 ? 1 : 0) }));
const page = (kind: Reply['kind'], rows: unknown[], extent: number, query: object = {}, more: object = {}): Reply => ({ kind, query: { after: 0, slot: 0, ...query }, document: envelope(rows, extent, more) });
export const documents: Documents = { configuration, summary, pages: [page('bars', bars, 5, { slot: 1 }, { slot: 1, series: key }), page('equity', points, 4),
  page('sessions', [session], 1), page('events', [buy, sell], 2), page('events', [buy, sell], 2, { disposition: 'fill' }, { disposition: 'fill' }),
  page('events', [], 2, { disposition: 'missing' }, { disposition: 'missing' }), page('decisions', decisions, 5),
  page('events', [buy], 2, { detail: true }), page('events', [sell], 2, { after: 1, detail: true }, { after: 1 })] };
