// SPDX-License-Identifier: Apache-2.0
// Version 2 documents of the one-minute research mode.
import { calendarDate, ContractError, decimal, decodeBar, record, timestamp } from './contracts.ts';
import { decodeSeriesIdentity, sameSeries, shape } from './history-contracts.ts';
import type { SeriesIdentity } from './history-contracts.ts';
import { minuteLabel } from './minute-contracts.ts';
import { chartCoordinate, digest, fields, finance, flag, instanceId, integer, list, maxSlots, money, nullable, oneOf, pattern,
  ratio, requireValue, runId, strategy, unsignedMoney } from './research-contracts.ts';
import type { Disposition, Identity, Query } from './research-contracts.ts';
import { decodeBenchmark } from './research-comparison-contracts.ts';
import { attemptAmounts, attemptQuantities, checkDecisions, checkEvents, checkFills, checkPoints, checkPrices, checkSummary, expectedRows,
  secondsBetween, type Trail } from './research-minute-checks.ts';

export const minuteLimits = { series: 32, releases: 4_096, slots: 131_072 } as const;
export const minuteFinance = ['starting_capital', 'maximum_target_quantity', 'fixed_commission', 'commission_bps',
  'slippage_bps', 'sessions_per_year'] as const;
export const minuteLabels = ['replay_start', 'evaluation_start', 'replay_end'] as const;
const accountKeys = ['starting_capital', 'final_cash', 'final_invested_value', 'final_equity', 'net_profit', 'remaining_basis',
  'realized_pnl', 'unrealized_pnl', 'commissions', 'modeled_slippage', 'buy_notional', 'sell_notional'] as const;
const executionKeys = ['scheduled_slots', 'observations', 'accepted_intentions', 'buy_fills', 'sell_fills', 'cash_deferrals',
  'missing_openings', 'unresolved_final_targets'] as const;
const positionAmounts = ['remaining_basis', 'invested_value', 'realized_pnl', 'unrealized_pnl'] as const;
export const rowLimits = { bars: 256, equity: 192, sessions: 192, events: 48, decisions: 64 } as const;
export type MinuteDataset = keyof typeof rowLimits;
export type Execution = 'fill' | 'missing' | 'insufficient_cash';
const executions = ['fill', 'missing', 'insufficient_cash'] as const;

function versioned(value: unknown, ...keys: string[]) {
  const data = shape(value, ['schema_version', ...keys]);
  if (data.schema_version !== 2) throw new ContractError('Unsupported minute research schema.');
  return data;
}
export function minuteSeries(value: unknown): SeriesIdentity {
  const key = decodeSeriesIdentity(value);
  requireValue(key.adjustment === 'raw' && key.timeframe === '1Min' && key.currency === 'USD');
  return key;
}
function range(data: Record<string, unknown>) {
  const labels = fields(data, minuteLabels, minuteLabel);
  requireValue(labels.replay_start <= labels.evaluation_start && labels.evaluation_start <= labels.replay_end);
  return { ...labels, missing_policy: oneOf(data.missing_policy, ['complete', 'allow-missing']) };
}
function costs(data: Record<string, unknown>) {
  const { periods_per_year: sessions_per_year, ...rest } = finance({ ...data, periods_per_year: data.sessions_per_year });
  return { ...rest, sessions_per_year };
}
export function decodeMinuteSettings(value: unknown, count: number, scope?: { replay_start: string; replay_end: string }) {
  const compared = Object.hasOwn(record(value), 'benchmark');
  const data = versioned(value, 'series', ...minuteLabels, 'missing_policy', ...minuteFinance, 'strategy', ...(compared ? ['benchmark'] : []));
  const ids = list(data.series, count).map(id => integer(id, 1, count));
  requireValue(ids.length && new Set(ids).size === ids.length);
  const labels = range(data), money = costs(data), rule = shape(data.strategy, ['type', 'parameters']);
  if (scope) requireValue(labels.replay_start >= scope.replay_start && labels.replay_end <= scope.replay_end);
  return { schema_version: 2 as const, series: ids.sort((a, b) => a - b), ...labels, ...money,
    strategy: strategy(rule.type, rule.parameters, money.maximum_target_quantity),
    ...(compared && { benchmark: decodeBenchmark(data.benchmark, ids, money.maximum_target_quantity) }) };
}
export type MinuteSettings = ReturnType<typeof decodeMinuteSettings>;
// Counts come from the trusted calendar in Ada, never from the inputs.
function decodeSize(value: unknown, series: number) {
  const data = shape(value, ['releases', 'warmup_releases', 'slots', 'runnable']);
  const releases = integer(data.releases, 1, Number.MAX_SAFE_INTEGER), slots = integer(data.slots, 1, Number.MAX_SAFE_INTEGER);
  const warmup = integer(data.warmup_releases, 0, releases - 1), runnable = flag(data.runnable);
  requireValue(slots === releases * series && runnable === (releases <= minuteLimits.releases && slots <= minuteLimits.slots));
  return { releases, warmup, slots, runnable };
}
export type MinuteSize = ReturnType<typeof decodeSize>;
export function decodeApplied(value: unknown, count: number, scope: { replay_start: string; replay_end: string }) {
  const data = versioned(value, 'settings', 'size'), settings = decodeMinuteSettings(data.settings, count, scope);
  const size = decodeSize(data.size, settings.series.length);
  requireValue(size.runnable);
  return { settings, size };
}
export function decodeMinuteConfiguration(value: unknown) {
  const data = versioned(value, 'mode', 'instance', 'approved_series', 'calendar', 'availability_lag_seconds',
    'availability_cutoff', 'limits', 'settings', 'size');
  requireValue(data.mode === 'minute');
  const approved = list(data.approved_series, maxSlots).map(minuteSeries);
  requireValue(approved.length && new Set(approved.map(k => k.symbol)).size === approved.length);
  const limits = shape(data.limits, ['series', 'releases', 'slots']);
  requireValue(limits.series === minuteLimits.series && limits.releases === minuteLimits.releases && limits.slots === minuteLimits.slots);
  const c = shape(data.calendar, ['calendar_id', 'timezone', 'from_date', 'through_date', 'intervals', 'sha256']);
  const text = (v: unknown) => pattern(v, /^[\x21-\x7e]{1,128}(?![\s\S])/);
  const calendar = { calendar_id: text(c.calendar_id), timezone: text(c.timezone), from_date: calendarDate(c.from_date),
    through_date: calendarDate(c.through_date), intervals: integer(c.intervals, 1, 16_384), sha256: digest(c.sha256) };
  const settings = decodeMinuteSettings(data.settings, approved.length);
  requireValue(settings.series.length === approved.length && !settings.benchmark);
  const lag = integer(data.availability_lag_seconds, 0, 604_800), cutoff = timestamp(data.availability_cutoff);
  requireValue(secondsBetween(settings.replay_end, cutoff) >= 60 + lag);
  return { instance: instanceId(data.instance), approved, calendar, lag, cutoff, settings, size: decodeSize(data.size, approved.length) };
}
export type MinuteConfiguration = ReturnType<typeof decodeMinuteConfiguration>;

function source(data: Record<string, unknown>, releases: number, lag: number) {
  const label = minuteLabel(data.label), available_at = timestamp(data.available_at);
  requireValue(secondsBetween(label, available_at) === 60 + lag);
  return { sequence: integer(data.sequence, 1, releases), label, available_at };
}
export function decodeTarget(value: unknown, releases: number, lag: number) {
  const data = shape(value, ['sequence', 'label', 'available_at', 'target']);
  return { ...source(data, releases, lag), target: decimal(data.target, false) };
}
function decodeLocation(value: unknown, valuations: number, warmup: number, lag: number) {
  const data = shape(value, ['evaluation', 'sequence', 'day', 'interval', 'label', 'at', 'equity']);
  const evaluation = integer(data.evaluation, 0, valuations), label = minuteLabel(data.label), at = timestamp(data.at);
  requireValue(data.sequence === warmup + Math.max(evaluation, 1) && secondsBetween(label, at) === (evaluation ? 60 + lag : 0));
  return { evaluation, sequence: data.sequence as number, day: calendarDate(data.day), interval: integer(data.interval, 1, 16_384),
    label, at, equity: unsignedMoney(data.equity) };
}
export type Location = ReturnType<typeof decodeLocation>;
export function decodeView(value: unknown, count: number, valuations: number, warmup: number, lag: number) {
  const data = shape(value, ['count', 'undefined_returns', 'stale_valuations', 'net_profit', 'total_return', 'mean_return',
    'deviation', 'sharpe', 'maximum_drawdown']);
  const d = shape(data.maximum_drawdown, ['loss', 'fraction', 'peak', 'trough', 'recovery']);
  const place = (v: unknown) => nullable(v, x => decodeLocation(x, valuations, warmup, lag));
  const drawdown = { loss: unsignedMoney(d.loss), fraction: ratio(d.fraction), peak: place(d.peak), trough: place(d.trough), recovery: place(d.recovery) };
  const lost = drawdown.loss !== '0.00000000';
  requireValue(integer(data.count, 1, valuations) === count && lost === (drawdown.peak !== null) && lost === (drawdown.trough !== null)
    && (!lost || drawdown.peak!.at < drawdown.trough!.at) && (!drawdown.recovery || lost && drawdown.recovery.at > drawdown.trough!.at));
  return { count, undefined_returns: integer(data.undefined_returns, 0, count), stale_valuations: integer(data.stale_valuations, 0, count),
    net_profit: money(data.net_profit), total_return: ratio(data.total_return), mean_return: nullable(data.mean_return, ratio),
    deviation: nullable(data.deviation, ratio), sharpe: nullable(data.sharpe, ratio), drawdown };
}
export type PerformanceView = ReturnType<typeof decodeView>;

export function decodeMinuteSummary(value: unknown, who: Identity, config: MinuteConfiguration) {
  // Present exactly when the run was compared with a benchmark.
  const compared = Object.hasOwn(record(value), 'comparison_sha256');
  const data = versioned(value, ...(compared ? ['comparison_sha256'] : []), 'run_id', 'run_sha256', 'releases', 'warmup_releases', 'sessions', 'events', 'baseline', 'report');
  requireValue(runId(data.run_id) === who.id && digest(data.run_sha256) === who.hash);
  const releases = integer(data.releases, 1, minuteLimits.releases), warmup = integer(data.warmup_releases, 0, releases - 1);
  const valuations = releases - warmup, sessions = integer(data.sessions, 1, valuations), lag = config.lag;
  const b = shape(data.baseline, ['capital', 'opens_at', 'day']);
  const capital = unsignedMoney(b.capital), opens = minuteLabel(b.opens_at), day = calendarDate(b.day);
  const report = shape(data.report, ['run', 'portfolio', 'performance', 'execution', 'positions']);
  const portfolio = fields(shape(report.portfolio, accountKeys), accountKeys, money);
  const execution = fields(shape(report.execution, executionKeys), executionKeys, v => integer(v, 0, minuteLimits.slots));
  const p = shape(report.performance, ['releases', 'sessions', 'sessions_with_stale', 'annualized_volatility', 'annualized_sharpe', 'cagr']);
  const performance = { releases: decodeView(p.releases, valuations, valuations, warmup, lag),
    sessions: decodeView(p.sessions, sessions, valuations, warmup, lag), sessions_with_stale: integer(p.sessions_with_stale, 0, sessions),
    ...fields(p, ['annualized_volatility', 'annualized_sharpe', 'cagr'], v => nullable(v, ratio)) };
  const r = shape(report.run, ['strategy', 'strategy_version', 'parameters', 'run_sha256', 'replay_sha256', 'financial_trace_sha256',
    ...minuteLabels, 'availability_lag_seconds', 'availability_cutoff', 'missing_policy', 'execution_model', 'accounting_model',
    'performance_model', ...minuteFinance.slice(1)]);
  const labels = range(r), terms = costs({ ...r, starting_capital: capital });
  requireValue(labels.replay_start >= config.settings.replay_start && labels.replay_end <= config.settings.replay_end
    && r.availability_lag_seconds === lag && timestamp(r.availability_cutoff) === config.cutoff && digest(r.run_sha256) === who.hash
    && r.strategy_version === 1 && r.execution_model === 'cash-constrained-next-eligible-minute-open'
    && r.accounting_model === 'weighted-average-usd-v1' && r.performance_model === 'release-and-session-returns-zero-risk-free-act365-v1');
  const rule = strategy(r.strategy, r.parameters, terms.maximum_target_quantity, true);
  const positions = list(report.positions, config.approved.length).map(item => {
    const q = shape(item, ['series', 'shares', ...positionAmounts, 'mark', 'desired', 'unresolved']), key = minuteSeries(q.series);
    requireValue(config.approved.some(k => sameSeries(k, key)));
    const mark = nullable(q.mark, v => {
      const m = shape(v, ['price', 'sequence', 'day', 'label', 'available_at', 'stale']), from = source(m, releases, lag);
      const stale = flag(m.stale);
      requireValue(stale === (from.sequence !== releases));
      return { ...from, day: calendarDate(m.day), price: decimal(m.price, true), stale };
    });
    const goal = (v: unknown) => nullable(v, t => decodeTarget(t, releases, lag));
    return { key, shares: decimal(q.shares, false), ...fields(q, positionAmounts, money), mark, desired: goal(q.desired), unresolved: goal(q.unresolved) };
  });
  const order = (k: SeriesIdentity) => [k.provider, k.symbol, k.feed, k.adjustment, k.timeframe, k.currency, k.asof].join('\0');
  const events = integer(data.events, 0, releases * positions.length);
  requireValue(positions.length && positions.every((q, i) => !i || order(positions[i - 1]!.key) < order(q.key))
    && execution.scheduled_slots === releases * positions.length
    && execution.scheduled_slots - execution.observations === execution.missing_openings
    && events === execution.buy_fills + execution.sell_fills + execution.cash_deferrals + execution.missing_openings
    && positions.filter(q => q.unresolved).length === execution.unresolved_final_targets
    && capital === portfolio.starting_capital && opens === labels.evaluation_start
    && performance.releases.net_profit === portfolio.net_profit && performance.sessions.net_profit === portfolio.net_profit);
  const summary = { who, comparison: compared ? digest(data.comparison_sha256) : null, releases, warmup, valuations, sessions, events, capital, opens, day, lag, calendar: config.calendar, portfolio, execution, performance, positions, rule, labels,
    effective: { ...labels, ...terms, strategy: rule.type, strategy_version: 1, ...rule.parameters, availability_lag_seconds: lag,
      availability_cutoff: config.cutoff, execution_model: r.execution_model as string, accounting_model: r.accounting_model as string,
      performance_model: r.performance_model as string, calendar_sha256: config.calendar.sha256, replay_sha256: digest(r.replay_sha256),
      financial_trace_sha256: digest(r.financial_trace_sha256), run_sha256: who.hash } };
  checkSummary(summary);
  return summary;
}
export type MinuteSummary = ReturnType<typeof decodeMinuteSummary>;

function decodePrice(row: Record<string, unknown>, index: number, s: MinuteSummary, fresh: { before: string }) {
  const bar = decodeBar(shape(row.bar, ['timestamp', 'open', 'high', 'low', 'close', 'volume'])), warmup = flag(row.warmup);
  const label = minuteLabel(bar.timestamp), available = timestamp(row.available_at);
  const fast = nullable(row.fast, ratio), slow = nullable(row.slow, ratio), decision = nullable(row.decision, v => decimal(v, false));
  const event = nullable(row.event, v => {
    const e = list(v, 3);
    requireValue(e.length === 3);
    return { index: integer(e[0], 1, s.events), side: oneOf(e[1], ['buy', 'sell']), disposition: oneOf(e[2], ['fill', 'insufficient_cash']) };
  });
  requireValue(label > fresh.before && secondsBetween(label, available) === 60 + s.lag && label >= s.labels.replay_start
    && label <= s.labels.replay_end && warmup === (index <= s.warmup) && warmup === (label < s.labels.evaluation_start)
    && !(warmup && (event || decision !== null)) && (fast === null || s.rule.type === 'dual_sma' || s.rule.type === 'rsi')
    && (slow === null || s.rule.type === 'dual_sma'));
  fresh.before = label;
  return { index, day: calendarDate(row.day), interval: integer(row.interval, 1, 16_384), available, warmup, bar, fast, slow, decision, event };
}
export type MinutePrice = ReturnType<typeof decodePrice>;

function decodePoint(row: Record<string, unknown>, index: number, s: MinuteSummary, sessions: boolean, prior: { last: number; day: string }) {
  const first = sessions ? integer(row.first_evaluation, 1, s.valuations) : index;
  const last = sessions ? integer(row.last_evaluation, first, s.valuations) : index;
  const count = sessions ? integer(row.count, 1, s.valuations) : 1, day = calendarDate(row.day);
  const label = minuteLabel(row.label), available = timestamp(row.available_at), drawdown = ratio(row.drawdown);
  const loss = unsignedMoney(row.loss), at = chartCoordinate(drawdown), stale = integer(row.stale_held, 0, s.positions.length);
  // A page may start anywhere, so the first row of a page has no predecessor.
  requireValue(count === last - first + 1 && row.sequence === last + s.warmup && secondsBetween(label, available) === 60 + s.lag
    && (prior.last === 0 || first === prior.last + 1 && (sessions ? day > prior.day : day >= prior.day))
    && at >= -1 && at <= 0 && (at === 0) === (loss === '0.00000000'));
  prior.last = last; prior.day = day;
  return { index, sequence: last + s.warmup, first, last, count, day, interval: integer(row.interval, 1, 16_384), label, available,
    ...fields(row, ['equity', 'cash', 'invested'], unsignedMoney), change: money(row.change),
    period_return: nullable(row.period_return, ratio), peak: integer(row.peak_evaluation, 0, last), loss, drawdown, stale,
    stale_flat: integer(row.stale_flat, 0, s.positions.length), any_stale: sessions ? flag(row.any_stale) : stale > 0 };
}
export type MinutePoint = ReturnType<typeof decodePoint>;

function decodeAttempt(value: unknown) {
  const a = shape(value, ['side', ...attemptAmounts, ...attemptQuantities]);
  return { side: oneOf(a.side, ['buy', 'sell']), ...fields(a, attemptAmounts, money), ...fields(a, attemptQuantities, x => decimal(x, false)) };
}
export type Attempt = ReturnType<typeof decodeAttempt>;
function decodeEvent(row: Record<string, unknown>, index: number, s: MinuteSummary) {
  const sequence = integer(row.sequence, 1, s.releases), slot = integer(row.slot, 1, s.positions.length);
  const opens_at = minuteLabel(row.opens_at), disposition = oneOf(row.disposition, executions);
  const intent = nullable(row.intent, v => {
    const { delay_seconds, ...rest } = shape(v, ['sequence', 'label', 'available_at', 'target', 'delay_seconds']);
    const from = decodeTarget(rest, s.releases, s.lag), delay = integer(delay_seconds, 1, Number.MAX_SAFE_INTEGER);
    // Only an opening strictly later than availability can act on a decision.
    requireValue(from.available_at < opens_at && from.sequence > s.warmup && delay === secondsBetween(from.available_at, opens_at));
    return { ...from, delay };
  });
  const attempt = nullable(row.attempt, decodeAttempt);
  requireValue((disposition === 'missing') === (attempt === null) && (!attempt || intent)
    && (sequence > s.warmup ? opens_at >= s.labels.evaluation_start : disposition === 'missing' && !intent));
  return { index, sequence, slot, day: calendarDate(row.day), interval: integer(row.interval, 1, 16_384), opens_at, disposition, intent, attempt };
}
export type MinuteEvent = ReturnType<typeof decodeEvent>;

function decodeDecision(row: Record<string, unknown>, index: number, s: MinuteSummary) {
  const slot = integer(row.slot, 1, s.positions.length), from = source(row, s.releases, s.lag);
  requireValue(row.evaluation === from.sequence - s.warmup && from.sequence > s.warmup
    && index === (from.sequence - 1) * s.positions.length + slot);
  return { index, slot, evaluation: from.sequence - s.warmup, day: calendarDate(row.day), interval: integer(row.interval, 1, 16_384), ...from,
    target: decimal(row.target, false) };
}
export type MinuteDecision = ReturnType<typeof decodeDecision>;
interface Rows { bars: MinutePrice; equity: MinutePoint; sessions: MinutePoint; events: MinuteEvent; decisions: MinuteDecision }
const timing = ['day', 'interval'] as const;
const point = ['sequence', ...timing, 'label', 'available_at', 'equity', 'cash', 'invested', 'stale_held', 'stale_flat', 'change', 'period_return',
  'peak_evaluation', 'loss', 'drawdown'] as const;
const rowKeys: Record<MinuteDataset, readonly string[]> = {
  bars: [...timing, 'available_at', 'warmup', 'bar', 'fast', 'slow', 'decision', 'event'], equity: point,
  sessions: [...point, 'first_evaluation', 'last_evaluation', 'count', 'any_stale'],
  events: ['sequence', ...timing, 'slot', 'opens_at', 'disposition', 'intent', 'attempt'],
  decisions: ['sequence', ...timing, 'evaluation', 'slot', 'label', 'available_at', 'target'],
};

// A page is accepted only for the run, resource, instrument and filter asked for.
// `trail` says what the preceding ledger pages held; a first page needs none.
export function decodeMinutePage<K extends MinuteDataset>(value: unknown, kind: K, s: MinuteSummary, q: Query,
  trail: Trail | undefined = q.after ? undefined : { seen: 0 }): { rows: Rows[K][]; next: number | null; trail?: Trail } {
  const data = versioned(value, 'run_id', 'run_sha256', 'after', 'extent', 'slot', 'series', 'disposition', 'rows', 'next_after');
  const total = { bars: s.releases, equity: s.valuations, sessions: s.sessions, events: s.events, decisions: s.releases * s.positions.length }[kind];
  const limit = q.detail ? 1 : rowLimits[kind], key = nullable(data.series, minuteSeries);
  requireValue(runId(data.run_id) === s.who.id && digest(data.run_sha256) === s.who.hash && data.after === q.after && data.extent === total
    && data.slot === q.slot && data.disposition === (q.disposition ?? null)
    && (q.slot === 0 ? key === null : key && s.positions[q.slot - 1] && sameSeries(s.positions[q.slot - 1]!.key, key)));
  const dense = kind === 'equity' || kind === 'sessions' || kind === 'bars' && s.labels.missing_policy === 'complete' || Boolean(q.detail) || kind === 'events' && !q.slot && !q.disposition;
  const fresh = { before: '' }, prior = { last: 0, day: '' };
  const matches = (d: Execution, wanted: Disposition | undefined) => !wanted || wanted === d || wanted === 'deferred' && d !== 'fill';
  let previous = q.after;
  const rows = list(data.rows, limit).map(raw => {
    const row = shape(raw, ['index', ...rowKeys[kind]]), index = integer(row.index, previous + 1, total);
    requireValue(!dense || index === previous + 1);
    previous = index;
    if (kind === 'bars') return decodePrice(row, index, s, fresh);
    if (kind === 'equity' || kind === 'sessions') return decodePoint(row, index, s, kind === 'sessions', prior);
    const item = kind === 'events' ? decodeEvent(row, index, s) : decodeDecision(row, index, s);
    requireValue((!q.slot || item.slot === q.slot) && (!('disposition' in item) || matches(item.disposition, q.disposition)));
    return item;
  }) as Rows[K][];
  const next = nullable(data.next_after, v => integer(v, q.after + 1, total - 1));
  requireValue((next === null || rows.length === limit && next === previous) && (!q.detail || rows.length === 1 && next === null)
    && (!dense || q.detail || rows.length === Math.min(limit, total - q.after) && (next === null) === (previous === total)));
  if (kind === 'bars') checkPrices(rows as MinutePrice[], s, q.slot, q.after, false);
  else if (kind === 'equity' || kind === 'sessions') checkPoints(rows as MinutePoint[], s, kind === 'sessions', q.after === 0, next === null);
  else {
    const previous = kind === 'events' ? checkEvents(rows as MinuteEvent[], s, trail?.previous)
      : checkDecisions(rows as MinuteDecision[], s, trail?.previous);
    if (q.detail) return { rows, next };
    const expected = expectedRows(kind, s, q), seen = (trail?.seen ?? 0) + rows.length;
    requireValue(expected === null || seen <= expected && (!trail || (next === null) === (seen === expected)));
    const totals = q.disposition === 'fill' ? checkFills(rows as MinuteEvent[], s, q.slot, trail, next === null) : undefined;
    if (trail) return { rows, next, trail: { seen, ...(previous && { previous }), ...(totals && { totals }) } };
  }
  return { rows, next };
}
