// SPDX-License-Identifier: Apache-2.0
// Deliberate defects of served documents that the browser must refuse. `find`
// selects the page, or the summary without one. A change that returns false
// does not apply to the run.
import { checkExecution, checkMarkers, checkPrices, checkTallies, checkValuations, checkViews, tally } from '../src/api/research-minute-checks.ts';
import { decodeMinuteConfiguration, decodeMinutePage, decodeMinuteSummary, type MinuteDataset, type MinuteEvent, type MinutePoint,
  type MinutePrice } from '../src/api/research-minute-contracts.ts';
import type { Query } from '../src/api/research-contracts.ts';

export interface Reply { kind: MinuteDataset; query: Query; document: any }
export interface Documents { configuration: unknown; summary: any; pages: Reply[] }
export interface Control { name: string; find?: (reply: Reply, data: Documents) => boolean; change: (document: any, data: Documents) => unknown }

const zero = '0.00000000';
// Adds ticks of 0.00000001 to an exact value.
export function tick(text: string, by = 1n): string {
  const n = BigInt(text.replace('.', '')) + by, digits = String(n < 0n ? -n : n).padStart(9, '0');
  return `${n < 0n ? '-' : ''}${digits.slice(0, -8)}.${digits.slice(-8)}`;
}
const shift = (label: string, seconds: number) => new Date(Date.parse(label) + seconds * 1000).toISOString().slice(0, 19) + 'Z';
const whole = (kind: MinuteDataset, after = 0) => (r: Reply) => r.kind === kind && r.query.after === after && !r.query.disposition && !r.query.detail;
const bars = (test: (rows: any[], data: Documents) => boolean) => (r: Reply, data: Documents) => r.kind === 'bars' && test(r.document.rows, data);
const complete = (data: Documents) => data.summary.report.run.missing_policy === 'complete';
const marked = bars(rows => rows.some((b, i) => i && b.event));

const eventDefects: [string, 'buy' | 'sell' | 'any', (e: any, data: Documents) => unknown][] = [
  ['side swapped', 'any', e => { e.attempt.side = e.attempt.side === 'buy' ? 'sell' : 'buy'; }],
  ['decision at the execution sequence', 'any', e => { e.intent.sequence = e.sequence; }],
  ['decision during warm-up', 'any', (e, d) => { if (!d.summary.warmup_releases) return false; e.intent.sequence = d.summary.warmup_releases; return true; }],
  ['opening after the replay', 'any', (e, d) => { const by = 60 * d.summary.releases + 604_800 * 60; e.opens_at = shift(e.opens_at, by); e.intent.delay_seconds += by; }],
  ['quantity zero', 'any', e => { e.attempt.quantity = zero; }],
  ['negative commission', 'any', e => { e.attempt.commission = '-0.00000001'; }],
  ['price zero', 'any', e => { e.attempt.price = zero; }], ['opening price zero', 'any', e => { e.attempt.open = zero; }],
  ...(['quantity', 'commission', 'notional', 'cash_before', 'cash_after', 'realized_pnl', 'basis_before', 'basis_after', 'before', 'after', 'released_basis'] as const)
    .map(key => [`one tick of ${key}`, 'any', (e: any) => { e.attempt[key] = tick(e.attempt[key]); }] as [string, 'any', (e: any) => void]),
  ['favorable slippage', 'any', e => { e.attempt.price = tick(e.attempt.open, e.attempt.side === 'buy' ? -100_000n : 100_000n); }],
  ['realized profit of a purchase', 'buy', e => { e.attempt.realized_pnl = '1.00000000'; }],
  ['released basis moved into profit', 'sell', e => { e.attempt.released_basis = tick(e.attempt.released_basis); e.attempt.realized_pnl = tick(e.attempt.realized_pnl, -1n); }]];
const deferralDefects: [string, (e: any) => unknown][] = [
  ['cash charged', e => { e.attempt.cash_after = tick(e.attempt.cash_after, -1n); }], ['shares settled', e => { e.attempt.after = e.intent.target; }],
  ['basis changed', e => { e.attempt.basis_after = tick(e.attempt.basis_after); }], ['realized trade', e => { e.attempt.realized_pnl = '0.00000001'; }],
  ['affordable', e => { e.attempt.cash_before = e.attempt.cash_after = '9999999999999.00000000'; }], ['shown as a fill', e => { e.disposition = 'fill'; }]];
const first = (rows: any[], disposition: string, side: string) => rows.find(e => e.disposition === disposition && (side === 'any' || e.attempt.side === side));

export const controls: Control[] = [
  ...(['ledger', 'detail'] as const).flatMap(place => {
    const find = (disposition: string, side: string) => (r: Reply) => r.kind === 'events' && !r.query.after === (place === 'ledger' || !r.query.after)
      && (place === 'detail' ? r.query.detail === true : r.query.disposition === disposition && !r.query.slot) && Boolean(first(r.document.rows, disposition, side));
    return [...eventDefects.map(([name, side, change]): Control => ({ name: `${place}: ${name}`, find: find('fill', side), change: (d, data) => change(first(d.rows, 'fill', side), data) })),
      ...deferralDefects.map(([name, change]): Control => ({ name: `${place}: deferral ${name}`, find: find('insufficient_cash', 'any'),
        change: d => change(first(d.rows, 'insufficient_cash', 'any')) }))];
  }),
  // Ledger pages that end early.
  ...['last fill missing', 'no fills'].map((name, all): Control => ({ name: `ledger: ${name}`, find: r => r.kind === 'events' && r.query.disposition === 'fill' && !r.query.slot && !r.query.after && r.document.rows.length > 0,
    change: d => { d.rows.splice(all ? 0 : -1); d.next_after = null; } })),
  { name: 'ledger: missing openings omitted', find: r => r.kind === 'events' && r.query.disposition === 'missing' && !r.query.slot && r.document.rows.length > 0, change: d => { d.rows.pop(); d.next_after = null; } },
  { name: 'decisions: last target missing', find: r => whole('decisions')(r) && !r.query.slot && r.document.rows.length > 0, change: d => { d.rows.pop(); d.next_after = null; } },
  { name: 'markers: fill omitted from an instrument ledger', find: r => r.kind === 'events' && r.query.disposition === 'fill' && r.query.slot > 0 && r.document.rows.length > 0, change: d => { d.rows.pop(); d.next_after = null; } },

  // Admitted minutes.
  { name: 'bars: minute missing from a complete run', find: bars((rows, d) => complete(d) && rows.length > 2), change: d => { d.rows.splice(1, 1); } },
  { name: 'bars: executed minute missing', find: marked, change: d => { d.rows.splice(d.rows.findIndex((b: any, i: number) => i && b.event), 1); } },
  { name: 'bars: first minute of the second page missing', find: r => r.kind === 'bars' && r.query.after > 0 && r.document.rows.length > 1, change: d => { d.rows.shift(); } },
  { name: 'bars: sparse observation missing', find: bars((rows, d) => !complete(d) && rows.length > 2 && !rows[1].event), change: d => { d.rows.splice(1, 1); } },
  { name: 'bars: marker moved one minute earlier', find: marked, change: d => { const i = d.rows.findIndex((b: any, n: number) => n && b.event); d.rows[i - 1].event = d.rows[i].event; d.rows[i].event = null; } },
  { name: 'bars: marker removed', find: marked, change: d => { d.rows.find((b: any) => b.event).event = null; } },
  { name: 'bars: marker repeated', find: bars(rows => rows.some((b, i) => b.event && rows[i + 1] && !rows[i + 1].event)), change: d => { const i = d.rows.findIndex((b: any, n: number) => b.event && d.rows[n + 1] && !d.rows[n + 1].event); d.rows[i + 1].event = d.rows[i].event; } },
  { name: 'bars: marker side swapped', find: marked, change: d => { const e = d.rows.find((b: any) => b.event).event; e[1] = e[1] === 'buy' ? 'sell' : 'buy'; } },
  { name: 'bars: deferral marker as a fill', find: bars(rows => rows.some(b => b.event?.[2] === 'insufficient_cash')), change: d => { d.rows.find((b: any) => b.event?.[2] === 'insufficient_cash').event[2] = 'fill'; } },
  { name: 'bars: markers out of order', find: bars(rows => rows.filter(b => b.event).length > 1), change: d => { const [a, b] = d.rows.filter((r: any) => r.event); [a.event[0], b.event[0]] = [b.event[0], a.event[0]]; } },
  { name: 'bars: accepted target changed', find: bars(rows => rows.some(b => b.decision)), change: d => { const b = d.rows.find((r: any) => r.decision); b.decision = tick(b.decision); } },
  { name: 'bars: indicator missing once ready', find: bars(rows => rows.some(b => b.fast)), change: d => { d.rows.find((b: any) => b.fast).fast = null; } },
  { name: 'bars: indicator before it is ready', find: bars(rows => rows.some(b => b.slow) && rows[0].slow === null), change: d => { d.rows[0].slow = d.rows.find((b: any) => b.slow).slow; } },
  { name: 'bars: indicator missing on the second page', find: r => r.kind === 'bars' && r.query.after > 0 && Boolean(r.document.rows[0]?.fast), change: d => { d.rows[0].fast = null; } },
  ...['1.00000000000000000007E+02', '1.0E+03', '-1.0E-4000'].map((text): Control => ({ name: `bars: RSI of ${text}`,
    find: (r, d) => d.summary.report.run.strategy === 'rsi' && r.kind === 'bars' && r.document.rows.some((b: any) => b.fast), change: d => { d.rows.find((b: any) => b.fast).fast = text; } })),

  // Valuations.
  { name: 'sessions: first evaluation missing', find: whole('sessions'), change: d => { const p = d.rows[0]; if (p.count === 1) return false; p.first_evaluation++; p.count--; return true; } },
  { name: 'sessions: clock of the previous session', find: r => whole('sessions')(r) && r.document.rows.length > 1, change: d => { d.rows[1].label = d.rows[0].label; d.rows[1].available_at = d.rows[0].available_at; } },
  { name: 'sessions: overnight session on its UTC date', find: r => whole('sessions')(r) && r.document.rows.some((p: any) => p.label.slice(0, 10) !== p.day), change: d => { const p = d.rows.find((r: any) => r.label.slice(0, 10) !== r.day); p.day = p.label.slice(0, 10); } },
  { name: 'sessions: interval of the previous session', find: r => whole('sessions')(r) && r.document.rows.length > 1, change: d => { d.rows[1].interval = d.rows[0].interval; } },
  ...(['equity', 'sessions'] as const).flatMap((kind): Control[] => [
    { name: `${kind}: one tick of cash`, find: whole(kind), change: d => { d.rows[0].cash = tick(d.rows[0].cash); } },
    { name: `${kind}: one tick of change`, find: whole(kind), change: d => { d.rows[0].change = tick(d.rows[0].change); } },
    { name: `${kind}: final equity`, find: r => r.kind === kind && r.document.next_after === null, change: d => { const p = d.rows.at(-1); p.equity = tick(p.equity); p.cash = tick(p.cash); p.change = tick(p.change); } },
    { name: `${kind}: clock repeated across the page boundary`, find: r => r.kind === kind && r.query.after === 192, change: (d, data) => {
      const before = data.pages.find(whole(kind))!.document.rows.at(-1); d.rows[0].label = before.label; d.rows[0].available_at = before.available_at; } },
    { name: `${kind}: change across the page boundary`, find: r => r.kind === kind && r.query.after === 192, change: d => { d.rows[0].change = tick(d.rows[0].change); } },
    { name: `${kind}: peak across the page boundary`, find: r => r.kind === kind && r.query.after === 192, change: d => { d.rows[0].peak_evaluation = d.rows[0].peak_evaluation ? d.rows[0].peak_evaluation - 1 : 1; } }]),
  { name: 'sessions: evaluation lost at the page boundary', find: r => r.kind === 'sessions' && r.query.after === 192, change: d => { d.rows[0].first_evaluation++; d.rows[0].count--; } },
  { name: 'sessions: evaluation counted twice at the page boundary', find: r => r.kind === 'sessions' && r.query.after === 192, change: d => { d.rows[0].first_evaluation--; d.rows[0].count++; } },

  // The summary against the assembled rows.
  { name: 'summary: one purchase counted as a sale', change: d => { const e = d.report.execution; if (!e.buy_fills) return false; e.buy_fills--; e.sell_fills++; return true; } },
  { name: 'summary: one tick of final cash', change: d => { d.report.portfolio.final_cash = tick(d.report.portfolio.final_cash); } },
  { name: 'summary: one tick of realized profit', change: d => { d.report.portfolio.realized_pnl = tick(d.report.portfolio.realized_pnl); } },
  { name: 'summary: another final mark', change: d => { const p = d.report.positions.find((q: any) => q.mark); if (!p) return false; p.mark.price = tick(p.mark.price); return true; } },
  { name: 'summary: stale count', change: d => { d.report.performance.releases.stale_valuations = d.report.performance.releases.stale_valuations ? 0 : 1; } },
];

// Every document of one run, combined as the result view combines them.
function accept(data: Documents) {
  const who = { id: data.summary.run_id, hash: data.summary.run_sha256 };
  const s = decodeMinuteSummary(data.summary, who, decodeMinuteConfiguration(data.configuration));
  const views = new Map<string, unknown[]>(), ledgers: { events: MinuteEvent[]; q: Query; through: number }[] = [];
  let seen = 0, cash = s.capital;
  for (const { kind, query, document } of data.pages) {
    if (!query.after) { seen = 0; cash = s.capital; }
    const page = decodeMinutePage(document, kind, s, query, query.detail ? undefined : { seen, cash });
    seen += page.rows.length;
    if (kind === 'events' && !query.detail) {
      const events = page.rows as MinuteEvent[];
      if (query.disposition === 'fill') cash = events.at(-1)?.attempt!.cash_after ?? cash;
      ledgers.push({ events, q: query, through: page.next ?? s.events });
    }
    const key = query.detail ? 'detail' : `${kind}-${query.slot}`;
    if (!query.disposition) views.set(key, [...views.get(key) ?? [], ...page.rows]);
  }
  const equity = views.get('equity-0') as MinutePoint[], sessions = views.get('sessions-0') as MinutePoint[];
  checkValuations(equity, s, false); checkValuations(sessions, s, true); checkViews(equity, sessions);
  const details = (views.get('detail') ?? []) as MinuteEvent[], read = [];
  for (const slot of s.positions.keys()) {
    const rows = (views.get(`bars-${slot + 1}`) ?? []) as MinutePrice[];
    checkPrices(rows, s, slot + 1, 0, true);
    read.push(tally(rows)); checkTallies(read, s);
    for (const { events, q, through } of ledgers) checkMarkers(rows, slot + 1, events, q, through);
    for (const event of details) if (event.slot === slot + 1 && event.attempt) checkExecution(event, slot + 1, rows.find(r => r.index === event.sequence)!, rows);
  }
}
// One page by itself, with what the pages before it have shown.
function acceptPage(data: Documents, reply: Reply) {
  const who = { id: data.summary.run_id, hash: data.summary.run_sha256 };
  decodeMinutePage(reply.document, reply.kind, decodeMinuteSummary(data.summary, who, decodeMinuteConfiguration(data.configuration)), reply.query);
}


// The valid run must be accepted; reports which applicable controls were not refused.
export function audit(text: string) {
  const valid = JSON.parse(text) as Documents, refused: string[] = [], accepted: string[] = [];
  accept(valid);
  for (const { name, find, change } of controls) {
    const data = JSON.parse(text) as Documents, reply = find && data.pages.find(p => find(p, data));
    if (find && !reply || change(reply?.document ?? data.summary, data) === false) continue;
    try {
      // An altered page of events must be refused without help from other pages.
      if (reply?.kind === 'events' && !name.startsWith('markers:')) acceptPage(data, reply); else accept(data);
      accepted.push(name);
    } catch (error) {
      if ((error as Error).name === 'TypeError') throw error;
      refused.push(name);
    }
  }
  return { pages: valid.pages.length, controls: controls.map(c => c.name), refused, accepted };
}
