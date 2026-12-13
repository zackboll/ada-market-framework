// SPDX-License-Identifier: Apache-2.0
import { ObsoleteRequest, ResearchRequestError, type createResearchClient } from '../api/research-client.ts';
import { decodePage, percent, type Dataset, type DecisionRow, type Disposition, type EquityRow,
  type EventRow, type PriceRow, type Query, type Summary } from '../api/research-contracts.ts';
import { equityCharts, priceChart } from '../charts/research-charts.ts';
import { block, button, details, el, identity, label, live, select, table, toggle, values } from './research-ui.ts';

export interface ResultView { dispose(): void }
type Client = ReturnType<typeof createResearchClient>;
const none = '—';
function failure(node: HTMLElement, error: unknown) {
  if (!(error instanceof ObsoleteRequest)) node.textContent = error instanceof ResearchRequestError ? error.message
    : error instanceof RangeError ? 'A coordinate cannot be plotted safely. Use the exact-value table.'
      : 'The page could not be validated. No unverified rows are displayed.';
}
function ordered(previous: { date: string; available: string } | undefined, next: { date: string; available: string }) {
  if (previous && (previous.date >= next.date || previous.available >= next.available)) throw new Error('Invalid page boundary');
}

export function renderResult(host: HTMLElement, client: Client, summary: Summary): ResultView {
  const { who, portfolio, performance, execution } = summary;
  let dead = false, priceGeneration = 0, ledgerGeneration = 0, equityGeneration = 0;
  let equity: ReturnType<typeof equityCharts> | undefined;
  let price: ReturnType<typeof priceChart> | undefined;
  const slotOptions = summary.positions.map((p, i) => [String(i + 1), identity(p.key)] as const);
  const heading = el('h2', 'Completed backtest'); heading.tabIndex = -1;
  const equityNode = el('div'), drawdownNode = el('div'), priceNode = el('div');
  equityNode.className = priceNode.className = 'chart'; drawdownNode.className = 'chart drawdown';
  const equityNote = live(), priceNote = live(), ledgerNote = live(), fillNote = live();
  const equityData = el('div'), priceData = el('div'), ledgerData = el('div');
  const equityInspector = el('div'), priceInspector = el('div'), fillInspector = el('div');
  const cash = toggle('Show cash', show => equity?.cash(show));
  const invested = toggle('Show invested value', show => equity?.invested(show));
  const volume = toggle('Show volume', show => price?.volume(show));

  function stepper<T>(rows: T[], inspect: (row: T) => void) {
    const node = el('div'); let index = 0;
    const previous = button('Previous observation', () => show(index - 1));
    const next = button('Next observation', () => show(index + 1));
    function show(i: number) {
      index = i; previous.disabled = i <= 0; next.disabled = i + 1 >= rows.length;
      if (rows.length) inspect(rows[i]!);
    }
    node.append(previous, next); show(0); return node;
  }
  async function pages(channel: 'result' | 'price', kind: 'equity' | 'bars', slot: number, owns: () => boolean) {
    const gathered: (EquityRow | PriceRow)[] = [];
    let after: number | null = 0;
    while (after !== null && owns()) {
      const q: Query = { after, slot };
      const page = await client.page(channel, kind, who.id, q, raw => decodePage(raw, kind, summary, q));
      if (!owns()) return [];
      for (const row of page.rows) {
        if (!('date' in row && 'available' in row)) throw new Error('Unexpected chart row');
        ordered(gathered.at(-1), row); gathered.push(row);
      }
      after = page.next;
    }
    return gathered;
  }
  async function loadEquity() {
    const generation = ++equityGeneration;
    const owns = () => !dead && generation === equityGeneration;
    equityNote.textContent = 'Loading exact equity and drawdown observations…';
    try {
      const rows = (await pages('result', 'equity', 0, owns)).filter((r): r is EquityRow => 'equity' in r);
      if (!owns()) return;
      if (rows.length !== performance.evaluation_valuations || (rows.length &&
        (rows[0]!.available <= summary.opens! || rows.at(-1)!.equity !== portfolio.final_equity))) throw new Error('Equity alignment');
      const inspect = (row: EquityRow) => equityInspector.replaceChildren(values({ date: row.date, available_at: row.available,
        equity: row.equity, cash: row.cash, invested_value: row.invested, drawdown: percent(row.drawdown), stale_holdings: row.stale }));
      equityData.replaceChildren(stepper(rows, inspect));
      // Keep the accessible table bounded independently of the rendered chart.
      const tabular = el('div');
      let offset = 0;
      const back = button('Previous valuation page', () => { offset -= 64; renderTable(); });
      const next = button('Next valuation page', () => { offset += 64; renderTable(); });
      function renderTable() {
        back.disabled = offset === 0; next.disabled = offset + 64 >= rows.length;
        tabular.replaceChildren(back, next, table(['Date', 'Availability (UTC)', 'Equity', 'Cash', 'Invested', 'Drawdown', 'Stale holdings'],
          rows.slice(offset, offset + 64).map(r => [r.date, r.available, r.equity, r.cash, r.invested, percent(r.drawdown), String(r.stale)]), 'Equity observations'));
      }
      renderTable(); equityData.append(details('Equity and drawdown table', tabular));
      equityNote.textContent = rows.length ? `${rows.length} evaluation valuations. Amber dots indicate retained stale marks.`
        : 'No evaluation valuation periods. Starting capital is the only baseline.';
      equity?.remove(); equity = equityCharts(equityNode, drawdownNode, summary, rows, inspect);
      equity.cash(cash.control.checked); equity.invested(invested.control.checked);
    } catch (error) { if (owns()) failure(equityNote, error); }
  }
  function eventDetails(row: EventRow) {
    const attempt = row.attempt;
    return values({ series: identity(summary.positions[row.slot - 1]!.key), execution_date: row.date, modeled_open_utc: row.opens_at,
      disposition: label(row.disposition), origin_sequence: row.intent?.sequence ?? none, origin_available_at: row.intent?.available_at ?? none,
      desired_target: row.intent?.target ?? none, side: attempt?.side ?? none, quantity: attempt?.quantity ?? none,
      stored_open: attempt?.open ?? none, execution_price: attempt?.price ?? none, notional: attempt?.notional ?? none,
      commission: attempt?.commission ?? none, shares_before: attempt?.before ?? none, shares_after: attempt?.after ?? none,
      cash_after: attempt?.cash_after ?? none, realized_pnl: attempt?.realized_pnl ?? none });
  }
  async function inspectFill(slot: number, row: PriceRow) {
    if (!row.fill) return;
    const generation = priceGeneration, [index, side] = row.fill;
    fillNote.textContent = 'Loading exact simulated fill…'; fillInspector.replaceChildren();
    try {
      const q = { slot: 0, after: index - 1, detail: true };
      const page = await client.page('fill', 'events', who.id, q, raw => decodePage(raw, 'events', summary, q));
      if (dead || generation !== priceGeneration) return;
      const event = page.rows[0];
      if (!event || !('disposition' in event) || event.disposition !== 'fill' || event.slot !== slot || event.date !== row.date
        || event.sequence !== row.index || event.attempt?.side !== side || event.attempt.open !== row.bar.open) throw new Error('Fill alignment');
      fillInspector.replaceChildren(eventDetails(event)); fillNote.textContent = 'Simulated fill (slippage may change the execution price).';
    } catch (error) { if (!dead && generation === priceGeneration) failure(fillNote, error); }
  }
  const instrument = select('Completed-run instrument', slotOptions, () => void loadPrice());
  async function loadPrice() {
    const generation = ++priceGeneration, slot = Number(instrument.control.value);
    const owns = () => !dead && generation === priceGeneration;
    client.cancel('price'); client.cancel('fill');
    price?.remove(); price = undefined;
    priceData.replaceChildren(); priceInspector.replaceChildren(); fillInspector.replaceChildren(); fillNote.textContent = '';
    priceNote.textContent = 'Loading admitted observations…';
    try {
      const rows = (await pages('price', 'bars', slot, owns)).filter((r): r is PriceRow => 'bar' in r);
      if (!owns()) return;
      let seen: PriceRow | undefined;
      const inspect = (row: PriceRow) => {
        if (seen === row) return; seen = row;
        client.cancel('fill'); fillNote.textContent = ''; fillInspector.replaceChildren();
        priceInspector.replaceChildren(values({ ...row.bar, phase: row.warmup ? 'Warm-up' : 'Evaluation', available_at: row.available,
          ...(summary.rule.type === 'rsi' ? { rsi: row.fast } : summary.rule.type === 'dual_sma' ? { fast_sma: row.fast, slow_sma: row.slow } : {}) }));
        if (row.fill) priceInspector.append(button(`Inspect simulated ${row.fill[1]} on ${row.date}`, () => void inspectFill(slot, row)));
      };
      priceData.replaceChildren(stepper(rows, inspect));
      const tabular = el('div'); let offset = 0;
      const back = button('Previous price page', () => { offset -= 64; renderTable(); });
      const next = button('Next price page', () => { offset += 64; renderTable(); });
      function renderTable() {
        back.disabled = offset === 0; next.disabled = offset + 64 >= rows.length;
        tabular.replaceChildren(back, next, table(['UTC label', 'Phase', 'Open', 'High', 'Low', 'Close', 'Volume', 'Indicator 1', 'Indicator 2', 'Simulated fill'],
          rows.slice(offset, offset + 64).map(r => [r.bar.timestamp, r.warmup ? 'Warm-up' : 'Evaluation', r.bar.open, r.bar.high,
            r.bar.low, r.bar.close, r.bar.volume, r.fast ?? none, r.slow ?? none,
            r.fill ? button(`${r.fill[1]} ${r.date}`, () => { inspect(r); void inspectFill(slot, r); }) : none]), 'Admitted OHLCV'));
      }
      renderTable(); priceData.append(details('Exact OHLCV and indicators table', tabular));
      priceNote.textContent = rows.length ? `${rows.length} admitted bars. Gray candles are warm-up; only actual simulated fills have arrows.`
        : 'No admitted observations for this instrument.';
      price = priceChart(priceNode, summary, rows, inspect); price.volume(volume.control.checked);
    } catch (error) { if (owns()) failure(priceNote, error); }
  }

  const ledger = select('Ledger', [['fill', 'Simulated executions'], ['deferred', 'Deferred executions'],
    ['missing', 'Missing openings'], ['insufficient_cash', 'Insufficient cash'], ['decisions', 'Strategy decisions']], resetLedger);
  const ledgerSeries = select('Ledger instrument', [['0', 'All selected instruments'], ...slotOptions], resetLedger);
  let cursors = [0];
  const ledgerBack = button('Previous ledger page', () => { if (cursors.length > 1) { cursors.pop(); void loadLedger(); } });
  const ledgerNext = button('Next ledger page', () => {});
  ledgerNext.disabled = ledgerBack.disabled = true;
  let nextCursor: number | null = null;
  ledgerNext.addEventListener('click', () => { if (nextCursor !== null) { cursors.push(nextCursor); void loadLedger(); } });
  function resetLedger() { cursors = [0]; void loadLedger(); }
  async function loadLedger() {
    const generation = ++ledgerGeneration;
    const owns = () => !dead && generation === ledgerGeneration;
    const kind: Dataset = ledger.control.value === 'decisions' ? 'decisions' : 'events';
    const q: Query = { after: cursors.at(-1)!, slot: Number(ledgerSeries.control.value),
      ...(kind === 'events' && { disposition: ledger.control.value as Disposition }) };
    ledgerNote.textContent = 'Loading ledger page…'; ledgerData.replaceChildren(); ledgerNext.disabled = ledgerBack.disabled = true;
    nextCursor = null;
    try {
      const page = await client.page('ledger', kind, who.id, q, raw => decodePage(raw, kind, summary, q));
      if (!owns()) return;
      const symbol = (slot: number) => summary.positions[slot - 1]!.key.symbol;
      if (kind === 'decisions') {
        const rows = page.rows as DecisionRow[];
        ledgerData.append(table(['Release', 'Modeled availability', 'Instrument', 'Accepted target'], rows.map(r =>
          [String(r.intent.sequence), r.intent.available_at, identity(summary.positions[r.slot - 1]!.key), r.intent.target]), 'Strategy decisions'));
      } else {
        const rows = page.rows as EventRow[];
        ledgerData.append(q.disposition === 'fill' ? table(['Date', 'Symbol', 'Side', 'Quantity', 'Open', 'Execution', 'Notional', 'Commission',
          'Realized P&L', 'Cash after', 'Inspect'], rows.map(r => {
          const a = r.attempt!;
          return [r.date, symbol(r.slot), a.side, a.quantity, a.open, a.price, a.notional, a.commission, a.realized_pnl, a.cash_after,
            details('Fill details', eventDetails(r))];
        }), 'Simulated execution ledger') : table(['Date', 'Disposition', 'Instrument', 'Desired target', 'Origin', 'Proposed quantity',
          'Proposed notional', 'Proposed commission'], rows.map(r => [r.date, label(r.disposition), identity(summary.positions[r.slot - 1]!.key),
          r.intent?.target ?? none, r.intent ? `${r.intent.sequence} · ${r.intent.available_at}` : none, r.attempt?.quantity ?? none,
          r.attempt?.notional ?? none, r.attempt?.commission ?? none]), 'Deferred execution ledger'));
      }
      nextCursor = page.next; ledgerBack.disabled = cursors.length === 1; ledgerNext.disabled = nextCursor === null;
      ledgerNote.textContent = page.rows.length ? `Page ${cursors.length} · ${page.rows.length} rows in deterministic order.` : 'No matching rows.';
    } catch (error) { if (owns()) { ledgerBack.disabled = cursors.length === 1; failure(ledgerNote, error); } }
  }

  const positions = table(['Series', 'Held shares', 'Basis', 'Known close', 'Mark availability', 'Stale', 'Invested value', 'Realized P&L',
    'Unrealized P&L', 'Desired target', 'Unresolved target'], summary.positions.map(p => [identity(p.key), p.shares, p.remaining_basis,
    p.mark?.price ?? none, p.mark?.available_at ?? none, p.mark ? p.mark.stale ? 'Yes' : 'No' : none, p.invested_value,
    p.realized_pnl, p.unrealized_pnl, p.desired?.target ?? none, p.unresolved?.target ?? none]), 'Final positions');
  host.replaceChildren(heading, el('p', `Run ${who.id}. Effective settings below are frozen for this result.`),
    block('Performance dashboard', values({ starting_capital: portfolio.starting_capital, final_equity: portfolio.final_equity,
      net_profit: portfolio.net_profit, total_return: percent(performance.total_return), cagr: percent(performance.cagr),
      maximum_drawdown: percent(performance.maximum_drawdown), annualized_volatility: percent(performance.annualized_volatility),
      sharpe: performance.sharpe, commissions: portfolio.commissions, modeled_slippage: portfolio.modeled_slippage,
      simulated_fills: execution.buy_fills + execution.sell_fills, cash_deferrals: execution.cash_deferrals,
      missing_openings: execution.missing_openings, unresolved_final_targets: execution.unresolved_final_targets,
      stale_valuations: performance.stale_valuations }), el('p', 'CAGR and volatility describe this simulation, not future returns.')),
    block('Equity and drawdown', el('p', `Separate initial capital baseline: ${summary.capital} USD${summary.opens ? ` at ${summary.opens}` : ''}.`),
      cash.field, invested.field, equityNote, equityNode, el('h3', 'Drawdown'), drawdownNode,
      values({ maximum_drawdown: percent(performance.maximum_drawdown), peak_utc: performance.peak_at, trough_utc: performance.trough_at }),
      equityInspector, equityData, button('Refresh equity display', () => void loadEquity())),
    block('Admitted prices and simulated fills', instrument.field, volume.field,
      el('p', `Evaluation begins ${summary.effective.evaluation_start}. Prices before this date are warm-up.`), priceNote, priceNode, priceInspector,
      fillNote, fillInspector, priceData, button('Refresh price display', () => void loadPrice())),
    block('Execution and decision ledgers', ledger.field, ledgerSeries.field, ledgerBack, ledgerNext,
      button('Refresh ledger', () => void loadLedger()), ledgerNote, ledgerData),
    block('Final portfolio', values({ marked_equity: portfolio.final_equity, cash_available: portfolio.final_cash,
      invested_value: portfolio.final_invested_value, remaining_basis: portfolio.remaining_basis, realized_pnl: portfolio.realized_pnl,
      unrealized_pnl: portfolio.unrealized_pnl }), positions, el('p', 'Unresolved targets are not holdings. No forced liquidation is modeled.')),
    block('Reproducibility', values(summary.effective as Record<string, string | number>)));
  void loadEquity(); void loadPrice(); void loadLedger();
  return { dispose() {
    dead = true; client.cancel('result'); client.cancel('price'); client.cancel('ledger'); client.cancel('fill');
    equity?.remove(); price?.remove();
  } };
}