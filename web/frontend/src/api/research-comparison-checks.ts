// SPDX-License-Identifier: Apache-2.0
// Relations between the comparison, its paired observations and the strategy
// result. As in research-minute-checks.ts, nothing here produces a value to
// display. Money and shares are compared exactly, as ticks of 0.00000001.
import { requireValue } from './research-contracts.ts';
import type { Comparison, Pair, PairedClock, RelativeView, Side } from './research-comparison-contracts.ts';
import { checkLabel, checkMoment, checkStep, near, priceMoment, sameMoment, secondsBetween, ticks, unit, zero } from './research-minute-checks.ts';
import type { MinutePoint, MinutePrice, MinuteSummary, PerformanceView } from './research-minute-contracts.ts';

const bps = 10_000n;
// Nearest integer with exact halves going to the even one, as in the ledger.
function halfEven(n: bigint, d: bigint) { const q = n / d, twice = 2n * (n % d); return twice > d || twice === d && q % 2n === 1n ? q + 1n : q; }
// An approximate ratio, absent exactly when its denominator is zero.
const agrees = (text: string | null, part: bigint, whole: bigint) => whole === 0n ? text === null : text !== null && near(text, part, whole);
// Integers beyond the range of Number, as leading digits and an exponent.
function size(n: bigint): [number, number] { const text = String(n < 0n ? -n : n), kept = text.slice(0, 18); return [Number(kept) * (n < 0n ? -1 : 1), text.length - kept.length]; }
function quotient(n: bigint, d: bigint) { const [a, x] = size(n), [b, y] = size(d); return a / b * 10 ** (x - y); }
const close = (text: string, wanted: number) => Math.abs(Number(text) - wanted) <= 1e-9 * Math.abs(wanted);

// What a purchase of `shares` costs at an unadjusted price.
function purchase(s: MinuteSummary, price: bigint, shares: bigint) {
  const e = s.effective, adjusted = (price * (bps + BigInt(e.slippage_bps)) + bps - 1n) / bps, notional = halfEven(adjusted * shares, unit);
  const commission = ticks(e.fixed_commission) + halfEven(notional * BigInt(e.commission_bps), bps);
  return { price: adjusted, notional, commission, slippage: notional - halfEven(price * shares, unit), total: notional + commission };
}

function checkSizing(c: Comparison, s: MinuteSummary) {
  const { policy: p, execution: e } = c, target = ticks(e.desired!.target), close = ticks(e.decision_close!);
  if (p.mode === 'fixed_shares') { requireValue(e.desired!.target === p.shares); return; }
  // The greatest quantity whose estimated cost fits the budget.
  const budget = ticks(s.capital) * BigInt(p.allocation!) / bps, ceiling = ticks(s.effective.maximum_target_quantity);
  requireValue(target <= ceiling && (target === 0n || purchase(s, close, target).total <= budget)
    && (target === ceiling || budget === 0n || purchase(s, close, target + 1n).total > budget));
}
function checkExecution(c: Comparison, s: MinuteSummary) {
  const { policy, execution: e, account: a } = c, fill = e.acquisition, wanted = e.desired, mark = policy.slot ? s.positions[policy.slot - 1]!.mark : null;
  const capital = ticks(s.capital), observed = mark !== null && mark.sequence > s.warmup;
  requireValue(e.outcome === (policy.mode === 'cash' ? 'cash' : !wanted ? 'no_decision' : fill ? 'acquired' : wanted.target === zero ? 'zero_target' : 'pending')
    && (wanted === null) === (e.decision_close === null) && (policy.mode === 'cash' ? !wanted : (wanted !== null) === observed)
    && e.buy_fills === (fill ? 1 : 0) && e.shares === (fill ? wanted!.target : zero)
    && (e.outcome === 'pending' ? e.unresolved?.sequence === wanted!.sequence && e.unresolved.target === wanted!.target && e.unresolved.label === wanted!.label : e.unresolved === null)
    && (e.outcome === 'pending' || e.outcome === 'acquired' || e.cash_deferrals === 0));
  if (wanted) {
    checkLabel(s, wanted.sequence, wanted.label); checkSizing(c, s);
    requireValue(wanted.sequence > s.warmup && wanted.sequence <= mark!.sequence && (wanted.sequence < mark!.sequence || e.decision_close === mark!.price)
      && e.cash_deferrals <= mark!.sequence - wanted.sequence);
  }
  if (fill) {
    const cost = purchase(s, ticks(fill.open), ticks(fill.quantity));
    checkMoment(s, fill);
    // An opening at the second of availability is too early.
    requireValue(fill.quantity === wanted!.target && fill.label > wanted!.available_at && fill.delay === secondsBetween(wanted!.available_at, fill.label)
      && fill.sequence > wanted!.sequence && e.cash_deferrals < fill.sequence - wanted!.sequence && ticks(fill.price) === cost.price && ticks(fill.notional) === cost.notional
      && ticks(fill.commission) === cost.commission && ticks(fill.slippage) === cost.slippage && ticks(fill.cash_before) === capital
      && ticks(fill.cash_after) === capital - cost.total && cost.total <= capital);
  }
  // One purchase and no sale explain the whole account.
  requireValue(a.buy_notional === (fill?.notional ?? zero) && a.commissions === (fill?.commission ?? zero) && a.modeled_slippage === (fill?.slippage ?? zero)
    && a.sell_notional === zero && a.realized_pnl === zero && a.final_cash === (fill?.cash_after ?? s.capital)
    && ticks(a.remaining_basis) === ticks(a.buy_notional) + ticks(a.commissions) && ticks(a.final_equity) === ticks(a.final_cash) + ticks(a.final_invested_value)
    && ticks(a.final_invested_value) === (fill ? halfEven(ticks(mark!.price) * ticks(fill.quantity), unit) : 0n)
    && ticks(a.net_profit) === ticks(a.final_equity) - capital && ticks(a.unrealized_pnl) === ticks(a.final_invested_value) - ticks(a.remaining_basis));
}
function checkRelative(v: RelativeView) {
  const { fraction, peak, trough, recovery } = v.drawdown, complete = v.undefined === 0;
  requireValue((v.mean !== null) === complete && (v.tracking_error !== null) === (complete && v.count > 1)
    && (v.information_ratio !== null) === (v.tracking_error !== null && Number(v.tracking_error) > 0) && (peak === null) === (trough === null)
    && (trough !== null) === (fraction !== null && Number(fraction) !== 0) && (trough === null || peak! < trough) && (recovery === null || trough !== null && recovery > trough));
  if (v.tracking_error !== null) requireValue(Number(v.tracking_error) >= 0);
  if (v.information_ratio !== null) requireValue(close(v.information_ratio, Number(v.mean) / Number(v.tracking_error)));
}
// The comparison document against the summary of the same run.
export function checkComparison(c: Comparison, s: MinuteSummary) {
  const { identity: id, costs, relative: r, account: a } = c, p = s.portfolio, capital = ticks(s.capital);
  const own = ticks(p.final_equity), other = ticks(a.final_equity), excess = own - other, spent = ticks(p.commissions) + ticks(p.modeled_slippage);
  const passive = ticks(a.commissions) + ticks(a.modeled_slippage), year = Math.sqrt(s.effective.sessions_per_year);
  requireValue(id.strategy_trace_sha256 === s.effective.financial_trace_sha256 && id.strategy_replay_sha256 === s.effective.replay_sha256
    && id.benchmark_replay_sha256 === s.effective.replay_sha256 && id.comparison_sha256 === s.comparison);
  checkExecution(c, s);
  requireValue(ticks(costs.strategy) === spent && ticks(costs.benchmark) === passive && ticks(costs.difference) === spent - passive
    && ticks(costs.excess_before_costs) === excess + spent - passive && ticks(r.excess_profit) === excess && near(r.excess_return, excess, capital)
    && agrees(r.terminal_wealth, own, other) && agrees(r.cumulative_return, excess, other));
  for (const clock of ['releases', 'sessions'] as const) {
    const view = c.performance[clock];
    checkRelative(r[clock]);
    requireValue(view.net_profit === a.net_profit && near(view.total_return, ticks(a.net_profit), capital));
  }
  for (const [annual, period] of [[r.annualized_tracking_error, r.sessions.tracking_error], [r.annualized_information_ratio, r.sessions.information_ratio]] as const) {
    requireValue((annual === null) === (period === null) && (annual === null || close(annual, Number(period) * year)));
  }
}

// One portfolio of the paired rows, with its own peak and maximum drawdown.
function checkCurve(rows: readonly Pair[], side: 'strategy' | 'benchmark', view: PerformanceView, s: MinuteSummary) {
  const d = view.drawdown, capital = ticks(s.capital);
  let before = capital, peak = { at: 0, equity: capital }, worst = { loss: 0n, peak: capital, from: 0, at: 0 }, recovery = 0;
  const ends = new Map(rows.map(r => [r.last, r]));
  for (const row of rows) {
    const p: Side = row[side], value = ticks(p.equity), change = ticks(p.change);
    if (value > peak.equity) peak = { at: row.last, equity: value };
    const loss = peak.equity - value;
    requireValue(change === value - before && agrees(p.period_return, change, before) && p.peak === peak.at && near(p.drawdown, -loss, peak.equity)
      && p.stale + p.stale_flat <= s.positions.length && (p.any_stale || !p.stale));
    if (loss * worst.peak > worst.loss * peak.equity) { worst = { loss, peak: peak.equity, from: peak.at, at: row.last }; recovery = 0; }
    else if (worst.at && !recovery && value >= worst.peak) recovery = row.last;
    before = value;
  }
  requireValue(ticks(d.loss) === worst.loss && near(d.fraction, worst.loss, worst.peak) && (d.trough?.evaluation ?? 0) === worst.at
    && (d.peak?.evaluation ?? 0) === worst.from && (d.recovery?.evaluation ?? 0) === recovery
    && rows.filter(r => r[side].stale).length === view.stale_valuations && rows.filter(r => r[side].period_return === null).length === view.undefined_returns);
  for (const at of [d.peak, d.trough, d.recovery]) {
    if (!at) continue;
    const row = ends.get(at.evaluation);
    requireValue(at.evaluation ? row && sameMoment(row, at) && row.available === at.at && row[side].equity === at.equity
      : at.equity === s.capital && at.at === s.opens && at.day === s.day);
  }
}

// Digits of the native moments. At this scale only equal returns have zero dispersion.
const scale = 10n ** 168n;
// All paired observations of one clock against both summaries.
export function checkPairs(rows: readonly Pair[], c: Comparison, s: MinuteSummary, clock: PairedClock) {
  const sessions = clock === 'sessions', stats = c.relative[clock], capital = ticks(s.capital), fill = c.execution.acquisition;
  let before: Pair | undefined, a0 = capital, b0 = capital, high = { at: 0, a: capital, b: capital }, hole = false;
  let worst = { loss: 0n, whole: 1n, peak: 0, trough: 0 }, recovery = 0, sum = 0n, squares = 0n, up = 0, down = 0;
  const seen = { undefined: 0, wins: 0, losses: 0, ties: 0, winning_streak: 0, losing_streak: 0 };
  requireValue(rows.length === stats.count);
  for (const row of rows) {
    const { strategy: x, benchmark: y } = row, a = ticks(x.equity), b = ticks(y.equity), whole = a0 * b0, part = a * b0 - b * a0;
    checkMoment(s, row);
    if (before) { checkStep(before, row); requireValue(row.first === before.last + 1 && row.available > before.available && (!sessions || row.day > before.day)); }
    else requireValue(row.first === 1 && row.day === s.day);
    requireValue(near(row.strategy_wealth, a, capital) && near(row.benchmark_wealth, b, capital) && agrees(row.relative_wealth, a, b)
      && agrees(row.cumulative_return, a - b, b) && agrees(row.active_return, part, whole)
      // Both portfolios see the same marks, and only the purchased one can be held.
      && x.stale + x.stale_flat === y.stale + y.stale_flat && y.stale <= 1);
    // An opening settles before a release of the same second, so the release
    // of the preceding minute can already include the purchase.
    if (!fill || row.available < fill.label) requireValue(y.equity === s.capital && !y.any_stale);
    if (whole === 0n) { seen.undefined++; up = down = 0; }
    else {
      const value = part * scale / whole;
      sum += value; squares += value * value;
      up = part > 0n ? up + 1 : 0; down = part < 0n ? down + 1 : 0;
      if (up) seen.wins++; else if (down) seen.losses++; else seen.ties++;
      seen.winning_streak = Math.max(seen.winning_streak, up); seen.losing_streak = Math.max(seen.losing_streak, down);
    }
    hole ||= b === 0n;
    if (hole) requireValue(row.relative_drawdown === null);
    else {
      const level = b * high.a, loss = level - a * high.b;
      requireValue(agrees(row.relative_drawdown, loss > 0n ? -loss : 0n, level === 0n ? 1n : level));
      if (loss <= 0n) {
        if (worst.trough && !recovery) recovery = row.last;
        if (loss < 0n) high = { at: row.last, a, b };
      } else if (loss * worst.whole > worst.loss * level) { worst = { loss, whole: level, peak: high.at, trough: row.last }; recovery = 0; }
    }
    before = row; a0 = a; b0 = b;
  }
  const n = BigInt(rows.length), d = stats.drawdown, spread = n * squares - sum * sum;
  requireValue(before && before.last === s.valuations && before.strategy.equity === s.portfolio.final_equity && before.benchmark.equity === c.account.final_equity
    && (Object.keys(seen) as (keyof typeof seen)[]).every(k => seen[k] === stats[k]));
  if (hole) requireValue(d.fraction === null);
  else requireValue(d.fraction !== null && near(d.fraction, worst.loss, worst.whole) && (d.trough ?? 0) === worst.trough && (d.peak ?? 0) === worst.peak && (d.recovery ?? 0) === recovery);
  if (stats.mean !== null) requireValue(close(stats.mean, quotient(sum, n * scale)));
  if (stats.tracking_error !== null) {
    requireValue((spread > 0n) === Number(stats.tracking_error) > 0 && close(stats.tracking_error, Math.sqrt(quotient(spread, n * (n - 1n) * scale * scale))));
  }
  checkCurve(rows, 'strategy', s.performance[clock], s); checkCurve(rows, 'benchmark', c.performance[clock], s);
  if (sessions) {
    requireValue(rows.filter(r => r.strategy.any_stale).length === s.performance.sessions_with_stale
      && rows.filter(r => r.benchmark.any_stale).length === c.performance.sessions_with_stale);
  }
}
// A session ends at its last release on both sides.
export function checkPairedClocks(releases: readonly Pair[], sessions: readonly Pair[]) {
  for (const row of sessions) {
    const group = releases.slice(row.first - 1, row.last), end = group.at(-1);
    requireValue(end && end.last === row.last && sameMoment(end, row) && end.available === row.available && group.every(r => r.day === row.day)
      && end.strategy_wealth === row.strategy_wealth && end.benchmark_wealth === row.benchmark_wealth && end.relative_wealth === row.relative_wealth);
    for (const side of ['strategy', 'benchmark'] as const) {
      const a = end[side], b = row[side];
      requireValue(a.equity === b.equity && a.stale === b.stale && a.stale_flat === b.stale_flat && group.some(r => r[side].any_stale) === b.any_stale);
    }
  }
}
// The strategy side repeats the valuations of the run on the same clock.
export function checkStrategySide(rows: readonly Pair[], points: readonly MinutePoint[]) {
  requireValue(rows.length === points.length && rows.every((row, i) => {
    const p = points[i]!, a = row.strategy;
    return sameMoment(row, p) && row.first === p.first && row.last === p.last && row.available === p.available && a.equity === p.equity && a.change === p.change
      && a.period_return === p.period_return && a.drawdown === p.drawdown && a.peak === p.peak && a.stale === p.stale && a.stale_flat === p.stale_flat && a.any_stale === p.any_stale;
  }));
}
// The purchase against the admitted minutes of its instrument: the first
// evaluation close decides, and each later opening is refused until one is affordable.
export function checkPurchase(c: Comparison, s: MinuteSummary, slot: number, rows: readonly MinutePrice[]) {
  const { desired, decision_close, acquisition: fill, outcome, cash_deferrals } = c.execution;
  if (c.policy.slot !== slot) return;
  const first = rows.find(r => !r.warmup);
  requireValue(first ? desired && desired.sequence === first.index && desired.label === first.bar.timestamp && desired.available_at === first.available && decision_close === first.bar.close
    : !desired);
  if (!desired || outcome === 'zero_target') return;
  const openings = rows.filter(r => r.bar.timestamp > desired.available_at), cost = (r: MinutePrice) => purchase(s, ticks(r.bar.open), ticks(desired.target)).total;
  const at = openings.findIndex(r => cost(r) <= ticks(s.capital));
  if (!fill) { requireValue(at < 0 && openings.length === cash_deferrals); return; }
  requireValue(at === cash_deferrals && sameMoment(priceMoment(openings[at]!), fill) && openings[at]!.bar.open === fill.open);
}

// The native identities hash `N:value` framed ASCII fields, so the page can
// recompute them from the values it shows.
async function sha256(parts: readonly (string | number)[]) {
  const text = parts.map(p => `${String(p).length}:${p}`).join(''), hash = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text));
  return Array.from(new Uint8Array(hash), b => b.toString(16).padStart(2, '0')).join('');
}
export async function checkIdentity(c: Comparison) {
  const { identity: id, policy: p } = c, k = p.key;
  const benchmark = await sha256(['market-passive-benchmark-minute-v1', id.benchmark_trace_sha256, p.mode.toUpperCase(),
    ...(k ? [k.provider, k.symbol, k.feed, k.adjustment, k.timeframe, k.currency, k.asof, p.shares ?? p.allocation!] : [])]);
  requireValue(benchmark === id.benchmark_sha256 && id.comparison_sha256 === await sha256(['market-benchmark-comparison-minute-v1', id.strategy_trace_sha256, benchmark, id.relative_sha256]));
}
export async function checkPairedIdentity(c: Comparison, s: MinuteSummary, releases: readonly Pair[]) {
  const days = releases.map((r, i) => r.day === releases[i + 1]?.day ? 0 : r.last).filter(Boolean);
  requireValue(c.identity.relative_sha256 === await sha256(['market-relative-minute-v1', s.capital, s.effective.sessions_per_year, releases.length,
    ...releases.flatMap(r => [r.strategy, r.benchmark].flatMap(p => [r.sequence, r.day, r.interval, r.label, r.available, p.equity, p.stale, p.stale_flat])), days.length, ...days]));
}
