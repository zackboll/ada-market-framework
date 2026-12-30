// SPDX-License-Identifier: Apache-2.0
import { type createResearchClient } from '../api/research-client.ts';
import { percent, type Disposition, type Query } from '../api/research-contracts.ts';
import { checkDetail, checkExecution, checkLedger, checkPrices, checkTallies, checkValuations, checkViews, secondsBetween, tally,
  type Listed, type Tally, type Trail } from '../api/research-minute-checks.ts';
import { decodeMinutePage, type Execution, type Location, type MinuteDataset, type MinuteDecision, type MinuteEvent,
  type MinutePoint, type MinutePrice, type MinuteSummary, type PerformanceView } from '../api/research-minute-contracts.ts';
import { equityCharts } from '../charts/research-charts.ts';
import { minuteChart } from '../charts/research-minute-chart.ts';
import { renderComparison } from './research-comparison.ts';
import { failure, type ResultView } from './research-result.ts';
import { block, button, details, el, identity, label, live, notice, pagedTable, select, stepper, table, toggle, values } from './research-ui.ts';

type Client = ReturnType<typeof createResearchClient>;
type Clock = 'equity' | 'sessions';
const none = '—';
const outcomes: Record<Execution, string> = { fill: 'Filled', missing: 'Missing opening', insufficient_cash: 'Deferred: insufficient cash' };
const clocks: Record<Clock, string> = { equity: 'Every evaluation release', sessions: 'Last evaluated release of each session' };
function badge(kind: string, text: string) { const node = el('span', text); node.className = `badge ${kind}`; return node; }
const outcome = (kind: Execution) => badge(kind, outcomes[kind]);
function place(at: Location | null): string {
  if (!at) return 'None';
  return at.evaluation ? `${at.at} · ${at.equity} · evaluation ${at.evaluation} · session ${at.day}` : `${at.at} · ${at.equity} · starting capital`;
}
// `index` counts scheduled minutes, so it separates absent observations from
// time that the calendar does not schedule. No price is filled in.
export function describeGap(before: MinutePrice, after: MinutePrice): string {
  const absent = after.index - before.index - 1;
  const closed = secondsBetween(before.bar.timestamp, after.bar.timestamp) / 60 - 1 - absent;
  return [absent ? `${absent} scheduled minute${absent === 1 ? '' : 's'} without an observation` : '',
    closed ? `${closed} unscheduled minute${closed === 1 ? '' : 's'}${before.day === after.day ? ' (break)' : ' (between sessions)'}` : '',
    !absent && !closed && before.day !== after.day ? 'a new session' : ''].filter(Boolean).join(', ');
}

export function renderMinuteResult(host: HTMLElement, client: Client, summary: MinuteSummary): ResultView {
  const { who, portfolio, performance, execution, positions } = summary;
  let dead = false, priceOwner = 0, ledgerOwner = 0, valueOwner = 0, fillOwner = 0;
  let curve: ReturnType<typeof equityCharts> | undefined, price: ReturnType<typeof minuteChart> | undefined;
  const loaded = new Map<Clock, MinutePoint[]>();
  // Evidence of accepted views, which later ones may not contradict.
  const tallies = new Map<number, Tally>();
  let charted: { slot: number; rows: MinutePrice[] } | undefined;
  let listed: Listed | undefined, selected: MinuteEvent | undefined;
  const comparison = summary.comparison ? renderComparison(client, summary) : undefined;
  const slots = positions.map((p, i) => [String(i + 1), identity(p.key)] as const);
  const heading = el('h2', 'Completed intraday simulation');
  const chartNode = el('div'), lossNode = el('div'), priceNode = el('div');
  chartNode.className = 'chart'; lossNode.className = 'chart drawdown';
  priceNode.className = summary.rule.type === 'rsi' ? 'chart minute studies' : 'chart minute';
  const valueNote = live(), priceNote = live(), ledgerNote = live(), fillNote = live(), visible = el('p', 'No visible minutes');
  visible.className = 'visible-range';
  const valueInspector = el('div'), valueData = el('div'), drawdown = el('div'), priceInspector = el('div'), priceData = el('div');
  const gaps = el('div'), fillInspector = el('div'), fillSteps = el('div'), ledgerData = el('div');
  for (const [node, name] of [[valueInspector, 'Selected valuation'], [priceInspector, 'Selected observation'], [fillInspector, 'Selected execution']] as const) {
    node.className = 'inspector'; node.setAttribute('role', 'group'); node.setAttribute('aria-label', name);
  }
  const cash = toggle('Show cash', show => curve?.cash(show)), invested = toggle('Show invested value', show => curve?.invested(show));
  const volume = toggle('Show volume', show => price?.volume(show)), targets = toggle('Show target changes', show => price?.decisions(show));

  async function pages<K extends MinuteDataset>(channel: 'result' | 'price', kind: K, slot: number, owns: () => boolean) {
    const decode = (q: Query) => (raw: unknown) => decodeMinutePage(raw, kind, summary, q);
    const gathered: ReturnType<ReturnType<typeof decode>>['rows'] = [];
    let after: number | null = 0;
    while (after !== null && owns()) {
      const q: Query = { after, slot }, page: ReturnType<ReturnType<typeof decode>> = await client.page(channel, kind, who.id, q, decode(q));
      gathered.push(...page.rows); after = page.next;
    }
    return gathered;
  }

  // --- performance on either clock
  const clock = select('Valuation view', Object.entries(clocks) as [Clock, string][], () => void loadValues());
  let points: { follow: (row: MinutePoint) => void } | undefined;
  function inspectPoint(row: MinutePoint) {
    points?.follow(row);
    const session = clock.control.value === 'sessions';
    valueInspector.replaceChildren(values({ ...(session ? { session_number: row.index, evaluations_in_session: `${row.first}–${row.last} (${row.count})` } : {}),
      evaluation: row.last, release_sequence: row.sequence, trading_session: row.day, calendar_interval: row.interval, label_utc: row.label,
      available_utc: row.available, equity: row.equity, cash: row.cash, invested_value: row.invested, change: row.change,
      period_return: percent(row.period_return), drawdown: percent(row.drawdown), loss_from_peak: row.loss,
      peak_evaluation: row.peak || 'Starting capital', stale_marks_on_holdings: row.stale, stale_marks_on_flat_series: row.stale_flat,
      ...(session ? { stale_holding_during_session: row.any_stale ? 'Yes' : 'No' } : {}) }));
  }
  async function loadValues() {
    const kind = clock.control.value as Clock, owner = ++valueOwner, owns = () => !dead && owner === valueOwner;
    const view = kind === 'equity' ? performance.releases : performance.sessions;
    client.cancel('result'); curve?.remove(); curve = undefined;
    points = undefined; valueInspector.replaceChildren(); valueData.replaceChildren(); drawdown.replaceChildren();
    valueNote.textContent = 'Loading valuations…';
    try {
      const rows = loaded.get(kind) ?? await pages('result', kind, 0, owns);
      if (!owns()) return;
      checkValuations(rows, summary, kind === 'sessions');
      const other = loaded.get(kind === 'equity' ? 'sessions' : 'equity');
      if (other) checkViews(...(kind === 'equity' ? [rows, other] : [other, rows]) as [MinutePoint[], MinutePoint[]]);
      loaded.set(kind, rows); comparison?.valuations(kind === 'equity' ? 'releases' : 'sessions', rows);
      const text = drawdownValues(view);
      drawdown.replaceChildren(values(text));
      const steps = stepper(rows, inspectPoint, 'valuation');
      points = steps;
      valueData.replaceChildren(steps.node, details('Valuation table', pagedTable(
        ['Evaluation', 'Session', 'Bar label (UTC)', 'Available (UTC)', 'Equity', 'Cash', 'Invested', 'Drawdown', 'Stale holdings'], rows,
        r => [String(r.last), r.day, r.label, r.available, r.equity, r.cash, r.invested, percent(r.drawdown), String(r.stale)], 'Valuations', 'valuation')));
      curve = equityCharts(chartNode, lossNode, summary, rows, inspectPoint, true);
      curve.cash(cash.control.checked); curve.invested(invested.control.checked);
      valueNote.textContent = `${rows.length} ${kind === 'equity' ? 'evaluation releases' : 'trading sessions'}. Amber dots mark holdings valued at a stale close.`;
    } catch (error) { if (owns()) failure(valueNote, error); }
  }
  function drawdownValues(view: PerformanceView) {
    const d = view.drawdown;
    return { maximum_drawdown: percent(d.fraction), maximum_drawdown_loss: d.loss, peak: place(d.peak), trough: place(d.trough),
      recovery: d.trough ? d.recovery ? place(d.recovery) : 'Not recovered' : 'None' };
  }

  // --- executions
  function eventDetails(row: MinuteEvent) {
    const a = row.attempt, filled = row.disposition === 'fill';
    const node = el('div'), title = el('p');
    title.append(outcome(row.disposition), row.disposition === 'fill' ? ` Simulated ${a!.side}` : row.intent ? ' Target stays pending; no trade' : ' No target was pending');
    node.append(title, values({ instrument: identity(positions[row.slot - 1]!.key), ...(a ? { side: label(a.side) } : {}), opening_utc: row.opens_at,
      opening_sequence: row.sequence, trading_session: row.day, calendar_interval: row.interval,
      ...(a ? { [filled ? 'executed_quantity' : 'proposed_quantity']: a.quantity, historical_opening_price: a.open, slippage_adjusted_price: a.price,
        [filled ? 'notional' : 'proposed_notional']: a.notional, [filled ? 'commission' : 'proposed_commission']: a.commission,
        [filled ? 'modeled_slippage' : 'proposed_slippage']: a.slippage, realized_pnl: filled && a.side === 'sell' ? a.realized_pnl : none,
        cash_before: a.cash_before, cash_after: a.cash_after, position_before: a.before, position_after: a.after,
        basis_before: a.basis_before, basis_after: a.basis_after } : {}),
      decision_sequence: row.intent?.sequence ?? none, decision_label_utc: row.intent?.label ?? none,
      decision_available_utc: row.intent?.available_at ?? none, decision_target: row.intent?.target ?? none,
      delay_from_availability_to_opening: row.intent ? `${row.intent.delay} seconds` : none }));
    return node;
  }
  // A detail can finish before the current ledger. Keep the choice private
  // until the overlapping request settles, without starting another request.
  let loadingLedger = false;
  function showSelection() {
    if (!selected) return;
    if (loadingLedger) { fillNote.textContent = 'Checking execution against ledger…'; return; }
    try {
      if (listed) checkDetail(selected, listed);
      fillInspector.replaceChildren(eventDetails(selected));
      fillNote.textContent = `${outcomes[selected.disposition]} at the ${selected.opens_at} opening.`;
    } catch (error) { selected = undefined; fillInspector.replaceChildren(); failure(fillNote, error); }
  }
  async function inspectFill(slot: number, row: MinutePrice, rows: MinutePrice[]) {
    const mark = row.event;
    if (!mark) return;
    const owner = ++fillOwner, chart = priceOwner, owns = () => !dead && owner === fillOwner && chart === priceOwner;
    selected = undefined; fillNote.textContent = 'Loading execution…'; fillInspector.replaceChildren();
    try {
      const q = { slot: 0, after: mark.index - 1, detail: true };
      const event = (await client.page('fill', 'events', who.id, q, raw => decodeMinutePage(raw, 'events', summary, q))).rows[0]!;
      if (!owns()) return;
      checkExecution(event, slot, row, rows);
      selected = event; showSelection();
    } catch (error) { if (owns()) failure(fillNote, error); }
  }

  // --- prices of one instrument
  const instrument = select('Completed-run instrument', slots, () => void loadPrice());
  async function loadPrice() {
    const owner = ++priceOwner, slot = Number(instrument.control.value), owns = () => !dead && owner === priceOwner;
    client.cancel('price'); client.cancel('fill'); price?.remove(); price = undefined; charted = undefined; selected = undefined;
    for (const node of [priceInspector, priceData, gaps, fillInspector, fillSteps]) node.replaceChildren();
    fillNote.textContent = ''; visible.textContent = 'No visible minutes'; priceNote.textContent = 'Loading admitted minutes…';
    try {
      const rows = await pages('price', 'bars', slot, owns);
      if (!owns()) return;
      checkPrices(rows, summary, slot, 0, true);
      const counts = tally(rows);
      checkTallies([...new Map(tallies).set(slot, counts).values()], summary);
      tallies.set(slot, counts); charted = { slot, rows }; comparison?.prices(slot, rows);
      // A newly established chart can disprove a previously plausible page.
      // Retire that page, not the chart that is needed to validate Reload.
      if (listed) {
        try { checkLedger(listed, summary, tallies.get(listed.q.slot), charted); }
        catch (error) { refuseLedger(error); }
      }
      const attempts = rows.filter(r => r.event), jumps = rows.flatMap((r, i) => {
        const text = i ? describeGap(rows[i - 1]!, r) : '';
        return text ? [{ from: rows[i - 1]!, to: r, text }] : [];
      });
      const before = new Map(jumps.map(j => [j.to, j.text]));
      let seen: MinutePrice | undefined, steps: { follow: (row: MinutePrice) => void } | undefined;
      const describe = (r: MinutePrice) => `${r.event!.disposition === 'fill' ? 'simulated' : 'deferred'} ${r.event!.side} at ${r.bar.timestamp}`;
      // The one selected execution, however it was chosen. Selecting is
      // explicit: the first execution is not requested by itself.
      let at = -1;
      const back = button('Previous execution', () => choose(attempts[at - 1]!)), next = button('Next execution', () => choose(attempts[at + 1]!));
      const steer = () => {
        const focused = document.activeElement;
        back.disabled = at <= 0; next.disabled = at + 1 >= attempts.length;
        // A disabled button drops the keyboard focus, so the other one takes it.
        if (focused === next && next.disabled) back.focus(); else if (focused === back && back.disabled) next.focus();
      };
      const choose = (row: MinutePrice) => {
        inspect(row);
        if (!row.event) return;
        at = attempts.indexOf(row); steer(); void inspectFill(slot, row, rows);
      };
      const inspect = (row: MinutePrice) => {
        if (seen === row) return;
        seen = row; steps?.follow(row);
        const studies = summary.rule.type === 'rsi' ? { rsi: row.fast ?? 'Not ready' }
          : summary.rule.type === 'dual_sma' ? { fast_sma: row.fast ?? 'Not ready', slow_sma: row.slow ?? 'Not ready' } : {};
        const { timestamp, ...bar } = row.bar;
        priceInspector.replaceChildren(values({ label_utc: timestamp, available_utc: row.available, phase: row.warmup ? 'Warm-up' : 'Evaluation',
          release_sequence: row.index, ...(row.warmup ? {} : { evaluation: row.index - summary.warmup }), trading_session: row.day,
          calendar_interval: row.interval, ...bar, ...studies, accepted_target: row.decision ?? 'No new target',
          since_previous_observation: before.get(row) ?? 'Next scheduled minute' }));
        if (row.event) priceInspector.append(button(`Inspect ${describe(row)}`, () => choose(row)));
      };
      const observations = stepper(rows, inspect);
      steps = observations;
      priceData.replaceChildren(observations.node, details('Exact OHLCV and indicators table', pagedTable(
        ['Bar label (UTC)', 'Session', 'Phase', 'Open', 'High', 'Low', 'Close', 'Volume', 'Indicator 1', 'Indicator 2', 'Accepted target', 'Opening'], rows,
        r => [r.bar.timestamp, r.day, r.warmup ? 'Warm-up' : 'Evaluation', r.bar.open, r.bar.high, r.bar.low, r.bar.close, r.bar.volume, r.fast ?? none,
          r.slow ?? none, r.decision ?? none, r.event ? button(describe(r), () => choose(r)) : none], 'Admitted minutes', 'price')));
      gaps.append(el('p', jumps.length ? `${jumps.length} gap${jumps.length === 1 ? '' : 's'} between observations, each drawn as one empty slot. No price is filled in.`
        : 'No gaps between observations.'));
      if (jumps.length) gaps.append(details('Gaps and session breaks', pagedTable(['After', 'Before', 'Reason'], jumps,
        j => [j.from.bar.timestamp, j.to.bar.timestamp, j.text], 'Gaps between observations', 'gap')));
      if (attempts.length) { steer(); fillSteps.append(back, next); }
      price = minuteChart(priceNode, summary, rows, targets.control.checked, inspect, choose, text => { visible.textContent = text; });
      price.volume(volume.control.checked);
      const fills = attempts.filter(r => r.event!.disposition === 'fill').length;
      priceNote.textContent = rows.length ? `${rows.length} admitted minutes, ${fills} simulated fills, ${attempts.length - fills} cash deferrals.`
        : 'No admitted observations for this instrument.';
    } catch (error) { if (owns()) failure(priceNote, error); }
  }

  // --- ledgers
  const ledger = select('Ledger', [['fill', 'Simulated executions'], ['deferred', 'All openings without a fill'], ['missing', 'Missing openings'],
    ['insufficient_cash', 'Insufficient cash'], ['decisions', 'Accepted targets']], resetLedger);
  const ledgerSeries = select('Ledger instrument', [['0', 'All selected instruments'], ...slots], resetLedger);
  interface Cursor { after: number; trail: Trail }
  const start: Cursor = { after: 0, trail: { seen: 0 } };
  let cursors = [start], following: Cursor | null = null;
  const back = button('Previous ledger page', () => { if (cursors.length > 1) { cursors.pop(); void loadLedger(); } });
  const next = button('Next ledger page', () => { if (following !== null) { cursors.push(following); void loadLedger(); } });
  back.disabled = next.disabled = true;
  function resetLedger() { cursors = [start]; void loadLedger(); }
  function refuseLedger(error: unknown) {
    listed = undefined; following = null; ledgerData.replaceChildren();
    back.disabled = cursors.length === 1; next.disabled = true; failure(ledgerNote, error);
  }
  async function loadLedger() {
    const owner = ++ledgerOwner, owns = () => !dead && owner === ledgerOwner, slot = Number(ledgerSeries.control.value), { after, trail } = cursors.at(-1)!;
    const wanted = ledger.control.value;
    loadingLedger = true;
    ledgerNote.textContent = 'Loading ledger page…'; ledgerData.replaceChildren(); back.disabled = next.disabled = true; following = null; listed = undefined;
    const symbol = (n: number) => positions[n - 1]!.key.symbol;
    try {
      let view: HTMLElement, shown: Listed;
      if (wanted === 'decisions') {
        const q: Query = { after, slot }, page = await client.page('ledger', 'decisions', who.id, q, raw => decodeMinutePage(raw, 'decisions', summary, q, trail));
        shown = { kind: 'decisions', q, ...page, trail: page.trail! };
        view = table(['Release', 'Evaluation', 'Session', 'Bar label (UTC)', 'Available (UTC)', 'Instrument', 'Status', 'Accepted target'], page.rows.map((r: MinuteDecision) =>
          [String(r.sequence), String(r.evaluation), r.day, r.label, r.available_at, symbol(r.slot), badge('decision', 'Decision, not a trade'), r.target]), 'Accepted targets');
      } else {
        const q: Query = { after, slot, disposition: wanted as Disposition };
        const page = await client.page('ledger', 'events', who.id, q, raw => decodeMinutePage(raw, 'events', summary, q, trail));
        shown = { kind: 'events', q, ...page, trail: page.trail! };
        view = wanted === 'fill' ? table(['Opening (UTC)', 'Session', 'Instrument', 'Side', 'Quantity', 'Historical open', 'Execution price', 'Notional', 'Commission',
          'Realized P&L', 'Cash after', 'Decision available (UTC)', 'Inspect'], page.rows.map(r => {
          const a = r.attempt!;
          return [r.opens_at, r.day, symbol(r.slot), badge(a.side, label(a.side)), a.quantity, a.open, a.price, a.notional, a.commission,
            a.side === 'sell' ? a.realized_pnl : none, a.cash_after, r.intent!.available_at, details('Execution details', eventDetails(r))];
        }), 'Simulated execution ledger') : table(['Opening (UTC)', 'Session', 'Outcome', 'Instrument', 'Pending target', 'Decision available (UTC)', 'Proposed quantity',
          'Proposed notional', 'Proposed commission', 'Cash'], page.rows.map(r => [r.opens_at, r.day, outcome(r.disposition), symbol(r.slot),
          r.intent ? badge('pending', r.intent.target) : none, r.intent?.available_at ?? none, r.attempt?.quantity ?? none, r.attempt?.notional ?? none,
          r.attempt?.commission ?? none, r.attempt?.cash_after ?? none]), 'Openings without a fill');
      }
      if (!owns()) return;
      checkLedger(shown, summary, tallies.get(slot), charted);
      listed = shown; loadingLedger = false; showSelection();
      const count = shown.rows.length, more = shown.next;
      ledgerData.replaceChildren(view); following = more === null ? null : { after: more, trail: shown.trail };
      back.disabled = cursors.length === 1; next.disabled = more === null;
      ledgerNote.textContent = count ? `Page ${cursors.length} · ${count} rows in settlement order.` : 'No matching rows.';
    } catch (error) {
      if (owns()) { refuseLedger(error); loadingLedger = false; showSelection(); }
    }
  }

  const metric = (name: string, view: PerformanceView) => [name, String(view.count), percent(view.drawdown.fraction), view.drawdown.loss, percent(view.mean_return),
    percent(view.deviation), view.sharpe ?? 'Unavailable', String(view.stale_valuations)];
  const legend = el('p');
  legend.append(badge('buy', '▲ Simulated buy'), badge('sell', '▼ Simulated sell'), badge('insufficient_cash', '■ Cash deferral'), badge('decision', '● Target change'));
  const holdings = table(['Series', 'Held shares', 'Acquisition basis', 'Mark', 'Mark label (UTC)', 'Mark status', 'Invested value', 'Realized P&L', 'Unrealized P&L',
    'Desired target', 'Outstanding target'], positions.map(p => [identity(p.key), p.shares, p.remaining_basis, p.mark?.price ?? none, p.mark?.label ?? none,
    p.mark ? p.mark.stale ? badge('missing', 'Stale') : 'Fresh' : none, p.invested_value, p.realized_pnl, p.unrealized_pnl, p.desired?.target ?? none,
    p.unresolved ? badge('pending', p.unresolved.target) : none]), 'Final holdings');
  host.replaceChildren(heading, el('p', `Run ${who.id}. These settings and results are frozen: ${summary.releases} scheduled releases, ${summary.warmup} of them warm-up.`),
    block('Intraday performance', values({ starting_capital: portfolio.starting_capital, ending_equity: portfolio.final_equity, net_profit: portfolio.net_profit,
      total_return: percent(performance.releases.total_return), buys: execution.buy_fills, sells: execution.sell_fills, commissions: portfolio.commissions,
      modeled_slippage: portfolio.modeled_slippage, missing_observations: execution.missing_openings, cash_deferrals: execution.cash_deferrals,
      unresolved_final_targets: execution.unresolved_final_targets, sessions_with_stale_holdings: performance.sessions_with_stale,
      annualized_volatility: percent(performance.annualized_volatility), annualized_sharpe: performance.annualized_sharpe, cagr: percent(performance.cagr) }),
      table(['View', 'Valuations', 'Maximum drawdown', 'Drawdown loss', 'Mean return', 'Standard deviation', 'Sharpe', 'Stale valuations'],
        [metric('Every release, not annualized', performance.releases), metric('Trading sessions, before annualization', performance.sessions)], 'Performance by view'),
      el('p', `Annualized values use session returns and the assumed ${summary.effective.sessions_per_year} sessions per year. They describe this simulation, not future returns.`)),
    comparison?.node ?? el('p', 'This run has no benchmark. Choose one under Benchmark and run again to compare.'),
    block('Equity and drawdown', el('p', `Starting capital ${summary.capital} USD at ${summary.opens}. Sessions follow the trading calendar, not UTC dates.`),
      clock.field, cash.field, invested.field, valueNote, chartNode, el('h3', 'Drawdown'), lossNode, drawdown, valueInspector, valueData,
      button('Reload valuations', () => { loaded.delete(clock.control.value as Clock); void loadValues(); })),
    block('Minute prices and simulated executions', instrument.field, volume.field, targets.field, legend,
      el('p', `Gray candles are warm-up. Evaluation begins at ${summary.opens}. Arrows stand at the opening that executed; choose one, or use the buttons, to inspect it.`),
      priceNote, priceNode, visible, gaps, fillSteps, fillNote, fillInspector, priceInspector, priceData, button('Reload prices', () => void loadPrice())),
    block('Execution and target ledgers', ledger.field, ledgerSeries.field, back, next, button('Reload ledger', () => void loadLedger()), ledgerNote, ledgerData),
    block('Final holdings', values({ ending_equity: portfolio.final_equity, cash_available: portfolio.final_cash, invested_value: portfolio.final_invested_value,
      acquisition_basis: portfolio.remaining_basis, realized_pnl: portfolio.realized_pnl, unrealized_pnl: portfolio.unrealized_pnl }), holdings,
      notice('An outstanding target is not a holding. Nothing is liquidated at the end of the replay.')),
    block('Reproducibility', values(summary.effective)));
  void loadValues(); void loadPrice(); void loadLedger();
  return { dispose() {
    dead = true;
    for (const channel of ['result', 'price', 'ledger', 'fill'] as const) client.cancel(channel);
    curve?.remove(); price?.remove(); loaded.clear(); comparison?.dispose();
  } };
}
