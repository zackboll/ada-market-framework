// SPDX-License-Identifier: Apache-2.0
import { expect, test } from '@playwright/test';
import { api, apply, areas, block, editor, equity, hold, inspected, ledgers, open, press, prices, rows, run, runButton, settle, token, unlock, walk,
  withMinute, type OracleEvent } from './research-minute-page.ts';

const colors = { buy: '#00e5a8', sell: '#ff5c8a', deferred: '#ffb347' };
const day = '2024-01-02T14:3';
const refused = 'The page could not be validated. No unverified rows are displayed.';
const near = (shown: string, wanted: number | null) => wanted === null ? expect(shown).toBe('Not ready')
  : expect(Math.abs(Number(shown) - wanted)).toBeLessThanOrEqual(Math.max(Math.abs(wanted), 1e-9) * 1e-12);
const share = (shown: string) => Number(shown.replace('%', '')) / 100;

function checkExecution(shown: Record<string, string>, event: OracleEvent, symbol: string) {
  const a = event.attempt!, fill = event.disposition === 'fill';
  expect(shown.Instrument).toContain(symbol + ' ');
  expect(shown).toMatchObject({ Side: a.side === 'buy' ? 'Buy' : 'Sell', 'Execution opening (UTC)': event.opens_at, 'Trading session': event.day,
    [fill ? 'Executed quantity' : 'Proposed quantity']: a.quantity, 'Historical opening price': a.open, 'Slippage adjusted price': a.price,
    [fill ? 'Notional' : 'Proposed notional']: a.notional, [fill ? 'Commission' : 'Proposed commission']: a.commission,
    'Realized P&L': fill && a.side === 'sell' ? a.realized_pnl : '—', 'Cash before': a.cash_before, 'Cash after': a.cash_after,
    'Position before': a.before, 'Position after': a.after, 'Decision bar label (UTC)': event.intent!.label,
    'Decision available (UTC)': event.intent!.available_at, 'Decision target': event.intent!.target,
    'Delay from availability to opening': `${event.intent!.delay_seconds} seconds` });
}

test('strict minute timing: decisions, markers and inspected executions', async ({ page }, info) => {
  await withMinute('a', async ({ origin, oracle }) => {
    const traffic = await open(page, origin);
    await expect(editor(page).getByText('Every execution shown here is simulated.')).toBeVisible();
    let asked = '';
    page.once('dialog', dialog => { asked = dialog.message(); void dialog.dismiss(); });
    await runButton(page).click();
    expect(asked).toContain('No order is placed');
    expect(traffic.posts).toEqual([]);
    await run(page);
    await expect(prices(page).getByText('5 admitted minutes, 2 simulated fills, 0 cash deferrals.')).toBeVisible();
    expect(traffic.posts).toEqual([{ path: expect.stringMatching(/^\/api\/v1\/research\/runs\?idle=[0-9a-f]{32}-0$/), body: {
      schema_version: 2, series: [1], replay_start: day + '0:00Z', evaluation_start: day + '1:00Z', replay_end: day + '4:00Z', missing_policy: 'complete',
      starting_capital: '100.00000000', fixed_commission: '0.00000000', maximum_target_quantity: '10.00000000', commission_bps: 0, slippage_bps: 0,
      sessions_per_year: 250, strategy: { type: 'dual_sma', parameters: { target_shares: '1.00000000', fast_period: 1, slow_period: 2 } } } }]);
    // The visible range is reported in the frame after the chart is fitted.
    await expect(prices(page).getByText('2024-01-02 14:30 — 2024-01-02 14:34 UTC')).toBeVisible();

    // The drawn arrows, not the table, lead to the executions. At the 14:32
    // opening the 14:31 decision has only just become available: no arrow.
    const chart = prices(page).locator('.chart');
    await chart.scrollIntoViewIfNeeded();
    await expect.poll(async () => (await areas(chart, colors.buy)).length).toBe(1);
    const [buy] = await areas(chart, colors.buy), [sell, ...more] = await areas(chart, colors.sell);
    expect(more).toEqual([]);
    expect(buy!.x).toBeLessThan(sell!.x);
    for (const [mark, event, opening] of [[buy!, oracle.events[0]!, day + '3:00Z'], [sell!, oracle.events[1]!, day + '4:00Z']] as const) {
      await page.mouse.move(mark.x, mark.y); await page.mouse.click(mark.x, mark.y);
      await expect(prices(page).getByText(`Filled at the ${opening} opening.`)).toBeVisible();
      checkExecution(await inspected(page, 'Selected execution'), event, 'INVENTA');
      expect((await inspected(page, 'Selected observation'))['Bar label (UTC)']).toBe(opening);
    }
    await page.mouse.move(0, 0);
    const seen = await walk(prices(page), 'Selected observation', 'observation');
    expect(seen.map(r => [r['Bar label (UTC)'], r['Modeled availability (UTC)'], r.Phase, r['Accepted target']])).toEqual([
      [day + '0:00Z', day + '1:00Z', 'Warm-up', 'No new target'], [day + '1:00Z', day + '2:00Z', 'Evaluation', '1.00000000'],
      [day + '2:00Z', day + '3:00Z', 'Evaluation', '0.00000000'], [day + '3:00Z', day + '4:00Z', 'Evaluation', '0.00000000'],
      [day + '4:00Z', day + '5:00Z', 'Evaluation', '0.00000000']]);
    // Keyboard only, from the sale that the mouse selected last.
    await expect(prices(page).getByRole('button', { name: 'Next execution' })).toBeDisabled();
    await prices(page).getByRole('button', { name: 'Previous execution' }).focus();
    await page.keyboard.press('Enter');
    await expect(prices(page).getByText(`Filled at the ${day}3:00Z opening.`)).toBeVisible();
    await page.screenshot({ path: info.outputPath('intraday-page.png'), fullPage: true });
    const summary = block(page, 'Intraday performance');
    await expect(summary.getByText('99.00000000', { exact: true })).toBeVisible();
    await expect(summary.getByText('-1.00000000', { exact: true })).toBeVisible();

    // RSI of one change: 100 after the only gain, then 0. Its pane has thresholds.
    await press(page, 'Acknowledge and clear run');
    await expect(page.getByText('Run status: idle')).toBeVisible();
    await editor(page).getByLabel('Reference strategy').selectOption('rsi');
    await editor(page).getByLabel('Period', { exact: true }).fill('1');
    await apply(page); await run(page);
    await expect(prices(page).getByText(/5 admitted minutes/)).toBeVisible();
    const index = await walk(prices(page), 'Selected observation', 'observation');
    expect(index[0]!.RSI).toBe('Not ready');
    index.slice(1).forEach((r, i) => near(r.RSI!, [100, 0, 0, 0][i]!));
    expect(await prices(page).locator('.chart table tr').count()).toBeGreaterThan(2);
    expect(traffic.violations).toEqual([]);
    expect(await page.evaluate(() => [localStorage.length, sessionStorage.length, document.cookie])).toEqual([0, 0, '']);
  });
});

test('release and trading-session clocks stay separate across midnight', async ({ page }, info) => {
  await withMinute('b', async ({ origin, oracle }) => {
    const traffic = await open(page, origin);
    await run(page);
    const box = equity(page), clock = box.getByLabel('Valuation view');
    for (const [value, key, count] of [['equity', 'equity', '7 evaluation releases'], ['sessions', 'sessions', '3 trading sessions'], ['equity', 'equity', '7 evaluation releases']] as const) {
      await clock.selectOption(value);
      await expect(box.getByText(new RegExp(count))).toBeVisible();
      const seen = await walk(box, 'Selected valuation', 'valuation');
      expect(seen.map(r => [r.Evaluation, r['Release sequence'], r['Trading session'], r['Bar label (UTC)'], r['Modeled availability (UTC)'], r.Equity, r.Cash, r.Change, r['Loss from peak']]))
        .toEqual(oracle[key].map(p => [String(p.evaluation), String(p.sequence), p.day, p.label, p.available_at, p.equity, p.cash, p.change, p.loss]));
      seen.forEach((r, i) => expect(Math.abs(share(r.Drawdown!) + oracle[key][i]!.fraction)).toBeLessThan(1e-12));
      await expect(box.getByText(value === 'equity' ? '32.00000000' : '11.00000000', { exact: true }).first()).toBeVisible();
      await box.screenshot({ path: info.outputPath(`performance-${value}.png`) });
    }
    await clock.selectOption('sessions');
    await expect(box.getByText(/3 trading sessions/)).toBeVisible();
    const ends = await walk(box, 'Selected valuation', 'valuation');
    expect(ends.map(r => [r['Trading session'], r.Equity, r['Evaluations in session']])).toEqual([
      ['2024-01-02', '110.00000000', '1–4 (4)'], ['2024-01-03', '99.00000000', '5–6 (2)'], ['2025-01-01', '121.00000000', '7–7 (1)']]);
    expect(ends[0]!['Modeled availability (UTC)']).toBe('2024-01-03T00:01:00Z');
    await prices(page).getByText('Gaps and session breaks').click();
    expect((await rows(prices(page).getByRole('table', { name: 'Gaps between observations' }))).map(r => r[2])).toEqual([
      '567 unscheduled minutes (break)', '1 unscheduled minute (between sessions)', expect.stringMatching(/^\d+ unscheduled minutes \(between sessions\)$/)]);
    expect(traffic.violations).toEqual([]);
  });
});

test('competing instruments: ledgers, deferrals, indicators and holdings match the oracle', async ({ page }, info) => {
  await withMinute('c', async ({ origin, oracle }) => {
    const traffic = await open(page, origin);
    await editor(page).screenshot({ path: info.outputPath('strategy-configuration.png') });
    await run(page);
    const symbols = oracle.positions.map(p => p.series.symbol), panel = prices(page), book = ledgers(page);
    for (const [i, symbol] of symbols.entries()) {
      const slot = String(i + 1), bars = oracle.bars[slot]!, attempts = oracle.events.filter(e => e.slot === i + 1 && e.attempt);
      await panel.getByLabel('Completed-run instrument').selectOption(slot);
      await expect(panel.getByText(`${bars.length} admitted minutes, ${attempts.filter(e => e.disposition === 'fill').length} simulated fills, `
        + `${attempts.filter(e => e.disposition !== 'fill').length} cash deferrals.`)).toBeVisible();
      const seen = await walk(panel, 'Selected observation', 'observation');
      expect(seen.map(r => [r['Bar label (UTC)'], r['Release sequence'], r.Phase, r.Open, r.High, r.Low, r.Close, r.Volume, r['Accepted target']])).toEqual(
        bars.map(b => [b.bar.timestamp, String(b.index), b.warmup ? 'Warm-up' : 'Evaluation', b.bar.open, b.bar.high, b.bar.low, b.bar.close, b.bar.volume, b.decision ?? 'No new target']));
      seen.forEach((r, n) => { near(r['Fast sma']!, bars[n]!.fast); near(r['Slow sma']!, bars[n]!.slow); });
      for (const event of attempts) {
        await press(panel, 'Next execution');
        await expect(panel.getByText(`${event.disposition === 'fill' ? 'Filled' : 'Deferred: insufficient cash'} at the ${event.opens_at} opening.`)).toBeVisible();
        checkExecution(await inspected(page, 'Selected execution'), event, symbol);
        await expect(page.getByRole('group', { name: 'Selected execution' }).locator('.badge')).toHaveText(event.disposition === 'fill' ? 'Filled' : 'Deferred: insufficient cash');
      }
      if (i === 0) await page.getByRole('group', { name: 'Selected execution' }).screenshot({ path: info.outputPath('execution-inspector.png') });
      await panel.locator('.chart').scrollIntoViewIfNeeded(); await page.mouse.move(0, 0);
      await expect.poll(async () => [(await areas(panel.locator('.chart'), colors.buy)).length, (await areas(panel.locator('.chart'), colors.sell)).length]).toEqual([
        attempts.filter(e => e.disposition === 'fill' && e.attempt!.side === 'buy').length, attempts.filter(e => e.disposition === 'fill' && e.attempt!.side === 'sell').length]);
      if (i === 0) await panel.screenshot({ path: info.outputPath('candlesticks-executions.png') });
    }
    const choose = book.getByRole('combobox', { name: 'Ledger', exact: true });
    const fills = oracle.events.filter(e => e.disposition === 'fill');
    const fillTable = book.getByRole('table', { name: 'Simulated execution ledger' });
    await expect(fillTable).toBeVisible();
    expect((await rows(fillTable)).map(r => r.slice(0, 12))).toEqual(fills.map(({ attempt: a, ...e }) => [e.opens_at, e.day, symbols[e.slot - 1],
      a!.side === 'buy' ? 'Buy' : 'Sell', a!.quantity, a!.open, a!.price, a!.notional, a!.commission, a!.side === 'sell' ? a!.realized_pnl : '—', a!.cash_after, e.intent!.available_at]));
    await book.screenshot({ path: info.outputPath('execution-ledger.png') });
    for (const [kind, test] of [['deferred', (d: string) => d !== 'fill'], ['missing', (d: string) => d === 'missing'], ['insufficient_cash', (d: string) => d === 'insufficient_cash']] as const) {
      await choose.selectOption(kind);
      const wanted = oracle.events.filter(e => test(e.disposition));
      await expect(book.getByText(`Page 1 · ${wanted.length} rows in settlement order.`)).toBeVisible();
      expect(await rows(book.getByRole('table', { name: 'Openings without a fill' }))).toEqual(wanted.map(e => [e.opens_at, e.day,
        e.disposition === 'missing' ? 'Missing opening' : 'Deferred: insufficient cash', symbols[e.slot - 1], e.intent?.target ?? '—', e.intent?.available_at ?? '—',
        e.attempt?.quantity ?? '—', e.attempt?.notional ?? '—', e.attempt?.commission ?? '—', e.attempt?.cash_after ?? '—']));
    }
    await choose.selectOption('decisions');
    const targets = book.getByRole('table', { name: 'Accepted targets' });
    await expect(targets).toBeVisible();
    expect((await rows(targets)).map(r => [r[3], r[4], r[5], r[6], r[7]])).toEqual(oracle.decisions.map(d => [d.label, d.available_at, symbols[d.slot - 1], 'Decision, not a trade', d.target]));
    const final = block(page, 'Final holdings');
    expect((await rows(final.getByRole('table'))).map(r => [r[1], r[2], r[3], r[4], r[5], r[7], r[8], r[10]])).toEqual(oracle.positions.map(p => [p.shares, p.remaining_basis,
      p.mark!.price, p.mark!.label, p.mark!.stale ? 'Stale' : 'Fresh', p.realized_pnl, p.unrealized_pnl, p.unresolved?.target ?? '—']));
    await final.screenshot({ path: info.outputPath('final-holdings.png') });
    await expect(block(page, 'Reproducibility').getByText(oracle.run_sha256)).toBeVisible();
    await page.setViewportSize({ width: 390, height: 844 });
    expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(390);
    await panel.scrollIntoViewIfNeeded(); await settle(page);
    await panel.screenshot({ path: info.outputPath('narrow-layout.png') });
    expect(traffic.violations).toEqual([]);
  });
});

test('settings are a draft until Ada accepts them, and an oversized range cannot be submitted', async ({ page }) => {
  await withMinute('over', async ({ origin }) => {
    const traffic = await open(page, origin), form = editor(page), run = runButton(page);
    await expect(form.getByText('4097', { exact: true })).toBeVisible();
    await expect(run).toBeDisabled();
    await form.getByLabel('Replay end (inclusive) (UTC)').fill('2024-01-05T17:03');
    await expect(form.getByText('Unapplied edits.')).toBeVisible();
    await apply(page);
    await expect(form.getByText('4096', { exact: true })).toBeVisible();
    await expect(form.getByText('8192', { exact: true })).toBeVisible();
    await expect(run).toBeEnabled();
    const applied = await form.locator('dl').nth(1).innerText();
    // Refused locally, by Ada, and by a transport failure: nothing is replaced.
    await form.getByLabel('Starting capital').fill('5');
    await expect(run).toBeDisabled();
    await press(form, 'Apply settings');
    await expect(form.getByText(/The previously applied settings are unchanged/)).toBeVisible();
    await form.getByLabel('Starting capital').fill('5000.00000000');
    await form.getByLabel('Replay start (warm-up begins) (UTC)').fill('2024-01-02T18:00');
    await form.getByLabel('Evaluation start (financial periods begin) (UTC)').fill('2024-01-02T18:00');
    await press(form, 'Apply settings');
    await expect(form.getByText('Ada rejected the settings or page selection.')).toBeVisible();
    expect(await form.locator('dl').nth(1).innerText()).toBe(applied);
    await expect(run).toBeDisabled();
    await form.getByLabel('Replay start (warm-up begins) (UTC)').fill('2024-01-02T00:00');
    await form.getByLabel('Evaluation start (financial periods begin) (UTC)').fill('2024-01-02T00:01');
    // An edit made while Ada is answering keeps the answer from being applied.
    const late = await hold(page, /research\/apply$/);
    await press(form, 'Apply settings'); await late.received;
    await form.getByLabel('Starting capital').fill('6000.00000000');
    await late.deliver(); await settle(page);
    await expect(form.getByText('Unapplied edits.')).toBeVisible();
    expect(await form.locator('dl').nth(1).innerText()).toBe(applied);
    await apply(page);
    await expect(run).toBeEnabled();
    expect(traffic.posts.filter(p => p.path.includes('/runs'))).toEqual([]);
    expect(traffic.violations).toEqual([]);
  });
});

test('late, mixed and altered responses never replace the selected view', async ({ page }) => {
  await withMinute('c', async ({ origin, oracle }) => {
    await open(page, origin); await run(page);
    const panel = prices(page), box = equity(page), book = ledgers(page), instrument = panel.getByLabel('Completed-run instrument');
    await expect(panel.getByText(/admitted minutes/)).toBeVisible();
    await expect(box.getByText(/10 evaluation releases/)).toBeVisible();
    const label = async () => (await walk(panel, 'Selected observation', 'observation')).map(r => r.Close);
    const closes = (slot: number) => oracle.bars[slot]!.map(b => b.bar.close);
    // An older instrument answers after the newer one.
    const old = await hold(page, /result\/bars\?.*slot=2/);
    await instrument.selectOption('2'); await old.received;
    await instrument.selectOption('3');
    await expect(panel.getByText(`${closes(3).length} admitted minutes`, { exact: false })).toBeVisible();
    await old.deliver(); await settle(page);
    await expect(instrument).toHaveValue('3');
    expect(await label()).toEqual(closes(3));
    // The same for the valuation clock and the ledger.
    const sessions = await hold(page, /result\/sessions\?/);
    await box.getByLabel('Valuation view').selectOption('sessions'); await sessions.received;
    await box.getByLabel('Valuation view').selectOption('equity');
    await expect(box.getByText(/10 evaluation releases/)).toBeVisible();
    await sessions.deliver(); await settle(page);
    expect(await walk(box, 'Selected valuation', 'valuation')).toHaveLength(10);
    const missing = await hold(page, /disposition=missing/);
    await book.getByRole('combobox', { name: 'Ledger', exact: true }).selectOption('missing'); await missing.received;
    await book.getByRole('combobox', { name: 'Ledger', exact: true }).selectOption('decisions');
    await expect(book.getByRole('table', { name: 'Accepted targets' })).toBeVisible();
    await missing.deliver(); await settle(page);
    await expect(book.getByRole('table', { name: 'Openings without a fill' })).toHaveCount(0);
    // Defective pages show no rows at all.
    const first = (disposition: string) => (d: any) => d.rows.find((r: any) => r.disposition === disposition);
    const defects: [string, (d: any) => void][] = [
      ['another run', d => { d.run_id = d.run_id.slice(0, 33) + '2'; }], ['another content identity', d => { d.run_sha256 = '0'.repeat(64); }],
      ['execution at availability', d => { const e = first('fill')(d); e.opens_at = e.intent.available_at; e.intent.delay_seconds = 0; }],
      ['one minute late', d => { const e = first('fill')(d); e.opens_at = e.opens_at.replace(/\d:00Z$/, (s: string) => `${Number(s[0]) + 1}:00Z`); }],
      ['deferral as fill', d => { first('insufficient_cash')(d).disposition = 'fill'; }],
      ['reordered settlement', d => { d.rows.reverse(); }], ['shifted cursor', d => { d.after = 1; }]];
    for (const [name, change] of defects) {
      const kind = name.startsWith('deferral') ? 'insufficient_cash' : 'fill';
      await book.getByRole('combobox', { name: 'Ledger', exact: true }).selectOption('decisions');
      await expect(book.getByRole('table', { name: 'Accepted targets' })).toBeVisible();
      const bad = await hold(page, new RegExp(`disposition=${kind}`), body => { change(body); return body; });
      await book.getByRole('combobox', { name: 'Ledger', exact: true }).selectOption(kind); await bad.received; await bad.deliver();
      await expect(book.getByText(refused), name).toBeVisible();
      await expect(book.getByRole('table')).toHaveCount(0);
    }
    for (const [name, change] of [['missing valuation', (d: any) => { d.rows.splice(2, 1); }], ['session on another clock', (d: any) => { d.rows[3].sequence++; }]] as const) {
      await box.getByLabel('Valuation view').selectOption('sessions');
      await expect(box.getByText(/1 trading sessions/)).toBeVisible();
      const bad = await hold(page, /result\/equity\?/, body => { change(body); return body; });
      await press(page, 'Lock'); await unlock(page);
      await bad.received; await bad.deliver();
      await expect(box.getByText(refused), name).toBeVisible();
      await expect(box.getByRole('table')).toHaveCount(0);
      await press(box, 'Reload valuations');
      await expect(box.getByText(/10 evaluation releases/)).toBeVisible();
    }
    // A marker that disagrees with its execution is not explained.
    const swapped = await hold(page, /detail=1/, body => { body.rows[0].attempt.side = body.rows[0].attempt.side === 'buy' ? 'sell' : 'buy'; return body; });
    await press(panel, 'Next execution'); await swapped.received; await swapped.deliver();
    await expect(panel.getByText(refused)).toBeVisible();
    await expect(page.getByRole('group', { name: 'Selected execution' })).toBeEmpty();
  });
});

test('one execution selection is shared by markers, tables, inspectors and the keyboard', async ({ page }) => {
  await withMinute('a', async ({ origin, oracle }) => {
    const traffic = await open(page, origin);
    await run(page);
    const panel = prices(page), chart = panel.locator('.chart'), [bought, sold] = oracle.events as [OracleEvent, OracleEvent];
    const back = panel.getByRole('button', { name: 'Previous execution' }), next = panel.getByRole('button', { name: 'Next execution' });
    const chosen = async (event: OracleEvent) => {
      await expect(panel.getByText(`Filled at the ${event.opens_at} opening.`)).toBeVisible();
      checkExecution(await inspected(page, 'Selected execution'), event, 'INVENTA');
      expect((await inspected(page, 'Selected observation'))['Bar label (UTC)']).toBe(event.opens_at);
      await expect(back).toBeEnabled({ enabled: event === sold }); await expect(next).toBeEnabled({ enabled: event === bought });
    };
    const mark = async (color: string) => {
      await chart.scrollIntoViewIfNeeded();
      await expect.poll(async () => (await areas(chart, color)).length).toBe(1);
      const [spot] = await areas(chart, color);
      await page.mouse.move(spot!.x, spot!.y); await page.mouse.click(spot!.x, spot!.y);
    };
    await expect(next).toBeEnabled(); await expect(back).toBeDisabled();
    await mark(colors.buy); await chosen(bought);
    await next.click(); await chosen(sold);
    await back.click(); await chosen(bought);
    await mark(colors.sell); await chosen(sold);
    // Each button gives the keyboard focus to the other at an end.
    await back.focus(); await page.keyboard.press('Enter'); await chosen(bought);
    await expect(next).toBeFocused();
    await page.keyboard.press('Enter'); await chosen(sold);
    await expect(back).toBeFocused();
    await panel.getByText('Exact OHLCV and indicators table').click();
    await press(panel, `simulated buy at ${bought.opens_at}`); await chosen(bought);
    await next.press('Enter'); await chosen(sold);
    await press(panel, 'Previous observation');
    await press(panel, `Inspect simulated buy at ${bought.opens_at}`); await chosen(bought);
    await next.click(); await chosen(sold);
    // The latest choice wins over a delayed answer for an earlier one.
    const late = await hold(page, /after=0&detail=1/);
    await back.click(); await late.received;
    await expect(back).toBeDisabled(); await expect(next).toBeEnabled();
    await mark(colors.sell); await chosen(sold);
    await late.deliver(); await settle(page); await chosen(sold);
    // A refused answer keeps the position, so that the choice can be repeated.
    const bad = await hold(page, /after=0&detail=1/, body => { body.rows[0].attempt.commission = '0.00000001'; return body; });
    await back.click(); await bad.received; await bad.deliver();
    await expect(panel.getByText(refused)).toBeVisible();
    await expect(page.getByRole('group', { name: 'Selected execution' })).toBeEmpty();
    await next.click(); await chosen(sold);
    await back.click(); await chosen(bought);
    await press(page, 'Lock'); await unlock(page);
    await expect(next).toBeEnabled(); await expect(back).toBeDisabled();
    await expect(page.getByRole('group', { name: 'Selected execution' })).toBeEmpty();
    await next.click(); await chosen(bought);
    await press(page, 'Acknowledge and clear run');
    await expect(panel).toHaveCount(0);
    expect(traffic.violations).toEqual([]);
  });
});

test('incomplete or contradictory pages publish no chart, marker, table or inspector', async ({ page }) => {
  await withMinute('a', async ({ origin }) => {
    await open(page, origin); await run(page);
    const panel = prices(page), box = equity(page), book = ledgers(page);
    await expect(panel.getByText(/5 admitted minutes/)).toBeVisible();
    const bars: [string, (rows: any[]) => void][] = [['buy candle missing', r => { r.splice(3, 1); }], ['marker moved to 14:32', r => { r[2].event = r[3].event; r[3].event = null; }],
      ['marker repeated', r => { r[4].event = r[3].event; }], ['reading before it is ready', r => { r[0].slow = r[1].slow; }], ['reading missing', r => { r[2].fast = null; }]];
    for (const [name, change] of bars) {
      const bad = await hold(page, /result\/bars\?/, body => { change(body.rows); return body; });
      await press(panel, 'Reload prices'); await bad.received; await bad.deliver();
      await expect(panel.getByText(refused), name).toBeVisible();
      for (const gone of [panel.locator('canvas'), panel.getByRole('table'), panel.getByRole('button', { name: /execution$/ })]) await expect(gone).toHaveCount(0);
      await expect(page.getByRole('group', { name: 'Selected observation' })).toBeEmpty();
      await press(panel, 'Reload prices');
      await expect(panel.getByText('5 admitted minutes, 2 simulated fills, 0 cash deferrals.')).toBeVisible();
    }
    for (const [name, change] of [['second fill missing', (r: any[]) => { r.pop(); }], ['both fills missing', (r: any[]) => { r.length = 0; }],
      ['purchase as a sale', (r: any[]) => { r[0].attempt.side = 'sell'; }], ['decision at its own opening', (r: any[]) => { r[0].intent.sequence = r[0].sequence; }],
      ['one tick of cash', (r: any[]) => { r[0].attempt.cash_after = '90.00000001'; }]] as const) {
      const bad = await hold(page, /disposition=fill/, body => { change(body.rows); return body; });
      await press(book, 'Reload ledger'); await bad.received; await bad.deliver();
      await expect(book.getByText(refused), name).toBeVisible();
      await expect(book.getByRole('table')).toHaveCount(0);
      await press(book, 'Reload ledger');
      await expect(book.getByText('Page 1 · 2 rows in settlement order.')).toBeVisible();
    }
    const lost = await hold(page, /result\/sessions\?/, body => { body.rows[0].first_evaluation = 2; body.rows[0].count--; return body; });
    await box.getByLabel('Valuation view').selectOption('sessions'); await lost.received; await lost.deliver();
    await expect(box.getByText(refused)).toBeVisible();
    await expect(box.locator('canvas')).toHaveCount(0); await expect(box.getByRole('table')).toHaveCount(0);
  });
});

test('sparse and absent instruments page completely, and page boundaries are checked', async ({ page }) => {
  await withMinute('long', async ({ origin, oracle }) => {
    const traffic = await open(page, origin); await run(page);
    const panel = prices(page), box = equity(page), book = ledgers(page), views = box.getByLabel('Valuation view');
    for (const [i, bars] of Object.values(oracle.bars).entries()) {
      await panel.getByLabel('Completed-run instrument').selectOption(String(i + 1));
      await expect(panel.getByText(bars.length ? `${bars.length} admitted minutes` : 'No admitted observations for this instrument.')).toBeVisible();
    }
    for (const [view, noun, rows] of [['equity', 'evaluation releases', oracle.equity], ['sessions', 'trading sessions', oracle.sessions]] as const) {
      await views.selectOption(view);
      await expect(box.getByText(`${rows.length} ${noun}`)).toBeVisible();
      expect((await walk(box, 'Selected valuation', 'valuation')).map(r => [r['Trading session'], r['Modeled availability (UTC)'], r.Equity]))
        .toEqual(rows.map(p => [p.day, p.available_at, p.equity]));
      const change = (p: any) => { if (view === 'sessions') { p.first_evaluation++; p.count--; } else p.change = '0.00000001'; };
      const bad = await hold(page, new RegExp(`result/${view}\\?.*after=192`), body => { change(body.rows[0]); return body; });
      await press(box, 'Reload valuations'); await bad.received; await bad.deliver();
      await expect(box.getByText(refused)).toBeVisible();
      await expect(box.locator('canvas')).toHaveCount(0);
      await press(box, 'Reload valuations');
      await expect(box.getByText(`${rows.length} ${noun}`)).toBeVisible();
    }
    // Every ledger is read to its end, for all instruments and for each.
    const choose = book.getByRole('combobox', { name: 'Ledger', exact: true }), more = book.getByRole('button', { name: 'Next ledger page' });
    for (const kind of ['fill', 'missing', 'insufficient_cash', 'deferred']) for (const slot of [0, 1, 2, 3]) {
      await choose.selectOption(kind); await book.getByLabel('Ledger instrument').selectOption(String(slot));
      const wanted = oracle.events.filter(e => (!slot || e.slot === slot) && (e.disposition === kind || kind === 'deferred' && e.disposition !== 'fill')).length;
      for (let n = 1, seen = 0; ; n++) {
        const count = Math.min(48, wanted - seen); seen += count;
        await expect(book.getByText(count ? `Page ${n} · ${count} rows in settlement order.` : 'No matching rows.')).toBeVisible();
        if (seen === wanted) { await expect(more).toBeDisabled(); break; }
        await more.click();
      }
    }
    expect(traffic.violations).toEqual([]);
  });
});

for (const first of ['ledger', 'detail']) test(`overlap: conflicting cash with ${first} first`, async ({ page }) => {
  await withMinute('a', async ({ origin, oracle }) => {
    await open(page, origin);
    const panel = prices(page), book = ledgers(page), inspector = page.getByRole('group', { name: 'Selected execution' });
    // Keep Chromium interception active while the two one-shot routes overlap.
    await page.route('**/*', route => route.continue());
    const ledger = first === 'detail' ? await hold(page, /disposition=fill/) : null;
    await run(page);
    if (ledger) await ledger.received; else await expect(book.getByRole('table')).toBeVisible();
    const bad = await hold(page, /detail=1/, d => {
      Object.assign(d.rows[0].attempt, { cash_before: '101.00000000', cash_after: '91.00000000' }); return d;
    });
    await press(panel, 'Next execution'); await bad.received; await bad.deliver();
    if (ledger) {
      await expect(panel.getByText('Checking execution against ledger…')).toBeVisible();
      await expect(inspector).toBeEmpty(); await ledger.deliver();
    }
    await expect(panel.getByText(refused)).toBeVisible(); await expect(inspector).toBeEmpty();
    await expect(book.getByRole('table')).toContainText('90.00000000');
    await press(panel, 'Next execution'); await press(panel, 'Previous execution');
    await expect(inspector).toContainText('90.00000000');
    checkExecution(await inspected(page, 'Selected execution'), oracle.events[0]!, 'INVENTA');
  });
});

test('overlap: a deferral cannot originate in a break', async ({ page }) => {
  await withMinute('c', async ({ origin, oracle }) => {
    await open(page, origin); await run(page);
    const panel = prices(page), event = oracle.events[9]!;
    expect(event.intent?.delay_seconds).toBe(60);
    const bad = await hold(page, /after=9&detail=1/, d => {
      Object.assign(d.rows[0].intent, { label: '2024-01-02T14:59:00Z', available_at: '2024-01-02T15:00:00Z', delay_seconds: 120 }); return d;
    });
    await panel.getByText('Exact OHLCV and indicators table').click();
    const choose = () => press(panel, `deferred buy at ${event.opens_at}`);
    await choose(); await bad.received; await bad.deliver();
    await expect(panel.getByText(refused)).toBeVisible();
    await choose(); await expect(panel.getByText(`Deferred: insufficient cash at the ${event.opens_at} opening.`)).toBeVisible();
    checkExecution(await inspected(page, 'Selected execution'), event, 'AAA');
  });
});

for (const first of ['price', 'ledger']) test(`overlap: accepted targets with ${first} first`, async ({ page }) => {
  await withMinute('a', async ({ origin }) => {
    await open(page, origin);
    await page.route('**/*', route => route.continue());
    const bars = first === 'ledger' ? await hold(page, /result\/bars\?/) : null;
    await run(page);
    const book = ledgers(page), panel = prices(page);
    if (bars) await bars.received; else await expect(panel.getByText(/5 admitted minutes/)).toBeVisible();
    const bad = await hold(page, /result\/decisions\?/, d => { d.rows[0].target = '0.00000000'; return d; });
    await book.getByRole('combobox', { name: 'Ledger', exact: true }).selectOption('decisions');
    await bad.received; await bad.deliver();
    if (bars) { await expect(book.getByRole('table', { name: 'Accepted targets' })).toBeVisible(); await bars.deliver(); }
    await expect(book.getByText(refused)).toBeVisible(); await expect(book.getByRole('table')).toHaveCount(0);
    await expect(panel.getByText(/5 admitted minutes/)).toBeVisible();
    await press(book, 'Reload ledger'); await expect(book.getByRole('table')).toContainText('1.00000000');
  });
});


test('the epoch minute keeps its empty slot and valuations keep their seconds', async ({ page }) => {
  await withMinute('epoch', async ({ origin }) => {
    const traffic = await open(page, origin); await run(page);
    await expect(prices(page).getByText('1 gap between observations, each drawn as one empty slot. No price is filled in.')).toBeVisible();
    // Four candles and one empty slot share the plot. The crosshair selects no
    // observation in the slot, so the one selected before it stays.
    const chart = prices(page).locator('.chart');
    await chart.scrollIntoViewIfNeeded();
    await expect(prices(page).getByText('1969-12-31 23:59 — 1970-01-01 00:03 UTC')).toBeVisible();
    const plot = (await chart.locator('canvas').first().boundingBox())!, minutes = ['1969-12-31T23:59', '1969-12-31T23:59', '1970-01-01T00:01', '1970-01-01T00:02', '1970-01-01T00:03'];
    for (const [i, minute] of minutes.entries()) {
      await page.mouse.move(plot.x + plot.width * (i + 0.5) / minutes.length, plot.y + plot.height / 2); await settle(page);
      expect((await inspected(page, 'Selected observation'))['Bar label (UTC)'], `slot ${i}`).toBe(`${minute}:00Z`);
    }
    expect((await inspected(page, 'Selected valuation'))['Modeled availability (UTC)']).toBe('1970-01-01T00:00:01Z');
    expect(traffic.violations).toEqual([]);
  });
});

test('lost submission, lock, expiry, reload and restart keep one native run and clear the page', async ({ page }) => {
  await withMinute('c', async ({ origin, release, restart }) => {
    const traffic = await open(page, origin), submissions = () => traffic.posts.filter(p => p.path.includes('/runs')).length;
    // Ada admits the run, but its answer never arrives.
    await page.route(/research\/runs\?/, async route => { await route.fetch(); await route.abort(); }, { times: 1 });
    await run(page);
    await expect(page.getByText(/Refresh run status to reconcile/)).toBeVisible();
    await expect(runButton(page)).toBeDisabled();
    await press(page, 'Refresh run status');
    await expect(page.getByText('Run status: capturing')).toBeVisible();
    const headers = { Authorization: `Bearer ${token}`, Origin: origin, 'Content-Type': 'application/json' };
    const status = await (await fetch(origin + api + 'status', { headers })).json() as { instance: string; run_id: string };
    const settings = (await (await fetch(origin + api + 'configuration', { headers })).json() as { settings: unknown }).settings;
    for (const revision of [0, 1]) expect((await fetch(`${origin}${api}runs?idle=${status.instance}-${revision}`, { method: 'POST', headers, body: JSON.stringify(settings) })).status).toBe(409);
    // An expired answer of the locked session must not lock the next one.
    const stale = await hold(page, /research\/status$/, undefined, { status: 401, contentType: 'application/json', body: '{}' });
    await press(page, 'Refresh run status'); await stale.received;
    await press(page, 'Lock');
    await expect(editor(page)).toHaveCount(0);
    await unlock(page); await stale.deliver(); await settle(page);
    await expect(editor(page)).toBeVisible();
    release();
    await expect(prices(page).getByText(/admitted minutes/)).toBeVisible();
    await page.reload();
    await expect(page.getByLabel('Research token')).toBeVisible();
    await expect(page.locator('#workspace')).toBeEmpty();
    await unlock(page);
    await expect(prices(page).getByText(/admitted minutes/)).toBeVisible();
    expect(submissions()).toBe(1);
    // A current 401 clears everything.
    const expired = await hold(page, /result\/bars\?/, undefined, { status: 401, contentType: 'application/json', body: '{}' });
    await prices(page).getByLabel('Completed-run instrument').selectOption('2'); await expired.received; await expired.deliver();
    await expect(page.locator('#workspace')).toBeEmpty();
    await expect(page.getByLabel('Research token')).toBeVisible();
    await unlock(page);
    await expect(prices(page).getByText(/admitted minutes/)).toBeVisible();
    // A restarted server has no run, and the page does not submit it again.
    await restart();
    await press(page, 'Refresh run status');
    await expect(page.getByText(/Status unavailable/)).toBeVisible();
    await expect(runButton(page)).toBeDisabled();
    await press(page, 'Lock'); await unlock(page);
    await expect(page.getByText('Run status: idle')).toBeVisible();
    expect(submissions()).toBe(1);
    await run(page);
    await expect(prices(page).getByText(/admitted minutes/)).toBeVisible();
    await press(page, 'Acknowledge and clear run');
    await expect(page.getByText('Run status: idle')).toBeVisible();
    await expect(prices(page)).toHaveCount(0);
    expect(submissions()).toBe(2);
    expect(traffic.violations).toEqual([]);
  }, true);
});

test('overlap: filtered counts survive price changes and superseded requests', async ({ page }) => {
  await withMinute('c', async ({ origin }) => {
    await open(page, origin); await run(page);
    const panel = prices(page), book = ledgers(page), instrument = panel.getByLabel('Completed-run instrument');
    const kind = book.getByRole('combobox', { name: 'Ledger', exact: true });
    await expect(panel.getByText(/12 admitted minutes/)).toBeVisible();
    await book.getByLabel('Ledger instrument').selectOption('1');
    await expect(book.getByText(/Page 1 · 3 rows/)).toBeVisible();
    for (const choice of ['decisions', 'fill']) {
      const bad = await hold(page, choice === 'decisions' ? /result\/decisions\?/ : /disposition=fill/, d => ({ ...d, rows: [] }));
      await kind.selectOption(choice); await bad.received; await bad.deliver();
      await expect(book.getByText(refused)).toBeVisible(); await expect(book.getByText('No matching rows.')).toHaveCount(0);
      await press(book, 'Reload ledger'); await expect(book.getByText(`Page 1 · ${choice === 'decisions' ? 10 : 3} rows`)).toBeVisible();
      await instrument.selectOption(choice === 'decisions' ? '2' : '1');
      await expect(panel.getByText(choice === 'decisions' ? /10 admitted minutes/ : /12 admitted minutes/)).toBeVisible();
    }
    const stale = await hold(page, /disposition=fill/, d => ({ ...d, rows: [] }));
    await press(book, 'Reload ledger'); await stale.received; await kind.selectOption('missing');
    await expect(book.getByText('No matching rows.')).toBeVisible(); await stale.deliver(); await settle(page);
    await expect(book.getByText('No matching rows.')).toBeVisible();
  });
});

for (const name of ['funded', 'long'] as const) test(`continuity: ${name} fills across cursors`, async ({ page }) => {
  await withMinute(name, async ({ origin, oracle }) => {
    await open(page, origin); await run(page);
    const book = ledgers(page), fills = oracle.events.filter(e => e.disposition === 'fill');
    const at = (n: number) => expect(book.getByText(`Page ${n} · ${Math.min(48, fills.length - 48 * (n - 1))} rows`)).toBeVisible();
    await at(1);
    const bad = await hold(page, /disposition=fill/, d => {
      const e = d.rows[0];
      if (name === 'funded') Object.assign(e.attempt, { basis_before: '31.05201350', released_basis: '31.05201350', realized_pnl: '1.89180135' });
      else { e.opens_at = e.opens_at.replace('23:59', '23:58'); e.intent.delay_seconds -= 60; }
      return d;
    });
    await press(book, 'Next ledger page'); await bad.received; await bad.deliver();
    await expect(book.getByText(refused)).toBeVisible(); await expect(book.getByRole('table')).toHaveCount(0);
    await press(book, 'Reload ledger'); await at(2); await press(book, 'Previous ledger page'); await at(1);
    for (let n = 2; n <= Math.ceil(fills.length / 48); n++) { await press(book, 'Next ledger page'); await at(n); }
    await expect(book.getByRole('button', { name: 'Next ledger page' })).toBeDisabled();
    await book.getByLabel('Ledger instrument').selectOption('2'); await expect(book.getByText(/Page 1 ·/)).toBeVisible();
  });
});

test('exact: odd raw half tick is refused', async ({ page }) => {
  await withMinute('half', async ({ origin }) => {
    await open(page, origin); await run(page);
    const bad = await hold(page, /detail=1/, d => { d.rows[0].attempt.slippage = '0.00005001'; return d; });
    await press(prices(page), 'Next execution'); await bad.received; await bad.deliver();
    await expect(prices(page).getByText(refused)).toBeVisible();
  });
});

test('exact: later equal trough is refused', async ({ page }) => {
  await withMinute('a', async ({ origin }) => {
    await open(page, origin);
    const bad = await hold(page, /result\/summary\?/, d => {
      Object.assign(d.report.performance.releases.maximum_drawdown.trough, { evaluation: 4, sequence: 5, label: day + '4:00Z', at: day + '5:00Z' }); return d;
    });
    await run(page); await bad.received; await bad.deliver();
    await expect(equity(page).getByText(refused)).toBeVisible(); await expect(equity(page).locator('canvas')).toHaveCount(0);
  });
});

test('the largest run pages completely and keeps its indicators', async ({ page }) => {
  await withMinute('max', async ({ origin }) => {
    await open(page, origin);
    const start = Date.now(); await run(page);
    await expect(equity(page).getByText(/4032 evaluation releases/)).toBeVisible({ timeout: 30_000 });
    await expect(prices(page).getByText(/4096 admitted minutes/)).toBeVisible({ timeout: 30_000 });
    await expect(prices(page).locator('canvas').first()).toBeVisible();
    const elapsed = Date.now() - start;
    const sizes = await page.evaluate(() => (performance.getEntriesByType('resource') as PerformanceResourceTiming[])
      .filter(r => r.name.includes('/research/result/')).map(r => ({ path: new URL(r.name).pathname.split('/').at(-1), bytes: r.decodedBodySize })));
    expect(sizes.filter(r => r.path === 'bars')).toHaveLength(16);
    expect(sizes.filter(r => r.path === 'equity')).toHaveLength(21);
    console.log(`Maximum minute browser run: ${elapsed} ms from confirmation to visible results; ${sizes.length} result responses, ${sizes.reduce((n, r) => n + r.bytes, 0)} bytes.`);
    const seen = await walk(prices(page), 'Selected observation', 'observation');
    expect(seen).toHaveLength(4096);
    // A period-50 average over a 40-minute cycle, checked at both page edges.
    const closes = seen.map(r => Number(r.Close));
    for (const at of [48, 49, 255, 256, 257, 1024, 4095]) near(seen[at]!['Slow sma']!, at < 49 ? null : closes.slice(at - 49, at + 1).reduce((a, b) => a + b) / 50);
  });
});
