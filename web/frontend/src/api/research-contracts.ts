// SPDX-License-Identifier: Apache-2.0
import { calendarDate, compareDecimal, ContractError, decimal, decodeBar, record, timestamp } from './contracts.ts';
import { decodeSeriesIdentity, envelope, shape } from './history-contracts.ts';
import type { SeriesIdentity } from './history-contracts.ts';

export const maxSessions = 4096;
export const maxSlots = 32;
export const maxEvents = maxSessions * maxSlots;
export const strategies = ['cash', 'buy_hold', 'dual_sma', 'rsi'] as const;
export const financeKeys = ['starting_capital', 'maximum_target_quantity', 'fixed_commission', 'commission_bps',
  'slippage_bps', 'periods_per_year'] as const;
export const intervalKeys = ['replay_start', 'evaluation_start', 'replay_end', 'missing_policy'] as const;
const portfolioKeys = ['starting_capital', 'final_cash', 'final_invested_value', 'final_equity', 'net_profit',
  'remaining_basis', 'realized_pnl', 'unrealized_pnl', 'commissions', 'modeled_slippage', 'buy_notional', 'sell_notional'] as const;
const executionKeys = ['accepted_intentions', 'buy_fills', 'sell_fills', 'cash_deferrals', 'missing_openings', 'unresolved_final_targets'] as const;
const ratioKeys = ['total_return', 'cagr', 'maximum_drawdown', 'annualized_volatility', 'sharpe'] as const;
const performanceCounts = ['evaluation_valuations', 'stale_valuations', 'undefined_returns'] as const;
const positionAmounts = ['remaining_basis', 'invested_value', 'realized_pnl', 'unrealized_pnl'] as const;
const attemptAmounts = ['notional', 'commission', 'realized_pnl', 'cash_after'] as const;
const attemptQuantities = ['quantity', 'before', 'after', 'open', 'price'] as const;
export const activeStates = ['accepted', 'capturing', 'simulating', 'comparing', 'finalizing'] as const;
const states = ['idle', ...activeStates, 'completed', 'failed'] as const;

export function requireValue(test: unknown): asserts test {
  if (!test) throw new ContractError('Invalid research response or selection.');
}
export function pattern(value: unknown, expression: RegExp): string {
  requireValue(typeof value === 'string' && expression.test(value));
  return value;
}
export function oneOf<T extends string>(value: unknown, allowed: readonly T[]): T {
  requireValue(typeof value === 'string' && allowed.includes(value as T));
  return value as T;
}
export function integer(value: unknown, low: number, high: number): number {
  requireValue(typeof value === 'number' && Number.isInteger(value) && value >= low && value <= high);
  return value;
}
export function flag(value: unknown): boolean { requireValue(typeof value === 'boolean'); return value; }
export function list(value: unknown, high: number): unknown[] {
  requireValue(Array.isArray(value) && value.length <= high);
  return value;
}
export function nullable<T>(value: unknown, decode: (value: unknown) => T): T | null { return value === null ? null : decode(value); }
export function fields<K extends string, T>(value: Record<string, unknown>, keys: readonly K[], decode: (value: unknown) => T) {
  return Object.fromEntries(keys.map(key => [key, decode(value[key])])) as Record<K, T>;
}
export function money(value: unknown): string {
  const text = pattern(value, /^-?(?:0|[1-9]\d{0,28})\.\d{8}(?![\s\S])/);
  requireValue(text !== '-0.00000000');
  return text;
}
export function unsignedMoney(value: unknown): string {
  const text = money(value); requireValue(!text.startsWith('-')); return text;
}
export function ratio(value: unknown): string {
  return pattern(value, /^-?\d\.\d{1,24}E[+-]\d{2,4}(?![\s\S])/);
}
export function chartCoordinate(text: string): number {
  const n = Number(text);
  if (!Number.isFinite(n) || Math.abs(n) > 1e30 || (n === 0 && /[1-9]/.test(text.split('E')[0]!))) {
    throw new RangeError('The exact server value cannot be plotted.');
  }
  return n;
}
// Move only the exponent. This also works beyond binary64 and preserves sign.
export function percent(text: string | null): string {
  if (text === null) return 'Unavailable';
  const [significand, exponent] = ratio(text).split('E');
  const e = Number(exponent) + 2;
  if (!/[1-9]/.test(significand!)) return '0%';
  return e === 0 ? `${significand}%` : `${significand}e${e}%`;
}
export const digest = (value: unknown) => pattern(value, /^[0-9a-f]{64}(?![\s\S])/);
export const instanceId = (value: unknown) => pattern(value, /^[0-9a-f]{32}(?![\s\S])/);
function revision(value: unknown): string {
  const s = pattern(value, /^(?:0|[1-9]\d{0,18})(?![\s\S])/);
  requireValue(BigInt(s) <= 9223372036854775807n);
  return s;
}
export function runId(value: unknown): string {
  const id = pattern(value, /^[0-9a-f]{32}-[1-9]\d{0,18}(?![\s\S])/);
  revision(id.slice(33));
  return id;
}
export function sameSeries(a: SeriesIdentity, b: SeriesIdentity): boolean {
  return a.provider === b.provider && a.symbol === b.symbol && a.feed === b.feed && a.adjustment === b.adjustment
    && a.timeframe === b.timeframe && a.currency === b.currency && a.asof === b.asof;
}
function series(value: unknown): SeriesIdentity {
  const key = decodeSeriesIdentity(value);
  requireValue(key.adjustment === 'raw' && key.timeframe === '1Day' && key.currency === 'USD');
  return key;
}
function interval(data: Record<string, unknown>) {
  const replay_start = calendarDate(data.replay_start), evaluation_start = calendarDate(data.evaluation_start);
  const replay_end = calendarDate(data.replay_end);
  requireValue(replay_start <= evaluation_start && evaluation_start <= replay_end);
  return { replay_start, evaluation_start, replay_end, missing_policy: oneOf(data.missing_policy, ['complete', 'allow-missing']) };
}
export function finance(data: Record<string, unknown>) {
  const starting_capital = unsignedMoney(data.starting_capital), fixed_commission = unsignedMoney(data.fixed_commission);
  requireValue(starting_capital !== '0.00000000' && compareDecimal(starting_capital, '1000000000000000000000000000.00000000') <= 0
    && compareDecimal(fixed_commission, '100000000000000000000.00000000') <= 0);
  return { starting_capital, fixed_commission, maximum_target_quantity: decimal(data.maximum_target_quantity, false),
    commission_bps: integer(data.commission_bps, 0, 10_000), slippage_bps: integer(data.slippage_bps, 0, 9_999),
    periods_per_year: integer(data.periods_per_year, 1, 366) };
}
export function strategy(type: unknown, value: unknown, ceiling: string, report = false) {
  const kind = oneOf(type, strategies);
  if (kind === 'cash') { shape(value, []); return { type: kind, parameters: {} }; }
  const p = shape(value, ['target_shares', ...(kind === 'dual_sma' ? ['fast_period', 'slow_period']
    : kind === 'rsi' ? ['period', 'entry_threshold', 'exit_threshold'] : [])]);
  const target_shares = decimal(p.target_shares, false);
  requireValue(compareDecimal(target_shares, ceiling) <= 0);
  const period = (v: unknown) => integer(report ? Number(pattern(v, /^[1-9]\d{0,3}(?![\s\S])/)) : v, 1, maxSessions);
  const threshold = (v: unknown) => {
    const s = decimal(v, false);
    requireValue(compareDecimal(s, '100.00000000') <= 0);
    return s;
  };
  if (kind === 'dual_sma') {
    const fast_period = period(p.fast_period), slow_period = period(p.slow_period);
    requireValue(fast_period < slow_period);
    return { type: kind, parameters: { target_shares, fast_period, slow_period } };
  }
  if (kind === 'rsi') {
    const entry_threshold = threshold(p.entry_threshold), exit_threshold = threshold(p.exit_threshold);
    requireValue(compareDecimal(entry_threshold, exit_threshold) < 0);
    return { type: kind, parameters: { target_shares, period: period(p.period), entry_threshold, exit_threshold } };
  }
  return { type: kind, parameters: { target_shares } };
}
export function decodeSettings(value: unknown, max: number, scope?: Pick<ReturnType<typeof interval>, 'replay_start' | 'replay_end'>) {
  const data = envelope(value, 'series', ...intervalKeys, ...financeKeys, 'strategy');
  const ids = list(data.series, max).map(v => integer(v, 1, max));
  requireValue(ids.length && new Set(ids).size === ids.length);
  const dates = interval(data), costs = finance(data);
  if (scope) requireValue(dates.replay_start >= scope.replay_start && dates.replay_end <= scope.replay_end);
  const rule = shape(data.strategy, ['type', 'parameters']);
  return { schema_version: 1 as const, series: ids.sort((a, b) => a - b), ...dates, ...costs,
    strategy: strategy(rule.type, rule.parameters, costs.maximum_target_quantity) };
}
export type Settings = ReturnType<typeof decodeSettings>;
export function decodeConfiguration(value: unknown) {
  const data = envelope(value, 'instance', 'approved_series', 'approved_sessions', 'availability_cutoff', 'settings');
  const approved = list(data.approved_series, maxSlots).map(series);
  requireValue(approved.length && new Set(approved.map(k => k.symbol)).size === approved.length);
  const settings = decodeSettings(data.settings, approved.length);
  requireValue(settings.series.length === approved.length);
  return { instance: instanceId(data.instance), approved, settings, cutoff: timestamp(data.availability_cutoff),
    sessions: integer(data.approved_sessions, 0, maxSessions) };
}
export type Configuration = ReturnType<typeof decodeConfiguration>;
export function decodeStatus(value: unknown, instance: string, version: 1 | 2 = 1) {
  const data = shape(value, ['schema_version', 'instance', 'revision', 'state', 'run_id', 'run_sha256', 'diagnostic', 'elapsed_ms']);
  requireValue(data.schema_version === version);
  const state = oneOf(data.state, states), id = nullable(data.run_id, runId), hash = nullable(data.run_sha256, digest);
  const n = revision(data.revision);
  const failure = nullable(data.diagnostic, v => oneOf(v, ['capture_failed', 'incomplete_replay', 'simulation_failed', 'benchmark_failed', 'finalization_failed']));
  const compared = version === 2 && data.elapsed_ms !== null && Object.hasOwn(record(data.elapsed_ms), 'benchmark_simulation');
  const phases = ['capturing', 'simulating', 'hashing', 'projecting',
    ...(compared ? ['benchmark_admission', 'benchmark_simulation', 'benchmark_analysis', 'benchmark_identity'] : [])];
  const elapsed = nullable(data.elapsed_ms, v => fields(shape(v, phases), phases, n => integer(n, 0, Number.MAX_SAFE_INTEGER)));
  requireValue(instanceId(data.instance) === instance && id === (state === 'idle' ? null : `${instance}-${n}`)
    && (hash !== null) === (state === 'completed') && (elapsed !== null) === (state === 'completed')
    && (version === 2 || state !== 'comparing' && failure !== 'benchmark_failed')
    && (failure !== null) === (state === 'failed'));
  return { state, id, hash, failure, elapsed, idle: `${instance}-${n}` };
}
export type Status = ReturnType<typeof decodeStatus>;
export interface Identity { id: string; hash: string }
function identified(data: Record<string, unknown>, who: Identity) {
  requireValue(runId(data.run_id) === who.id && digest(data.run_sha256) === who.hash);
}
function target(value: unknown, sessions: number, report: boolean) {
  const names = report ? ['origin_sequence', 'origin_available_at', 'shares'] as const : ['sequence', 'available_at', 'target'] as const;
  const t = shape(value, names);
  return { sequence: integer(t[names[0]], 1, sessions), available_at: timestamp(t[names[1]]), target: decimal(t[names[2]], false) };
}
export function decodeSummary(value: unknown, who: Identity, config: Configuration) {
  const data = envelope(value, 'run_id', 'run_sha256', 'sessions', 'warmup_sessions', 'events', 'baseline', 'report');
  identified(data, who);
  const sessions = integer(data.sessions, 0, config.sessions), warmup = integer(data.warmup_sessions, 0, sessions);
  const baseline = shape(data.baseline, ['capital', 'opens_at']);
  const capital = unsignedMoney(baseline.capital), opens = nullable(baseline.opens_at, timestamp);
  const report = envelope(data.report, 'run', 'portfolio', 'performance', 'execution', 'positions');
  const p = shape(report.portfolio, portfolioKeys);
  const portfolio = fields(p, portfolioKeys, money);
  const e = shape(report.execution, executionKeys);
  const execution = fields(e, executionKeys, v => integer(v, 0, maxEvents));
  const a = shape(report.performance, [...ratioKeys, ...performanceCounts, 'peak_at', 'trough_at']);
  const performance = { ...fields(a, ratioKeys, v => nullable(v, ratio)),
    ...fields(a, performanceCounts, v => integer(v, 0, sessions - warmup)),
    peak_at: nullable(a.peak_at, timestamp), trough_at: nullable(a.trough_at, timestamp) };
  requireValue(capital === portfolio.starting_capital && (opens === null) === (sessions === warmup)
    && performance.evaluation_valuations === sessions - warmup && performance.total_return !== null
    && performance.maximum_drawdown !== null && (performance.peak_at === null) === (performance.trough_at === null)
    && (performance.peak_at === null || performance.peak_at < performance.trough_at!));
  const r = shape(report.run, [...intervalKeys, ...financeKeys.filter(k => k !== 'starting_capital'), 'strategy', 'strategy_version',
    'parameters', 'run_sha256', 'replay_sha256', 'opening_schedule_sha256', 'financial_trace_sha256', 'availability_cutoff',
    'execution_model', 'execution_version', 'accounting_model', 'accounting_version', 'annualization']);
  const dates = interval(r), costs = finance({ ...r, starting_capital: capital });
  requireValue(dates.replay_start >= config.settings.replay_start && dates.replay_end <= config.settings.replay_end
    && timestamp(r.availability_cutoff) === config.cutoff && digest(r.run_sha256) === who.hash
    && r.execution_model === 'cash-constrained-next-open' && r.accounting_model === 'weighted-average-usd'
    && r.annualization === 'scheduled-sample-returns-zero-risk-free-act365-v1');
  const rule = strategy(r.strategy, r.parameters, costs.maximum_target_quantity, true);
  const positions = list(report.positions, config.approved.length).map(v => {
    const p = shape(v, ['series', 'shares', ...positionAmounts, 'mark', 'desired', 'unresolved']);
    const key = series(p.series);
    requireValue(config.approved.some(k => sameSeries(key, k)));
    const mark = nullable(p.mark, value => {
      const m = shape(value, ['price', 'available_at', 'stale']);
      return { price: decimal(m.price, true), available_at: timestamp(m.available_at), stale: flag(m.stale) };
    });
    return { key, shares: decimal(p.shares, false), ...fields(p, positionAmounts, money), mark,
      desired: nullable(p.desired, v => target(v, sessions, true)), unresolved: nullable(p.unresolved, v => target(v, sessions, true)) };
  });
  const events = integer(data.events, 0, sessions * positions.length);
  const order = (key: SeriesIdentity) => [key.provider, key.symbol, key.feed, key.adjustment, key.timeframe, key.currency, key.asof].join('\0');
  requireValue(positions.length && new Set(positions.map(p => p.key.symbol)).size === positions.length
    && positions.every((p, i) => !i || order(positions[i - 1]!.key) < order(p.key))
    && events === execution.buy_fills + execution.sell_fills + execution.cash_deferrals + execution.missing_openings);
  return { who, sessions, warmup, events, capital, opens, portfolio, execution, performance, positions, rule,
    effective: { ...dates, ...costs, strategy: rule.type, ...shape(r.parameters, Object.keys(rule.parameters)),
      strategy_version: integer(r.strategy_version, 1, 1), replay_sha256: digest(r.replay_sha256),
      opening_schedule_sha256: digest(r.opening_schedule_sha256), financial_trace_sha256: digest(r.financial_trace_sha256),
      run_sha256: who.hash, availability_cutoff: config.cutoff, execution_model: r.execution_model,
      execution_version: integer(r.execution_version, 1, 1), accounting_model: r.accounting_model,
      accounting_version: integer(r.accounting_version, 1, 1), annualization: r.annualization } };
}
export type Summary = ReturnType<typeof decodeSummary>;
export type Dataset = 'equity' | 'bars' | 'events' | 'decisions';
export type Disposition = 'fill' | 'missing' | 'insufficient_cash' | 'deferred';
export interface Query { after: number; slot: number; disposition?: Disposition; detail?: boolean }

export function decodePage<K extends Dataset>(value: unknown, kind: K, summary: Summary, q: Query) {
  const data = envelope(value, 'run_id', 'run_sha256', 'after', 'extent', 'slot', 'series', 'disposition', 'rows', 'next_after');
  identified(data, summary.who);
  const limit = q.detail ? 1 : kind === 'bars' || kind === 'equity' ? 256 : 64;
  const total = kind === 'equity' ? summary.sessions - summary.warmup : kind === 'bars' ? summary.sessions
    : kind === 'events' ? summary.events : summary.sessions * summary.positions.length;
  const key = nullable(data.series, series);
  requireValue(data.after === q.after && data.extent === total && data.slot === q.slot && data.disposition === (q.disposition ?? null)
    && (q.slot === 0 ? key === null : key && summary.positions[q.slot - 1] && sameSeries(summary.positions[q.slot - 1]!.key, key)));
  let prev = q.after, prevDate = '', prevTime = '', prevSequence = 0, prevOrder = 0;
  const rows = list(data.rows, limit).map((raw): EquityRow | PriceRow | EventRow | DecisionRow => {
    const row = shape(raw, ['index', ...({ equity: ['sequence', 'date', 'available_at', 'cash', 'equity', 'invested', 'stale_holdings', 'drawdown'],
      bars: ['bar', 'warmup', 'available_at', 'fast', 'slow', 'fill'], events: ['sequence', 'slot', 'date', 'opens_at', 'disposition', 'intent', 'attempt'],
      decisions: ['slot', 'intent'] }[kind])]);
    const index = integer(row.index, prev + 1, total);
    requireValue(kind !== 'equity' && !q.detail || index === prev + 1);
    prev = index;
    if (kind === 'equity' || kind === 'bars') {
      const bar = kind === 'bars' ? decodeBar(shape(row.bar, ['timestamp', 'open', 'high', 'low', 'close', 'volume'])) : null;
      const date = bar ? bar.timestamp.slice(0, 10) : calendarDate(row.date);
      const available = timestamp(row.available_at);
      requireValue(date > prevDate && available > prevTime && date >= summary.effective.replay_start && date <= summary.effective.replay_end);
      prevDate = date; prevTime = available;
      if (bar) {
        const warmup = flag(row.warmup), fast = nullable(row.fast, ratio), slow = nullable(row.slow, ratio);
        const fill = nullable(row.fill, value => {
          const f = list(value, 2); requireValue(f.length === 2 && !warmup);
          return [integer(f[0], 1, summary.events), oneOf(f[1], ['buy', 'sell'])] as const;
        });
        requireValue(warmup === (index <= summary.warmup) && warmup === (date < summary.effective.evaluation_start)
          && (fast === null || summary.rule.type === 'dual_sma' || summary.rule.type === 'rsi')
          && (slow === null || summary.rule.type === 'dual_sma') && available > bar.timestamp);
        return { index, date, available, bar, warmup, fast, slow, fill };
      }
      requireValue(row.sequence === index + summary.warmup && date >= summary.effective.evaluation_start);
      const drawdown = ratio(row.drawdown);
      requireValue(chartCoordinate(drawdown) >= -1 && chartCoordinate(drawdown) <= 0);
      return { index, date, available, ...fields(row, ['cash', 'equity', 'invested'], unsignedMoney), drawdown,
        stale: integer(row.stale_holdings, 0, summary.positions.length) };
    }
    const slot = integer(row.slot, 1, summary.positions.length);
    requireValue(q.slot === 0 || q.slot === slot);
    const intent = nullable(row.intent, v => target(v, summary.sessions, false));
    if (kind === 'decisions') {
      requireValue(intent && intent.sequence > summary.warmup && index === (intent.sequence - 1) * summary.positions.length + slot);
      return { index, slot, intent };
    }
    const sequence = integer(row.sequence, 1, summary.sessions);
    const disposition = oneOf(row.disposition, ['fill', 'missing', 'insufficient_cash']);
    const attempt = nullable(row.attempt, v => {
      const a = shape(v, ['side', ...attemptAmounts, ...attemptQuantities]);
      return { side: oneOf(a.side, ['buy', 'sell']), ...fields(a, attemptAmounts, money),
        ...fields(a, attemptQuantities, v => decimal(v, false)) };
    });
    const date = calendarDate(row.date), opens_at = timestamp(row.opens_at);
    const order = (attempt?.side === 'buy' ? 2 : attempt ? 1 : 0) * maxSlots + slot;
    requireValue(date === opens_at.slice(0, 10) && (!intent || intent.sequence < sequence && intent.available_at < opens_at)
      && (disposition === 'missing') === (attempt === null) && (!attempt || intent)
      && (sequence > summary.warmup || disposition === 'missing' && intent === null)
      && (!q.disposition || q.disposition === disposition || q.disposition === 'deferred' && disposition !== 'fill')
      && (sequence > prevSequence || sequence === prevSequence && order > prevOrder && date === prevDate)
      && (sequence === prevSequence || date > prevDate));
    prevSequence = sequence; prevOrder = order; prevDate = date;
    return { index, slot, sequence, date, opens_at, disposition, intent, attempt };
  });
  const next = nullable(data.next_after, v => integer(v, q.after + 1, total - 1));
  requireValue(next === null || rows.length === limit && next === prev);
  if (kind === 'equity') requireValue(rows.length === Math.min(limit, total - q.after) && (next === null) === (prev === total));
  if (kind === 'events' && q.slot === 0 && !q.disposition && !q.detail) {
    requireValue(rows.length === Math.min(limit, total - q.after) && (next === null) === (prev === total)
      && rows.every((r, i) => r.index === q.after + i + 1));
  }
  if (q.detail) requireValue(rows.length === 1 && next === null);
  return { rows, next };
}

interface ChartRow { index: number; date: string; available: string }
export interface PriceRow extends ChartRow {
  bar: ReturnType<typeof decodeBar>; warmup: boolean; fast: string | null; slow: string | null;
  fill: readonly [number, 'buy' | 'sell'] | null;
}
export interface EquityRow extends ChartRow { cash: string; equity: string; invested: string; drawdown: string; stale: number }
export interface EventRow {
  index: number; slot: number; sequence: number; date: string; opens_at: string; disposition: Exclude<Disposition, 'deferred'>;
  intent: ReturnType<typeof target> | null;
  attempt: (Record<(typeof attemptAmounts | typeof attemptQuantities)[number], string> & { side: 'buy' | 'sell' }) | null;
}
export interface DecisionRow { index: number; slot: number; intent: ReturnType<typeof target> }