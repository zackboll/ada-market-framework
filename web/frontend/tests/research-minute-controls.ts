// SPDX-License-Identifier: Apache-2.0
// Deliberate defects of served documents that the browser must refuse. `find`
// selects the page, or the summary without one. A change that returns false
// does not apply to the run.
import { checkDetail, checkExecution, checkLedger, type Listed, type Trail, checkPrices, checkTallies, checkValuations, checkViews, tally } from '../src/api/research-minute-checks.ts';
import { decodeMinuteConfiguration, decodeMinutePage, decodeMinuteSummary, type MinuteDataset, type MinuteDecision, type MinuteEvent, type MinutePoint,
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

// These defects need more than a single page as evidence.
const overlaps: Control[] = [
  { name: 'detail differs from ledger', find: r => !!r.query.detail && r.document.rows[0].attempt?.cash_before === '100.00000000',
    change: d => { const a = d.rows[0].attempt; a.cash_before = tick(a.cash_before); a.cash_after = tick(a.cash_after); } },
  { name: 'decision in unscheduled gap', find: r => !!r.query.detail && r.document.rows[0].index === 10 && r.document.rows[0].intent?.sequence === 8,
    change: d => { const i = d.rows[0].intent; i.label = shift(i.label, -60); i.available_at = shift(i.available_at, -60); i.delay_seconds += 60; } },
  { name: 'accepted target contradicts bar', find: r => whole('decisions')(r) && r.document.rows[0]?.target === '1.00000000',
    change: d => { d.rows[0].target = zero; } },
  ...(['decisions', 'missing', 'deferred', 'insufficient_cash', 'fill'] as const).map((kind): Control => ({
    name: `empty filtered ${kind}`, find: (r, data) => data.summary.report.positions.length === 3 && r.query.slot === 2 && !r.query.after
      && (kind === 'decisions' ? r.kind === kind : r.query.disposition === kind) && r.document.rows.length > 0,
    change: d => { d.rows = []; d.next_after = null; } })),
  { name: 'BBB basis at page boundary', find: r => r.query.disposition === 'fill' && !r.query.slot && r.query.after === 173,
    change: d => { const a = d.rows[0].attempt; a.basis_before = a.released_basis = '31.05201350'; a.realized_pnl = '1.89180135'; } },
  { name: 'one release with two openings', find: r => r.query.disposition === 'fill' && !r.query.slot && r.query.after === 276,
    change: d => { const e = d.rows[0]; e.opens_at = shift(e.opens_at, -60); e.intent.delay_seconds -= 60; } },
  { name: 'profit identity', change: d => { const { portfolio: p, positions } = d.report;
    p.realized_pnl = tick(p.realized_pnl); positions[0].realized_pnl = tick(positions[0].realized_pnl); } },
  { name: 'later recovery', change: d => {
    if (d.sessions !== 7) return false;
    Object.assign(d.report.performance.sessions.maximum_drawdown.recovery, { evaluation: 4, sequence: 4, day: '2024-01-05', interval: 4,
      label: '2024-01-05T14:30:00Z', at: '2024-01-05T14:31:00Z' }); } },
  { name: 'multi-page fee and notional', change: d => { const p = d.report.portfolio;
    if (d.releases !== 400) return false; p.commissions = tick(p.commissions); p.sell_notional = tick(p.sell_notional); } },
  { name: 'multi-page slippage sum', change: d => { const p = d.report.portfolio;
    if (d.releases !== 400) return false; p.modeled_slippage = tick(p.modeled_slippage); } },
  { name: 'later equal loss', change: d => { const t = d.report.performance.releases.maximum_drawdown.trough;
    if (d.releases !== 5 || t?.evaluation !== 3) return false;
    t.evaluation++; t.sequence++; t.label = shift(t.label, 60); t.at = shift(t.at, 60); } },
  ...(['releases', 'sessions'] as const).map((clock): Control => ({ name: `${clock}: later equal fraction`, change: d => {
    if (d.sessions !== 7) return false;
    const draw = d.report.performance[clock].maximum_drawdown;
    const at = (evaluation: number, equity: string) => {
      const day = `2024-01-0${evaluation + 1}`;
      return { evaluation, sequence: evaluation, day, interval: evaluation, label: `${day}T14:30:00Z`, at: `${day}T14:31:00Z`, equity };
    };
    Object.assign(draw, { loss: '20.00000000', peak: at(5, '200.00000000'), trough: at(6, '180.00000000'), recovery: at(7, '200.00000000') });
  } })),
];

export const controls: Control[] = [
  ...overlaps,
  { name: 'detail: odd raw half tick', find: r => !!r.query.detail && r.document.rows[0].attempt?.open === '1.00000003',
    change: d => { d.rows[0].attempt.slippage = '0.00005001'; } },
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
  const views = new Map<string, unknown[]>(), ledgers: Listed[] = [];
  let trail: Trail | undefined;
  for (const { kind, query, document } of data.pages) {
    if (!query.after || query.detail) trail = undefined;
    const page = decodeMinutePage(document, kind, s, query, trail);
    trail = page.trail;
    if (trail && kind === 'events') ledgers.push({ kind, q: query, rows: page.rows as MinuteEvent[], next: page.next, trail });
    if (trail && kind === 'decisions') ledgers.push({ kind, q: query, rows: page.rows as MinuteDecision[], next: page.next, trail });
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
    for (const page of ledgers) checkLedger(page, s, read[page.q.slot - 1], { slot: slot + 1, rows });
    for (const event of details) if (event.slot === slot + 1 && event.attempt) checkExecution(event, slot + 1, rows.find(r => r.index === event.sequence)!, rows);
  }
  for (const page of ledgers) for (const detail of details) checkDetail(detail, page);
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
      if (reply?.kind === 'events' && !name.startsWith('markers:') && !overlaps.some(c => c.name === name)) acceptPage(data, reply); else accept(data);
      accepted.push(name);
    } catch (error) {
      if ((error as Error).name === 'TypeError') throw error;
      refused.push(name);
    }
  }
  return { pages: valid.pages.length, controls: controls.map(c => c.name), refused, accepted };
}
