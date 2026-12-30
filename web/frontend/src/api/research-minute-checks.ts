// SPDX-License-Identifier: Apache-2.0
// Relations that the documents of one intraday run must satisfy among
// themselves. Ada decides, prices and settles; nothing here produces a value to
// display. Supplied amounts are compared exactly, as ticks of 0.00000001.
import { fields, requireValue } from './research-contracts.ts';
import type { Disposition, Query } from './research-contracts.ts';
import type { Attempt, Execution, MinuteDecision, MinuteEvent, MinutePoint, MinutePrice, MinuteSummary } from './research-minute-contracts.ts';

export const attemptAmounts = ['notional', 'commission', 'slippage', 'cash_before', 'cash_after', 'basis_before', 'basis_after',
  'released_basis', 'realized_pnl'] as const;
export const attemptQuantities = ['quantity', 'before', 'after', 'open', 'price'] as const;
export const zero = '0.00000000', unit = 100_000_000n;

export const ticks = (text: string) => BigInt(text.replace('.', ''));
export function secondsBetween(from: string, to: string): number { return (Date.parse(to) - Date.parse(from)) / 1000; }
const sum = (items: readonly string[]) => items.reduce((n, text) => n + ticks(text), 0n);
// Approximate members only restate exact ones, so they must be close to them.
export const near = (text: string, part: bigint, whole: bigint) => {
  const wanted = Number(part) / Number(whole);
  return Math.abs(Number(text) - wanted) <= 1e-9 * Math.abs(wanted);
};

// --- the clock
// Three scheduled labels are known. Every release between two of them needs a
// minute of its own, whatever breaks the calendar has.
export function checkLabel(s: MinuteSummary, sequence: number, label: string) {
  for (const [at, known] of [[1, s.labels.replay_start], [s.warmup + 1, s.labels.evaluation_start], [s.releases, s.labels.replay_end]] as const) {
    const steps = sequence - at, minutes = secondsBetween(known, label) / 60;
    requireValue(steps === 0 ? minutes === 0 : steps > 0 ? minutes >= steps : minutes <= steps);
  }
}
export interface Moment { sequence: number; day: string; interval: number; label: string }
// An interval opens on the UTC date of its session and lasts at most 24 hours,
// so a label lies on that date or the next one.
export function checkMoment(s: MinuteSummary, at: Moment) {
  checkLabel(s, at.sequence, at.label);
  const since = secondsBetween(`${at.day}T00:00:00Z`, at.label);
  requireValue(since >= 0 && since < 172_800);
  requireValue(at.day >= s.calendar.from_date && at.day <= s.calendar.through_date && at.interval <= s.calendar.intervals);
}
export const sameMoment = (a: Moment, b: Moment) => a.sequence === b.sequence && a.day === b.day && a.interval === b.interval && a.label === b.label;
// Two releases in schedule order. Minutes of one interval are consecutive and
// belong to one trading session, whose date is never read from the label.
export function checkStep(from: Moment, to: Moment) {
  const steps = to.sequence - from.sequence, minutes = secondsBetween(from.label, to.label) / 60, crossed = to.interval - from.interval;
  requireValue(steps > 0 && crossed >= 0 && crossed <= steps && to.day >= from.day
    && (crossed ? minutes >= steps : minutes === steps && to.day === from.day)
    && (!crossed || steps > 1 || to.label.startsWith(to.day)));
}
export const priceMoment = (r: MinutePrice): Moment => ({ sequence: r.index, day: r.day, interval: r.interval, label: r.bar.timestamp });

// --- one target and one execution attempt
// A reference strategy proposes its target quantity or, except buy and hold, zero.
export function checkTarget(s: MinuteSummary, target: string) {
  requireValue(s.rule.type !== 'cash' && (target === (s.rule.parameters as { target_shares?: string }).target_shares
    || target === zero && s.rule.type !== 'buy_hold'));
}
// An amount is a price times a quantity, rounded to the nearest tick.
function rounds(amount: bigint, price: bigint, quantity: bigint) {
  const twice = 2n * (amount * unit - price * quantity);
  const distance = twice < 0n ? -twice : twice;
  return distance < unit || (distance === unit && amount % 2n === 0n);
}
export function checkAttempt(disposition: Execution, attempt: Attempt, target: string) {
  const a = fields({ ...attempt }, [...attemptAmounts, ...attemptQuantities], v => ticks(v as string));
  const buy = attempt.side === 'buy', change = ticks(target) - a.before, flow = (buy ? -a.notional : a.notional) - a.commission;
  requireValue(change !== 0n && buy === change > 0n && a.quantity === (buy ? change : -change) && a.open > 0n && a.price > 0n
    && (buy ? a.price >= a.open : a.price <= a.open)
    && [a.notional, a.commission, a.slippage, a.cash_before, a.cash_after, a.basis_before, a.basis_after, a.released_basis].every(v => v >= 0n)
    && (a.before > 0n || a.basis_before === 0n) && rounds(a.notional, a.price, a.quantity)
    && rounds(buy ? a.notional - a.slippage : a.notional + a.slippage, a.open, a.quantity));
  if (disposition === 'fill') {
    requireValue(attempt.after === target && a.cash_after === a.cash_before + flow && (a.after > 0n || a.basis_after === 0n)
      && (buy ? a.released_basis === 0n && a.realized_pnl === 0n && a.basis_after === a.basis_before + a.notional + a.commission
        : a.basis_after === a.basis_before - a.released_basis && a.realized_pnl === flow - a.released_basis));
  } else {
    // A sale is refused too when its commission exceeds proceeds and cash.
    requireValue(a.after === a.before && a.cash_after === a.cash_before && a.basis_after === a.basis_before
      && a.released_basis === 0n && a.realized_pnl === 0n && a.cash_before + flow < 0n);
  }
}

// --- the summary
export function checkSummary(s: MinuteSummary) {
  const { portfolio: p, positions, execution: e, performance } = s, capital = ticks(s.capital);
  requireValue((s.labels.missing_policy === 'allow-missing' || e.missing_openings === 0)
    && ticks(p.final_equity) === ticks(p.final_cash) + ticks(p.final_invested_value) && ticks(p.net_profit) === ticks(p.final_equity) - capital
    && ticks(p.net_profit) === ticks(p.realized_pnl) + ticks(p.unrealized_pnl)
    && ticks(p.final_cash) === capital + ticks(p.sell_notional) - ticks(p.buy_notional) - ticks(p.commissions)
    && sum(positions.map(q => q.remaining_basis)) === ticks(p.remaining_basis)
    && sum(positions.map(q => q.invested_value)) === ticks(p.final_invested_value)
    && sum(positions.map(q => q.realized_pnl)) === ticks(p.realized_pnl)
    && sum(positions.map(q => q.unrealized_pnl)) === ticks(p.unrealized_pnl));
  for (const q of positions) {
    const open = q.desired && q.desired.target !== q.shares ? q.desired : null;
    requireValue(ticks(q.unrealized_pnl) === ticks(q.invested_value) - ticks(q.remaining_basis)
      && (q.shares === zero ? q.remaining_basis === zero && q.invested_value === zero : q.mark && q.desired)
      && (q.unresolved === null) === (open === null) && q.unresolved?.sequence === open?.sequence && q.unresolved?.target === open?.target
      && (q.mark !== null || e.missing_openings >= s.releases) && (!q.desired || q.desired.sequence > s.warmup));
    for (const from of [q.mark, q.desired, q.unresolved]) if (from) checkLabel(s, from.sequence, from.label);
    if (q.desired) checkTarget(s, q.desired.target);
  }
  for (const view of [performance.releases, performance.sessions]) {
    const { loss, fraction, peak, trough, recovery } = view.drawdown;
    requireValue(near(view.total_return, ticks(p.net_profit), capital)
      && (peak && trough ? ticks(peak.equity) - ticks(trough.equity) === ticks(loss) && near(fraction, ticks(loss), ticks(peak.equity)) : Number(fraction) === 0)
      && (!recovery || ticks(recovery.equity) >= ticks(peak!.equity)));
    for (const at of [peak, trough, recovery]) {
      if (at) checkMoment(s, at);
      requireValue(!at || at.evaluation || at.equity === s.capital && at.day === s.day);
    }
  }
}

// --- valuations
// `head` and `tail` tell whether the rows begin and end the view. One page can
// prove only its own part; the assembled rows prove the whole view.
export function checkPoints(rows: readonly MinutePoint[], s: MinuteSummary, sessions: boolean, head: boolean, tail: boolean) {
  let before: MinutePoint | undefined, equity = head ? ticks(s.capital) : undefined, peak = head ? { at: 0, equity: ticks(s.capital) } : undefined;
  for (const row of rows) {
    const value = ticks(row.equity), change = ticks(row.change);
    checkMoment(s, row);
    requireValue(value === ticks(row.cash) + ticks(row.invested) && row.stale + row.stale_flat <= s.positions.length && (row.any_stale || !row.stale));
    if (before) {
      checkStep(before, row);
      requireValue(row.first === before.last + 1 && row.available > before.available && (!sessions || row.day > before.day));
    } else if (head) requireValue(row.first === 1 && row.day === s.day);
    if (equity !== undefined) {
      requireValue(change === value - equity && (row.period_return === null ? equity === 0n : equity > 0n && near(row.period_return, change, equity)));
    }
    if (peak) {
      if (value > peak.equity) peak = { at: row.last, equity: value };
      requireValue(row.peak === peak.at && ticks(row.loss) === peak.equity - value && near(row.drawdown, value - peak.equity, peak.equity));
    }
    before = row; equity = value;
  }
  if (tail) {
    const stale = s.positions.filter(p => p.mark?.stale), held = stale.filter(p => p.shares !== zero).length;
    requireValue(before && before.last === s.valuations && before.equity === s.portfolio.final_equity && before.cash === s.portfolio.final_cash
      && before.invested === s.portfolio.final_invested_value && before.stale === held && before.stale_flat === stale.length - held);
  }
}
export function checkValuations(rows: readonly MinutePoint[], s: MinuteSummary, sessions: boolean) {
  const view = sessions ? s.performance.sessions : s.performance.releases, { loss, peak, trough, recovery } = view.drawdown;
  checkPoints(rows, s, sessions, true, true);
  requireValue(rows.length === view.count && rows.filter(r => r.stale).length === view.stale_valuations
    && rows.filter(r => r.period_return === null).length === view.undefined_returns
    && (!sessions || rows.filter(r => r.any_stale).length === s.performance.sessions_with_stale));
  const ends = new Map(rows.map(r => [r.last, r]));
  for (const at of [peak, trough, recovery]) {
    const row = at?.evaluation ? ends.get(at.evaluation) : undefined;
    requireValue(!at?.evaluation || row && sameMoment(row, at) && row.available === at.at && row.equity === at.equity);
  }
  if (!peak || !trough) { requireValue(rows.every(r => r.loss === zero)); return; }
  const low = ends.get(trough.evaluation), high = ticks(peak.equity), worst = ticks(loss);
  requireValue(low && low.loss === loss && low.peak === peak.evaluation
    // Compare loss / peak without division. Every earlier fraction must be strictly smaller.
    && rows.every(r => {
      const difference = ticks(r.loss) * high - worst * (ticks(r.equity) + ticks(r.loss));
      return r.last < trough.evaluation ? difference < 0n : difference <= 0n;
    })
    && rows.find(r => r.last > trough.evaluation && ticks(r.equity) >= high)?.last === recovery?.evaluation);
}
// Both clocks show the same valuations: a session ends at its last release.
export function checkViews(releases: readonly MinutePoint[], sessions: readonly MinutePoint[]) {
  for (const row of sessions) {
    const group = releases.slice(row.first - 1, row.last), end = group.at(-1);
    requireValue(end && end.last === row.last && sameMoment(end, row) && end.available === row.available && end.equity === row.equity
      && end.cash === row.cash && end.invested === row.invested && end.stale === row.stale && end.stale_flat === row.stale_flat
      && group.every(r => r.day === row.day) && group.some(r => r.any_stale) === row.any_stale);
  }
}

// --- admitted minutes of one instrument
// Exact domain on the text: Number would round 100.0…07 to 100 and lose the
// sign of a tiny negative value. Zero may carry a sign.
function checkReading(text: string, rsi: boolean) {
  const [significand, exponent] = text.split('E') as [string, string], power = Number(exponent);
  if (!/[1-9]/.test(significand)) requireValue(rsi);
  else requireValue(/^[1-9]/.test(significand) && (!rsi || power < 2 || power === 2 && /^1\.0+$/.test(significand)));
}
// With `whole` the rows are the complete result of one slot. A single page has
// only what its own rows prove, unless it is the first or nothing is missing.
export function checkPrices(rows: readonly MinutePrice[], s: MinuteSummary, slot: number, after: number, whole: boolean) {
  const position = s.positions[slot - 1]!, p = s.rule.parameters as { fast_period?: number; slow_period?: number; period?: number };
  const ready = { fast: p.period === undefined ? p.fast_period : p.period + 1, slow: p.slow_period };
  const complete = s.labels.missing_policy === 'complete', width = s.positions.length;
  let seen = complete || after === 0 ? after : undefined, before: MinutePrice | undefined;
  // Accepted targets not yet available, the latest available one and the holding.
  const waiting: MinutePrice[] = [];
  let target = zero, held = zero, attempts = 0, event = 0;
  for (const row of rows) {
    checkMoment(s, priceMoment(row));
    if (before) { checkStep(priceMoment(before), priceMoment(row)); requireValue(row.available > before.available); }
    if (seen !== undefined) {
      seen++;
      for (const key of ['fast', 'slow'] as const) requireValue((row[key] !== null) === (ready[key] !== undefined && seen >= ready[key]!));
    }
    for (const text of [row.fast, row.slow]) if (text !== null) checkReading(text, s.rule.type === 'rsi');
    if (row.decision !== null) {
      checkTarget(s, row.decision);
      requireValue(ready.fast === undefined || row.fast !== null && (ready.slow === undefined || row.slow !== null));
    }
    if (row.event) {
      requireValue(row.event.index > event && row.event.index <= row.index * width && s.events - row.event.index < (s.releases - row.index + 1) * width);
      event = row.event.index; attempts++;
    }
    if (after === 0) {
      // An opening is attempted exactly when the latest target that was
      // available strictly before it differs from the shares then held.
      while (waiting.length && waiting[0]!.available < row.bar.timestamp) target = waiting.shift()!.decision!;
      requireValue((row.event !== null) === (target !== held) && (!row.event || (row.event.side === 'buy') === ticks(target) > ticks(held)));
      if (row.event) {
        const own = row.index - seen! + attempts;
        requireValue(width === 1 ? event === own : event >= own);
        if (row.event.disposition === 'fill') held = target;
      }
      if (row.decision !== null) waiting.push(row);
    }
    before = row;
  }
  if (!whole) return;
  const { mark, desired, shares } = position, decision = rows.findLast(r => r.decision !== null);
  requireValue((!complete || rows.length === s.releases) && (mark === null) === (before === undefined) && held === shares
    && (!mark || before && sameMoment(priceMoment(before), { ...mark, interval: before.interval }) && mark.available_at === before.available && mark.price === before.bar.close)
    && desired?.sequence === decision?.index && (!desired || desired.target === decision!.decision && desired.label === decision!.bar.timestamp));
}
export type Tally = Record<'observations' | 'accepted_intentions' | 'buy_fills' | 'sell_fills' | 'cash_deferrals', number>;
export function tally(rows: readonly MinutePrice[]): Tally {
  const count = (test: (r: MinutePrice) => boolean) => rows.filter(test).length;
  return { observations: rows.length, accepted_intentions: count(r => r.decision !== null), cash_deferrals: count(r => r.event?.disposition === 'insufficient_cash'),
    buy_fills: count(r => r.event?.disposition === 'fill' && r.event.side === 'buy'), sell_fills: count(r => r.event?.disposition === 'fill' && r.event.side === 'sell') };
}
// The summary counts all instruments. Those not read yet bound the rest, and
// once every instrument has been read the counts must be equal.
export function checkTallies(read: readonly Tally[], s: MinuteSummary) {
  const open = (s.positions.length - read.length) * s.releases;
  for (const key of ['observations', 'accepted_intentions', 'buy_fills', 'sell_fills', 'cash_deferrals'] as const) {
    const known = read.reduce((n, t) => n + t[key], 0);
    requireValue(known <= s.execution[key] && s.execution[key] <= known + open);
  }
}

// --- ledgers
// What earlier pages of the same ledger have established.
interface Holding { shares: string; basis: string; realized: bigint }
interface Totals {
  held: readonly (Holding | undefined)[]; cash: string; buys: number; sales: number;
  bought: bigint; sold: bigint; fees: bigint; slippage: bigint; realized: bigint;
}
interface Settlement extends Moment { order: number }
export interface Trail { seen: number; previous?: Settlement; totals?: Totals }

// The same order applies within a page and across cursors. Decisions use slot
// order; events group missing openings, sales and purchases in that order.
function advance(before: Settlement | undefined, row: Moment, order: number): Settlement {
  if (before?.sequence === row.sequence) requireValue(sameMoment(before, row) && before.order < order);
  else if (before) checkStep(before, row);
  return { sequence: row.sequence, label: row.label, interval: row.interval, day: row.day, order };
}
export function checkDecisions(rows: readonly MinuteDecision[], s: MinuteSummary, previous?: Settlement) {
  for (const row of rows) {
    checkMoment(s, row); checkTarget(s, row.target);
    previous = advance(previous, row, row.slot);
  }
  return previous;
}
const moment = (e: MinuteEvent): Moment => ({ sequence: e.sequence, day: e.day, interval: e.interval, label: e.opens_at });
export function checkEvents(rows: readonly MinuteEvent[], s: MinuteSummary, previous?: Settlement) {
  const width = s.positions.length;
  for (const row of rows) {
    const { intent, attempt } = row;
    checkMoment(s, moment(row));
    requireValue(row.index <= row.sequence * width && s.events - row.index < (s.releases - row.sequence + 1) * width);
    previous = advance(previous, moment(row), (attempt?.side === 'buy' ? 2 : attempt ? 1 : 0) * width + row.slot);
    if (intent) {
      checkLabel(s, intent.sequence, intent.label); checkTarget(s, intent.target);
      requireValue(intent.sequence < row.sequence && secondsBetween(intent.label, row.opens_at) / 60 >= row.sequence - intent.sequence);
    }
    if (attempt) checkAttempt(row.disposition, attempt, intent!.target);
  }
  return previous;
}
// A cursor owns a snapshot, never the mutable accumulator of a request. Share
// unchanged holdings with the preceding cursor but retain no execution pages.
export function checkFills(rows: readonly MinuteEvent[], s: MinuteSummary, filter: number, trail: Trail | undefined, last: boolean): Totals {
  const all = !filter || s.positions.length === 1;
  const held = [...trail?.totals?.held ?? []];
  const totals = trail?.totals ? { ...trail.totals, held } : { held, cash: s.capital, buys: 0, sales: 0,
    bought: 0n, sold: 0n, fees: 0n, slippage: 0n, realized: 0n };
  for (const [i, row] of rows.entries()) {
    const a = row.attempt!, before = held[row.slot - 1];
    // A filtered ledger omits other instruments' changes to account cash.
    if (all && (trail || i)) requireValue(a.cash_before === totals.cash);
    if (before || trail) requireValue(a.before === (before?.shares ?? zero) && a.basis_before === (before?.basis ?? zero));
    held[row.slot - 1] = { shares: a.after, basis: a.basis_after, realized: (before?.realized ?? 0n) + ticks(a.realized_pnl) };
    totals.cash = a.cash_after;
    if (a.side === 'buy') { totals.buys++; totals.bought += ticks(a.notional); }
    else { totals.sales++; totals.sold += ticks(a.notional); }
    totals.fees += ticks(a.commission); totals.slippage += ticks(a.slippage); totals.realized += ticks(a.realized_pnl);
  }
  if (!last) return totals;
  for (const [i, position] of s.positions.entries()) {
    const end = held[i];
    if ((!all && filter !== i + 1) || (!trail && !end)) continue;
    requireValue((end?.shares ?? zero) === position.shares && (end?.basis ?? zero) === position.remaining_basis
      && (!trail || (end?.realized ?? 0n) === ticks(position.realized_pnl)));
  }
  const p = s.portfolio;
  if (all && (trail || rows.length)) requireValue(totals.cash === p.final_cash);
  if (all && trail) requireValue(totals.buys === s.execution.buy_fills && totals.sales === s.execution.sell_fills
    && totals.bought === ticks(p.buy_notional) && totals.sold === ticks(p.sell_notional) && totals.fees === ticks(p.commissions)
    && totals.slippage === ticks(p.modeled_slippage) && totals.realized === ticks(p.realized_pnl));
  return totals;
}
// Rows that the run must have for a filter, or null if only a part is known.
export function expectedRows(kind: 'events' | 'decisions', s: MinuteSummary, q: Query, counts?: Tally): number | null {
  if (q.disposition === 'missing' && s.execution.missing_openings === 0) return 0;
  const filtered = q.slot !== 0 && s.positions.length > 1;
  const e = filtered ? counts : s.execution;
  if (!e) return null;
  if (kind === 'decisions') return e.accepted_intentions;
  const fills = e.buy_fills + e.sell_fills, missing = filtered ? s.releases - e.observations : s.execution.missing_openings;
  return q.disposition ? { fill: fills, missing, insufficient_cash: e.cash_deferrals,
    deferred: missing + e.cash_deferrals }[q.disposition] : fills + missing + e.cash_deferrals;
}
// One execution against the minute whose marker names it and the bar whose
// target was the latest available strictly before the opening.
export function checkExecution(event: MinuteEvent, slot: number, row: MinutePrice, rows: readonly MinutePrice[]) {
  const origin = rows.findLast(r => r.decision !== null && r.available < event.opens_at);
  requireValue(origin && origin.index === event.intent?.sequence && origin.decision === event.intent.target
    && origin.bar.timestamp === event.intent.label && origin.available === event.intent.available_at
    && secondsBetween(origin.available, event.opens_at) === event.intent.delay
    && row.event && event.index === row.event.index && event.slot === slot && sameMoment(moment(event), priceMoment(row))
    && event.disposition === row.event.disposition && event.attempt?.side === row.event.side && event.attempt.open === row.bar.open);
}
export type Listed = { q: Query; next: number | null; trail: Trail } & (
  { kind: 'events'; rows: MinuteEvent[] } | { kind: 'decisions'; rows: MinuteDecision[] });

// Detail and ledger use the same decoder. Compare all supplied fields, not
// just those currently visible in the table (and not JSON property order).
export function checkDetail(detail: MinuteEvent, page: Listed) {
  if (page.kind !== 'events') return;
  const row = page.rows.find(e => e.index === detail.index);
  if (!row) return;
  requireValue(row.slot === detail.slot && sameMoment(moment(row), moment(detail)) && row.disposition === detail.disposition
    && row.intent?.sequence === detail.intent?.sequence && row.intent?.label === detail.intent?.label
    && row.intent?.available_at === detail.intent?.available_at && row.intent?.delay === detail.intent?.delay
    && row.intent?.target === detail.intent?.target && row.attempt?.side === detail.attempt?.side
    && [...attemptAmounts, ...attemptQuantities].every(k => row.attempt?.[k] === detail.attempt?.[k]));
}

// Called in either arrival order. Only the current chart supplies row evidence;
// a visited instrument's compact tally survives switching to another chart.
export function checkLedger(page: Listed, s: MinuteSummary, counts: Tally | undefined,
  chart?: { slot: number; rows: readonly MinutePrice[] }) {
  const { q, next, trail } = page, expected = expectedRows(page.kind, s, q, counts);
  requireValue(expected === null || trail.seen <= expected && (next === null) === (trail.seen === expected));
  if (!chart || q.slot && q.slot !== chart.slot) return;
  const { rows, slot } = chart;
  if (page.kind === 'events') return checkMarkers(rows, slot, page.rows, q, next ?? s.events);

  // Decision indexes are scheduled grid positions, not dense row numbers.
  const listed = page.rows.filter(d => d.slot === slot);
  let seen = 0;
  for (const bar of rows) {
    const index = (bar.index - 1) * s.positions.length + slot;
    if (bar.decision === null || index <= q.after || (next !== null && index > next)) continue;
    const d = listed[seen++];
    requireValue(d && d.index === index && sameMoment(d, priceMoment(bar)) && d.available_at === bar.available && d.target === bar.decision);
  }
  requireValue(seen === listed.length);
}

// A ledger page against the markers of the instrument on the chart. The page
// lists every matching event with an index above `after` and up to `through`.
export function checkMarkers(rows: readonly MinutePrice[], slot: number, events: readonly MinuteEvent[], q: Query, through: number) {
  if (q.slot && q.slot !== slot) return;
  const marks = new Map(rows.flatMap(r => r.event ? [[r.event.index, r] as const] : [])), listed = new Set(events.map(e => e.index));
  const admitted = new Set(rows.map(r => r.index));
  for (const event of events) {
    if (event.slot !== slot || !event.attempt) {
      requireValue(!marks.has(event.index) && (event.slot !== slot || !admitted.has(event.sequence)));
      continue;
    }
    const row = marks.get(event.index);
    requireValue(row); checkExecution(event, slot, row, rows);
  }
  const wanted = (d: Execution, filter: Disposition | undefined) => !filter || filter === d || filter === 'deferred' && d !== 'fill';
  for (const [index, row] of marks) requireValue(index <= q.after || index > through || !wanted(row.event!.disposition, q.disposition) || listed.has(index));
}
