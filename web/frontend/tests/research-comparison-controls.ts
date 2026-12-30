// SPDX-License-Identifier: Apache-2.0
// Deliberate defects of served comparison documents. Each names the check that
// must refuse it, so that a control cannot pass because of an unrelated one.
import { checkComparison, checkIdentity, checkPairedClocks, checkPairedIdentity, checkPairs, checkPurchase, checkStrategySide } from '../src/api/research-comparison-checks.ts';
import { decodeComparison, decodePairs, type PairedClock } from '../src/api/research-comparison-contracts.ts';
import { decodeMinuteConfiguration, decodeMinutePage, decodeMinuteSummary, type MinutePoint, type MinutePrice } from '../src/api/research-minute-contracts.ts';
import { tick, type Documents } from './research-minute-controls.ts';

interface Served { kind: 'comparison' | PairedClock; after: number; document: any }
interface Compared extends Documents { comparison: Served[] }
const stages = ['decode', 'summary', 'identity', 'page', 'pairs', 'clocks', 'paired identity', 'strategy', 'purchase'] as const;
type Stage = (typeof stages)[number];
interface View { c: any; rows: any[]; ends: any[]; d: Compared }
interface Control { name: string; stage: Stage; change: (view: View) => unknown }
const zero = '0.00000000', id = 'a'.repeat(64);
const page = (v: View, kind: Served['kind'], after = 0) => v.d.comparison.find(r => r.kind === kind && r.after === after)?.document;
// The same extra stale flat mark on both sides changes no amount or count.
function staleFlat(row: any) {
  if (!row || row.benchmark.stale_held + row.benchmark.stale_flat) return false;
  row.strategy.stale_flat = row.benchmark.stale_flat = 1; return true;
}
const bought = (v: View) => v.c.execution.acquisition ?? undefined;
const acquired = (change: (fill: any, v: View) => unknown) => (v: View) => { const fill = bought(v); return fill ? change(fill, v) : false; };

export const comparisonControls: Control[] = [
  // The document by itself and against the summary.
  { name: 'another run', stage: 'decode', change: v => { const p = page(v, 'comparison'); p.run_id += '0'; } },
  { name: 'another comparison identity on the envelope', stage: 'decode', change: v => { page(v, 'comparison').comparison_sha256 = id; } },
  { name: 'unknown member', stage: 'decode', change: v => { v.c.note = ''; } },
  { name: 'canonical slot of another instrument', stage: 'decode', change: v => { if (!v.c.policy.slot) return false; v.c.policy.slot = v.c.policy.slot === 1 ? 2 : 1; } },
  { name: 'unapproved instrument', stage: 'decode', change: v => { if (!v.c.policy.series) return false; v.c.policy.series.symbol = 'ZZZZ'; } },
  { name: 'other commission assumption', stage: 'decode', change: v => { v.c.assumptions.commission_bps++; } },
  { name: 'other funding', stage: 'decode', change: v => { v.c.assumptions.starting_capital = tick(v.c.assumptions.starting_capital); } },
  { name: 'two passive runs', stage: 'decode', change: v => { v.c.execution.passive_runs = 2; } },
  { name: 'observation counted twice', stage: 'decode', change: v => { v.c.relative.releases.ties++; } },
  { name: 'strategy trace', stage: 'summary', change: v => { v.c.identity.strategy_trace_sha256 = id; } },
  { name: 'passive replay', stage: 'summary', change: v => { v.c.identity.benchmark_replay_sha256 = id; } },
  { name: 'excess profit by one tick', stage: 'summary', change: v => { v.c.relative.excess_profit = tick(v.c.relative.excess_profit); } },
  { name: 'cost split', stage: 'summary', change: v => { v.c.costs.benchmark = tick(v.c.costs.benchmark); v.c.costs.difference = tick(v.c.costs.difference, -1n); v.c.costs.excess_before_costs = tick(v.c.costs.excess_before_costs, -1n); } },
  { name: 'terminal cash moved to invested value', stage: 'summary', change: v => { const a = v.c.account; a.final_cash = tick(a.final_cash, -1n); a.final_invested_value = tick(a.final_invested_value); } },
  { name: 'balanced commission', stage: 'summary', change: acquired((f, v) => {
    const { account: a, costs: k, relative: r } = v.c; if (f.cash_after === zero) return false;
    f.commission = a.commissions = tick(f.commission); f.cash_after = a.final_cash = tick(f.cash_after, -1n); a.final_equity = tick(a.final_equity, -1n); a.net_profit = tick(a.net_profit, -1n);
    a.remaining_basis = tick(a.remaining_basis); a.unrealized_pnl = tick(a.unrealized_pnl, -1n); r.excess_profit = tick(r.excess_profit); k.benchmark = tick(k.benchmark); k.difference = tick(k.difference, -1n);
    for (const p of [v.c.performance.releases, v.c.performance.sessions]) p.net_profit = a.net_profit; }) },
  { name: 'fill at tied availability', stage: 'summary', change: acquired((f, v) => { const w = v.c.execution.desired; f.delay_seconds = 1; f.opens_at = w.available_at.slice(0, 17) + '00Z'; }) },
  { name: 'fill shown as pending', stage: 'summary', change: acquired((_, v) => { v.c.execution.outcome = 'pending'; }) },
  { name: 'other quantity than requested', stage: 'summary', change: acquired(f => { f.quantity = tick(f.quantity, -1n); }) },
  { name: 'allocation sizing by one tick', stage: 'summary', change: v => { const w = v.c.execution.desired; if (v.c.policy.mode !== 'allocated_capital' || !w || w.target === zero || bought(v)) return false;
    w.target = v.c.execution.unresolved.target = tick(w.target, -1n); } },
  { name: 'pending purchase hidden', stage: 'summary', change: v => { if (v.c.execution.outcome !== 'pending') return false; v.c.execution.unresolved = null; } },
  { name: 'information ratio at zero tracking error', stage: 'summary', change: v => { const r = v.c.relative.releases; if (r.tracking_error === null || Number(r.tracking_error)) return false; r.information_ratio = '0.0E+00'; } },
  { name: 'tracking error of one observation', stage: 'summary', change: v => { const r = v.c.relative.sessions; if (r.count !== 1) return false; r.tracking_error = '0.0E+00'; } },
  { name: 'undefined mean as zero', stage: 'summary', change: v => { const r = v.c.relative.releases; if (r.mean !== null) return false; r.mean = '0.0E+00'; } },
  { name: 'release value annualized', stage: 'summary', change: v => { const r = v.c.relative; if (r.releases.tracking_error === null || r.releases.tracking_error === r.sessions.tracking_error) return false; r.annualized_tracking_error = r.releases.tracking_error; } },
  // Identities that agree with every displayed amount.
  { name: 'benchmark policy', stage: 'identity', change: v => { const p = v.c.policy; if (p.mode !== 'allocated_capital' || p.allocation_bps !== 0) return false; Object.assign(v.c.policy, { mode: 'fixed_shares', shares: zero }); delete p.allocation_bps; } },
  { name: 'benchmark trace', stage: 'identity', change: v => { v.c.identity.benchmark_trace_sha256 = id; } },
  { name: 'benchmark identity', stage: 'identity', change: v => { v.c.identity.benchmark_sha256 = id; } },
  { name: 'comparison identity in every document', stage: 'identity', change: v => { v.d.summary.comparison_sha256 = v.c.identity.comparison_sha256 = id; for (const r of v.d.comparison) r.document.comparison_sha256 = id; } },
  // One page of paired observations.
  { name: 'page of another run', stage: 'page', change: v => { const p = page(v, 'releases'); p.run_sha256 = id; } },
  { name: 'page of another benchmark', stage: 'page', change: v => { page(v, 'sessions').comparison_sha256 = id; } },
  { name: 'omitted pair', stage: 'page', change: v => { if (v.rows.length < 3) return false; v.rows.splice(1, 1); } },
  { name: 'repeated pair', stage: 'page', change: v => { if (v.rows.length < 3) return false; v.rows[1] = v.rows[0]; } },
  { name: 'session page as releases', stage: 'page', change: v => { page(v, 'releases').rows = v.ends; } },
  { name: 'early end', stage: 'page', change: v => { if (page(v, 'releases').next_after === null) return false; page(v, 'releases').next_after = null; } },
  // Complete views.
  { name: 'second page repeats a peak', stage: 'pairs', change: v => { const p = page(v, 'releases', 112); if (!p) return false; p.rows[0].strategy.peak_evaluation = p.rows[0].index; p.rows[0].benchmark.peak_evaluation = p.rows[0].index; } },
  { name: 'second page starts from another equity', stage: 'pairs', change: v => { const p = page(v, 'releases', 112); if (!p) return false; p.rows[0].strategy.change = tick(p.rows[0].strategy.change); } },
  { name: 'active return', stage: 'pairs', change: v => { const r = v.rows.find(x => x.active_return && Number(x.active_return)); if (!r) return false; r.active_return = '1.0E-05'; } },
  { name: 'relative wealth', stage: 'pairs', change: v => { const r = v.rows.at(-1); if (r.relative_wealth === null) return false; r.relative_wealth = '1.000001E+00'; } },
  { name: 'normalized equity', stage: 'pairs', change: v => { v.rows.at(-1).benchmark_wealth = '1.000001E+00'; } },
  { name: 'undefined active return as zero', stage: 'pairs', change: v => { const r = v.rows.find(x => x.active_return === null); if (!r) return false; r.active_return = '0.0E+00'; } },
  { name: 'undefined relative wealth as one', stage: 'pairs', change: v => { const r = v.rows.find(x => x.relative_wealth === null); if (!r) return false; r.relative_wealth = '1.0E+00'; } },
  { name: 'relative drawdown after an undefined ratio', stage: 'pairs', change: v => { const r = v.rows.at(-1); if (r.relative_drawdown !== null) return false; r.relative_drawdown = '-5.0E-01'; } },
  { name: 'stale mark of the purchase hidden', stage: 'pairs', change: v => { const r = v.rows.find(x => x.benchmark.stale_held); if (!r) return false; r.benchmark.stale_held = 0; } },
  { name: 'mean active return', stage: 'pairs', change: v => { const r = v.c.relative.releases; if (r.mean === null || !Number(r.mean) || r.information_ratio === null) return false; r.mean = String((Number(r.mean) * 1.001).toExponential(15)).replace(/e([+-])(\d+)$/, (_, s, n) => `E${s}${n.padStart(2, '0')}`);
    r.information_ratio = String((Number(r.information_ratio) * 1.001).toExponential(15)).replace(/e([+-])(\d+)$/, (_, s, n) => `E${s}${n.padStart(2, '0')}`); } },
  { name: 'winning streak', stage: 'pairs', change: v => { const r = v.c.relative.releases; if (r.wins < 2 || r.winning_streak < 2) return false; r.winning_streak--; } },
  { name: 'relative peak', stage: 'pairs', change: v => { const d = v.c.relative.releases.maximum_drawdown; if (d.trough === null || d.trough - (d.peak ?? 0) < 2) return false; d.peak++; } },
  { name: 'relative trough', stage: 'pairs', change: v => { const d = v.c.relative.releases.maximum_drawdown; if (d.trough === null || (d.recovery ?? v.rows.length + 1) - d.trough < 2) return false; d.trough++; } },
  { name: 'relative recovery', stage: 'pairs', change: v => { const d = v.c.relative.releases.maximum_drawdown; if (d.recovery === null) return false; d.recovery = null; } },
  { name: 'benchmark drawdown episode', stage: 'pairs', change: v => { const d = v.c.performance.releases.maximum_drawdown; if (!d.recovery) return false; d.recovery = null; } },
  { name: 'session statistics from releases', stage: 'pairs', change: v => { const { releases: a, sessions: b } = v.c.relative; if (a.maximum_drawdown.fraction === null || a.maximum_drawdown.fraction === b.maximum_drawdown.fraction || !a.maximum_drawdown.trough) return false; b.maximum_drawdown = a.maximum_drawdown; } },
  { name: 'session endpoint marks differ from its last release', stage: 'clocks', change: v => staleFlat(v.ends[0]) },
  // Alterations that every arithmetic relation still allows.
  { name: 'stale mark inside a session', stage: 'paired identity', change: v => staleFlat(v.rows.find(r => !v.ends.some(e => e.last_evaluation === r.index))) },
  { name: 'paired identity', stage: 'identity', change: v => { v.c.identity.relative_sha256 = id; } },
  // Evidence of the other views of the page.
  { name: 'strategy side against the valuations', stage: 'strategy', change: v => { const rows = v.d.pages.filter(p => p.kind === 'equity').flatMap(p => p.document.rows); const r = rows.find((x: any) => x.period_return && Number(x.period_return)); if (!r) return false; r.period_return = r.period_return.replace(/\d(?=E)/, (n: string) => String((Number(n) + 1) % 10)); } },
  { name: 'decision at a later close', stage: 'purchase', change: v => { const w = v.c.execution.desired, f = bought(v); if (!w || v.c.policy.mode !== 'fixed_shares' || f && f.sequence - w.sequence < 3 + v.c.execution.cash_deferrals || !f && w.sequence + v.c.execution.cash_deferrals + 1 > v.d.summary.releases) return false;
    const next = v.d.pages.filter(p => p.kind === 'bars' && p.query.slot === v.c.policy.slot).flatMap(p => p.document.rows).find((b: any) => b.index > w.sequence); if (!next || f && next.available_at >= f.opens_at) return false;
    for (const t of [w, v.c.execution.unresolved]) if (t) { t.sequence = next.index; t.label = next.bar.timestamp; t.available_at = next.available_at; }
    v.c.execution.decision_close = next.bar.close; if (f) f.delay_seconds = (Date.parse(f.opens_at) - Date.parse(next.available_at)) / 1000; } },
  { name: 'deferral not counted', stage: 'purchase', change: v => { if (!v.c.execution.cash_deferrals) return false; v.c.execution.cash_deferrals--; } },
];

// The first check that refuses, in the order in which the page applies them.
async function refusal(d: Compared): Promise<Stage | null> {
  const s = decodeMinuteSummary(d.summary, { id: d.summary.run_id, hash: d.summary.run_sha256 }, decodeMinuteConfiguration(d.configuration));
  let stage: Stage = 'decode';
  try {
    const c = decodeComparison(d.comparison.find(r => r.kind === 'comparison')!.document, s);
    stage = 'summary'; checkComparison(c, s);
    stage = 'identity'; await checkIdentity(c);
    stage = 'page';
    const read = (clock: PairedClock) => d.comparison.filter(r => r.kind === clock).flatMap(r => decodePairs(r.document, clock, s, r.after).rows);
    const releases = read('releases'), sessions = read('sessions');
    stage = 'pairs'; checkPairs(releases, c, s, 'releases'); checkPairs(sessions, c, s, 'sessions');
    stage = 'clocks'; checkPairedClocks(releases, sessions);
    stage = 'paired identity'; await checkPairedIdentity(c, s, releases);
    stage = 'strategy';
    for (const [kind, rows] of [['equity', releases], ['sessions', sessions]] as const) {
      checkStrategySide(rows, d.pages.filter(p => p.kind === kind).flatMap(p => decodeMinutePage(p.document, kind, s, p.query).rows as MinutePoint[]));
    }
    stage = 'purchase';
    for (const slot of s.positions.keys()) {
      checkPurchase(c, s, slot + 1, d.pages.filter(p => p.kind === 'bars' && p.query.slot === slot + 1).flatMap(p => decodeMinutePage(p.document, 'bars', s, p.query).rows as MinutePrice[]));
    }
    return null;
  } catch (error) {
    if ((error as Error).name === 'TypeError') throw error;
    return stage;
  }
}
// The served documents must be accepted. `wrong` lists each applicable control
// that was accepted or refused by a check other than the intended one.
export async function auditComparison(text: string) {
  const valid = await refusal(JSON.parse(text) as Compared), refused: string[] = [], wrong: string[] = valid ? [`valid documents refused by ${valid}`] : [];
  for (const { name, stage, change } of comparisonControls) {
    const d = JSON.parse(text) as Compared, c = d.comparison.find(r => r.kind === 'comparison')!.document.comparison;
    if (change({ d, c, rows: d.comparison.find(r => r.kind === 'releases')!.document.rows, ends: d.comparison.find(r => r.kind === 'sessions')!.document.rows }) === false) continue;
    const by = await refusal(d);
    if (by === stage) refused.push(name); else wrong.push(`${name}: ${by ?? 'accepted'} instead of ${stage}`);
  }
  return { controls: comparisonControls.map(c => c.name), refused, wrong };
}
