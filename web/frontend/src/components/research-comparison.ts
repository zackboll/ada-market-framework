// SPDX-License-Identifier: Apache-2.0
// Strategy against benchmark for one completed intraday run. Nothing is shown
// before the comparison and one complete clock have been validated together.
import type { createResearchClient } from '../api/research-client.ts';
import { ResearchRequestError } from '../api/research-client.ts';
import { checkComparison, checkIdentity, checkPairedClocks, checkPairedIdentity, checkPairs, checkPurchase, checkStrategySide } from '../api/research-comparison-checks.ts';
import { decodeComparison, decodePairs, type Comparison, type Pair, type PairedClock } from '../api/research-comparison-contracts.ts';
import { percent } from '../api/research-contracts.ts';
import { secondsBetween } from '../api/research-minute-checks.ts';
import type { MinutePoint, MinutePrice, MinuteSummary, PerformanceView } from '../api/research-minute-contracts.ts';
import { comparisonCharts, presentations, type ChartChoices, type Presentation } from '../charts/research-comparison-chart.ts';
import { bpsPercent, policyNames } from './research-benchmark.ts';
import { failure } from './research-result.ts';
import { block, button, details, el, identity, live, notice, pagedTable, select, stepper, table, toggle, values } from './research-ui.ts';

const clocks: Record<PairedClock, string> = { releases: 'Every evaluation release', sessions: 'Last evaluated release of each session' };
const none = '—', absent = 'Unavailable';

// Rounded text for overviews. The inspector and the tables keep every digit.
export function brief(text: string | null, shift = 0, unit = ''): string {
  if (text === null) return absent;
  const n = Number(text) * 10 ** shift;
  if (!Number.isFinite(n) || n === 0 && /[1-9]/.test(text.split('E')[0]!)) return text;
  return (n !== 0 && Math.abs(n) < 5e-5 || Math.abs(n) >= 1e15 ? n.toExponential(3) : n.toFixed(4)) + unit;
}
const signed = (text: string) => /^[-0]/.test(text) && !/^0\.\d*[1-9]/.test(text) || text === absent ? text : `+${text}`;
export function elapsed(from: string, to: string): string {
  let rest = secondsBetween(from, to);
  const parts = ([[86_400, 'd'], [3_600, 'h'], [60, 'min'], [1, 's']] as const).flatMap(([size, unit]) => { const n = Math.floor(rest / size); rest -= n * size; return n ? [`${n} ${unit}`] : []; });
  return parts.join(' ') || '0 s';
}
function figures(headings: string[], rows: (string | HTMLElement)[][], title: string) { const node = table(headings, rows, title); node.classList.add('figures'); return node; }

function overview(c: Comparison, s: MinuteSummary) {
  const p = s.portfolio, a = c.account, r = c.relative, own = s.performance, other = c.performance;
  const card = (title: string, value: string, exact: string, text: string) => {
    const node = el('div'), figure = el('strong', value); figure.title = exact; node.append(el('span', title), figure, el('small', text)); return node;
  };
  const cards = el('div'); cards.className = 'cards'; cards.setAttribute('role', 'group'); cards.setAttribute('aria-label', 'Differences');
  cards.append(card('Excess profit', `${signed(r.excess_profit)} USD`, r.excess_profit, 'Strategy equity minus benchmark equity'),
    card('Arithmetic excess return', signed(brief(r.excess_return, 2, ' percentage points')), percent(r.excess_return), 'Excess profit as a share of starting capital'),
    card('Cumulative relative return', signed(brief(r.cumulative_return, 2, '%')), percent(r.cumulative_return), 'Excess profit as a share of final benchmark equity'),
    card('Terminal relative wealth', brief(r.terminal_wealth), r.terminal_wealth ?? absent, 'Strategy equity divided by benchmark equity'));
  const both = figures(['Measure', 'Strategy', 'Benchmark'], [['Starting capital', s.capital, s.capital], ['Ending equity', p.final_equity, a.final_equity], ['Net profit or loss', p.net_profit, a.net_profit],
    ['Total return', brief(own.releases.total_return, 2, '%'), brief(other.releases.total_return, 2, '%')],
    ['Maximum drawdown, releases', brief(own.releases.drawdown.fraction, 2, '%'), brief(other.releases.drawdown.fraction, 2, '%')],
    ['Maximum drawdown, sessions', brief(own.sessions.drawdown.fraction, 2, '%'), brief(other.sessions.drawdown.fraction, 2, '%')],
    ['Commissions', p.commissions, a.commissions], ['Modeled slippage', p.modeled_slippage, a.modeled_slippage], ['Final cash', p.final_cash, a.final_cash],
    ['Invested value', p.final_invested_value, a.final_invested_value], ['Releases with a stale holding', String(own.releases.stale_valuations), String(other.releases.stale_valuations)],
    ['Sessions with a stale holding', String(own.sessions_with_stale), String(other.sessions_with_stale)]], 'Strategy and benchmark');
  const costs = figures(['Execution costs', 'USD'], [['Strategy commissions and slippage', c.costs.strategy], ['Benchmark commissions and slippage', c.costs.benchmark],
    ['Difference in costs', c.costs.difference], ['Excess profit before these costs', signed(c.costs.excess_before_costs)], ['Excess profit', signed(r.excess_profit)]], 'Effect of execution costs');
  return [cards, both, el('h3', 'Effect of execution costs'), costs,
    el('p', 'Costs are already part of both equities. The split keeps the executed quantities: it does not show which trades other costs would have caused.')];
}
function statistics(c: Comparison) {
  const r = c.relative, views = [r.releases, r.sessions], row = (name: string, of: (v: typeof r.releases) => string) => [name, ...views.map(of)];
  return figures(['Per period', 'Releases', 'Sessions'], [row('Observations', v => String(v.count)), row('Defined active returns', v => String(v.wins + v.losses + v.ties)),
    row('Undefined active returns', v => String(v.undefined)), row('Wins / losses / ties', v => `${v.wins} / ${v.losses} / ${v.ties}`),
    row('Longest winning / losing streak', v => `${v.winning_streak} / ${v.losing_streak}`), row('Mean active return', v => brief(v.mean, 2, '%')),
    row('Sample tracking error', v => brief(v.tracking_error, 2, '%')), row('Information ratio', v => brief(v.information_ratio)), row('Maximum relative drawdown', v => brief(v.drawdown.fraction, 2, '%')),
    ['Annualized tracking error', 'Not annualized', brief(r.annualized_tracking_error, 2, '%')], ['Annualized information ratio', 'Not annualized', brief(r.annualized_information_ratio)]], 'Relative statistics');
}
function acquisition(c: Comparison) {
  const { policy: p, execution: e } = c, fill = e.acquisition, wanted = e.desired;
  const node = el('div'), title = el('p'), text = { cash: ['Cash benchmark', 'No instrument, order or cost.'], no_decision: ['No eligible evaluation bar', 'The instrument has no completed minute in the evaluation, so nothing was decided.'],
    zero_target: ['Zero quantity selected', 'The policy chose zero shares. Nothing is pending.'], pending: ['Purchase pending', 'The target was never affordable at an observed opening. Nothing was bought.'],
    acquired: ['Simulated purchase completed', 'One purchase and no later trade.'] }[e.outcome] as [string, string], mark = el('span', text[0]);
  mark.className = `badge ${e.outcome === 'acquired' ? 'fill' : e.outcome === 'pending' ? 'pending' : 'missing'}`; title.append(mark, text[1]);
  node.className = 'inspector'; node.setAttribute('role', 'group'); node.setAttribute('aria-label', 'Benchmark execution');
  node.append(title, values({ policy: policyNames[p.mode], ...(p.key ? { instrument: identity(p.key), result_slot: p.slot } : {}),
    ...(p.shares === null ? {} : { requested_quantity: p.shares }), ...(p.allocation === null ? {} : { allocation: `${p.allocation} bps (${bpsPercent(p.allocation)}) of starting capital` }),
    ...(wanted ? { selected_quantity: wanted.target, decision_sequence: wanted.sequence, decision_label_utc: wanted.label, decision_available_utc: wanted.available_at, decision_close: e.decision_close } : {}),
    ...(fill ? { opening_utc: fill.label, opening_sequence: fill.sequence, trading_session: fill.day, calendar_interval: fill.interval, delay_from_availability_to_opening: `${fill.delay} seconds`,
      historical_opening_price: fill.open, slippage_adjusted_price: fill.price, executed_quantity: fill.quantity, notional: fill.notional, commission: fill.commission, modeled_slippage: fill.slippage } : {}),
    cash_deferrals: e.cash_deferrals, remaining_cash: c.account.final_cash, final_shares: e.shares, outstanding_target: e.unresolved?.target ?? 'None' }));
  return node;
}

export function renderComparison(client: ReturnType<typeof createResearchClient>, summary: MinuteSummary) {
  let dead = false, owner = 0, shown: Comparison | undefined, charts: ReturnType<typeof comparisonCharts> | undefined, selected: Pair | undefined;
  const loaded = new Map<PairedClock, Pair[]>();
  // Evidence of the other views, compared in either arrival order.
  const points = new Map<PairedClock, readonly MinutePoint[]>();
  let bars: { slot: number; rows: readonly MinutePrice[] } | undefined;
  const choices: ChartChoices = { normalized: false, strategy: true, benchmark: true, capital: true, relative: 'relative_wealth' };
  const note = live(), fixed = el('div'), paired = el('div'), stats = el('div'), purchase = el('div'), inspector = el('div'), episodes = el('div'), data = el('div');
  const nodes = { equity: el('div'), drawdown: el('div'), relative: el('div') };
  for (const [key, node] of Object.entries(nodes)) { node.className = key === 'drawdown' ? 'chart drawdown' : 'chart'; node.setAttribute('role', 'img'); }
  nodes.equity.setAttribute('aria-label', 'Strategy and benchmark equity'); nodes.drawdown.setAttribute('aria-label', 'Strategy and benchmark drawdown'); nodes.relative.setAttribute('aria-label', 'Relative performance');
  inspector.className = 'inspector'; inspector.setAttribute('role', 'group'); inspector.setAttribute('aria-label', 'Selected paired observation');
  const redraw = () => { try { charts?.show(); if (selected) charts?.select(selected); } catch (error) { failure(note, error); } };
  const clock = select('Comparison clock', Object.entries(clocks) as [PairedClock, string][], () => void load());
  const scale = select('Equity scale', [['usd', 'USD'], ['normalized', 'Normalized to 1.0']], () => { choices.normalized = scale.control.value === 'normalized'; redraw(); });
  const relative = select('Relative presentation', Object.entries(presentations).map(([key, p]) => [key, p.title] as const), () => { choices.relative = relative.control.value as Presentation; redraw(); });
  const visibility = (title: string, key: 'strategy' | 'benchmark' | 'capital') => toggle(title, show => { choices[key] = show; redraw(); }).field;
  const own = visibility('Show strategy', 'strategy'), other = visibility('Show benchmark', 'benchmark'), capital = visibility('Show starting capital', 'capital');
  own.className = 'line strategy'; other.className = 'line benchmark';

  function clear() {
    charts?.remove(); charts = undefined; selected = undefined; paired.hidden = true;
    for (const node of [inspector, episodes, data]) node.replaceChildren();
  }
  // Contradictory evidence does not say which side is wrong: show none of it.
  function retire(error: unknown) {
    owner++; client.cancel('comparison'); client.cancel('paired');
    shown = undefined; loaded.clear(); clear();
    for (const node of [fixed, stats, purchase]) node.replaceChildren();
    failure(note, error);
  }
  function corroborate(c: Comparison, pairs: ReadonlyMap<PairedClock, Pair[]>) {
    for (const [key, rows] of pairs) { const known = points.get(key); if (known) checkStrategySide(rows, known); }
    if (bars) checkPurchase(c, summary, bars.slot, bars.rows);
  }
  function recheck() { if (shown) try { corroborate(shown, loaded); } catch (error) { retire(error); } }

  function inspect(row: Pair) {
    if (row === selected) return;
    selected = row; steps?.follow(row);
    const session = clock.control.value === 'sessions', { strategy: a, benchmark: b } = row;
    inspector.replaceChildren(values({ ...(session ? { session_number: row.index, evaluations_in_session: `${row.first}–${row.last} (${row.count})` } : {}), evaluation: row.last, release_sequence: row.sequence,
      trading_session: row.day, calendar_interval: row.interval, label_utc: row.label, available_utc: row.available }),
    figures(['Exact values', 'Strategy', 'Benchmark'], [['Equity', a.equity, b.equity], ['Change', a.change, b.change], ['Period return', percent(a.period_return), percent(b.period_return)],
      ['Drawdown', percent(a.drawdown), percent(b.drawdown)], ['Peak evaluation', a.peak ? String(a.peak) : 'Starting capital', b.peak ? String(b.peak) : 'Starting capital'],
      ['Normalized wealth', row.strategy_wealth, row.benchmark_wealth], ['Stale marks on holdings', String(a.stale), String(b.stale)], ['Stale marks on flat series', String(a.stale_flat), String(b.stale_flat)],
      ...(session ? [['Stale holding during session', a.any_stale ? 'Yes' : 'No', b.any_stale ? 'Yes' : 'No']] : [])], 'Selected values'),
    values({ relative_wealth: row.relative_wealth, cumulative_relative_return: percent(row.cumulative_return), active_period_return: percent(row.active_return), relative_drawdown: percent(row.relative_drawdown) }));
  }
  let steps: { follow: (row: Pair) => void } | undefined;
  function episodeTable(c: Comparison, rows: readonly Pair[], kind: PairedClock) {
    const ends = new Map(rows.map(r => [r.last, r])), start = { available: summary.opens };
    const at = (n: number) => n ? ends.get(n)! : start, place = (n: number) => n ? `${ends.get(n)!.available} · evaluation ${n}` : `${summary.opens} · starting capital`;
    const line = (name: string, fraction: string | null, peak: number | null, trough: number | null, recovery: number | null) => trough === null ? [name, fraction === null ? absent : 'No loss', none, none, none]
      : [name, brief(fraction, 2, '%'), place(peak!), `${place(trough)} (${elapsed(at(peak!).available, at(trough).available)} after the peak)`,
        recovery === null ? 'Not recovered by the end' : `${place(recovery)} (${elapsed(at(trough).available, at(recovery).available)} after the trough)`];
    const absolute = (name: string, { drawdown: d }: PerformanceView) => line(name, d.fraction, d.peak?.evaluation ?? null, d.trough?.evaluation ?? null, d.recovery?.evaluation ?? null), d = c.relative[kind].drawdown;
    const node = table(['Maximum loss', 'Magnitude', 'Peak (UTC)', 'Trough (UTC)', 'Recovery (UTC)'], [absolute('Strategy', summary.performance[kind]), absolute('Benchmark', c.performance[kind]),
      line('Relative wealth', d.fraction, d.peak, d.trough, d.recovery)], 'Maximum drawdown episodes');
    node.classList.add('wrapped'); return node;
  }
  function publish(c: Comparison, rows: Pair[], kind: PairedClock) {
    if (!shown) { fixed.replaceChildren(...overview(c, summary)); stats.replaceChildren(statistics(c)); purchase.replaceChildren(acquisition(c)); }
    shown = c; paired.hidden = false;
    episodes.replaceChildren(episodeTable(c, rows, kind));
    const stepping = stepper(rows, row => { inspect(row); try { charts?.select(row); } catch { /* The note already names it. */ } }, 'paired observation');
    steps = stepping;
    data.replaceChildren(stepping.node, details('Paired observation table', pagedTable(['Evaluation', 'Session', 'Available (UTC)', 'Strategy equity', 'Benchmark equity', 'Strategy drawdown', 'Benchmark drawdown',
      'Relative wealth', 'Cumulative relative return', 'Active return', 'Relative drawdown', 'Stale holdings'], rows, r => [String(r.last), r.day, r.available, r.strategy.equity, r.benchmark.equity, percent(r.strategy.drawdown),
      percent(r.benchmark.drawdown), r.relative_wealth ?? absent, percent(r.cumulative_return), percent(r.active_return), percent(r.relative_drawdown), `${r.strategy.stale} / ${r.benchmark.stale}`], 'Paired observations', 'paired')));
    const holes = rows.filter(r => r.active_return === null || r.relative_wealth === null || r.relative_drawdown === null).length;
    note.textContent = `${rows.length} paired ${kind === 'releases' ? 'evaluation releases' : 'trading sessions'}. ${holes ? `${holes} have an undefined relative value, shown as a gap.` : 'Every relative value is defined.'}`;
    try { charts = comparisonCharts(nodes, summary, c, kind, rows, choices, inspect); } catch (error) { failure(note, error); }
  }
  async function load() {
    const mine = ++owner, kind = clock.control.value as PairedClock, owns = () => !dead && mine === owner;
    client.cancel('comparison'); client.cancel('paired'); clear();
    note.textContent = 'Loading comparison…';
    try {
      let c = shown;
      if (!c) {
        c = await client.comparison(summary.who.id, raw => decodeComparison(raw, summary));
        checkComparison(c, summary); await checkIdentity(c);
      }
      let rows = loaded.get(kind);
      if (!rows) {
        rows = [];
        for (let after: number | null = 0; after !== null && owns();) {
          const from: number = after, page = await client.pairs(kind, summary.who.id, from, raw => decodePairs(raw, kind, summary, from));
          rows.push(...page.rows); after = page.next;
        }
        if (!owns()) return;
        checkPairs(rows, c, summary, kind);
        if (kind === 'releases') await checkPairedIdentity(c, summary, rows);
      }
      if (!owns()) return;
      const all = new Map(loaded).set(kind, rows);
      if (all.size === 2) checkPairedClocks(all.get('releases')!, all.get('sessions')!);
      corroborate(c, all);
      loaded.set(kind, rows); publish(c, rows, kind);
    } catch (error) {
      if (!owns()) return;
      // A failed request says nothing about what was already validated.
      if (error instanceof ResearchRequestError) failure(note, error); else retire(error);
    }
  }
  const controls = el('div'); controls.className = 'controls'; controls.append(scale.field, own, other, capital);
  paired.hidden = true;
  paired.append(el('h3', 'Equity'), controls, nodes.equity, el('h3', 'Absolute drawdown'), el('p', 'Loss from each portfolio’s own highest equity, drawn at or below zero. Amber dots above mark holdings valued at a stale close.'), nodes.drawdown,
    el('h3', 'Relative performance'), relative.field, el('p', 'Relative drawdown is the loss from the highest relative wealth. It is not the difference between the two drawdowns above.'), nodes.relative,
    button('Show all observations', () => charts?.fit()), el('h3', 'Maximum drawdown and recovery'), episodes, data, inspector);
  const node = block('Performance comparison', notice('Simulated price returns without dividends, corporate actions or interest. Neither result promises future performance.'), note, fixed, clock.field, button('Reload comparison', () => { shown = undefined; loaded.clear(); for (const n of [fixed, stats, purchase]) n.replaceChildren(); void load(); }), paired,
    el('h3', 'Relative statistics'), stats, el('h3', 'Benchmark execution'), purchase);
  node.classList.add('comparison');
  void load();
  return { node, valuations(kind: PairedClock, rows: readonly MinutePoint[]) { points.set(kind, rows); recheck(); },
    prices(slot: number, rows: readonly MinutePrice[]) { bars = { slot, rows }; recheck(); },
    dispose() { dead = true; client.cancel('comparison'); client.cancel('paired'); clear(); loaded.clear(); points.clear(); bars = undefined; } };
}
