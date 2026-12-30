// SPDX-License-Identifier: Apache-2.0
// Benchmark comparisons in the embedded terminal, against the independent oracle.
import { expect, test, type Locator, type Page } from '@playwright/test';
import { apply, choose, comparison, editor, equity, hold, inspected, open, press, prices, rows, run, runButton, settle, unlock, withMinute } from './research-minute-page.ts';

const refused = 'The page could not be validated. No unverified rows are displayed.';
const half = { mode: 'fixed_shares', series: 1, shares: '0.50000000' };
const clock = (page: Page) => comparison(page).getByLabel('Comparison clock');
const paired = (page: Page, text: string | RegExp) => expect(comparison(page).getByText(text)).toBeVisible();
// A percentage or scientific value of the page as a plain fraction.
const value = (text: string) => text === 'Unavailable' ? null : Number(text.replace('%', '')) / (text.endsWith('%') ? 100 : 1);
function near(shown: string, wanted: number | null) {
  const found = value(shown);
  if (wanted === null) expect(found).toBeNull();
  else expect(Math.abs(found! - wanted)).toBeLessThanOrEqual(Math.max(Math.abs(wanted), 1e-9) * 1e-9);
}
const table = async (scope: Locator, name: string) => Object.fromEntries((await rows(scope.getByRole('table', { name, exact: true }))).map(r => [r[0]!, r.slice(1)]));
// Pixels of one exact color: proof that a line is drawn, or is not.
const painted = (chart: Locator, color: string) => chart.locator('canvas').first().evaluate((node, hex) => {
  const canvas = node as HTMLCanvasElement, data = canvas.getContext('2d')!.getImageData(0, 0, canvas.width, canvas.height).data;
  const [r, g, b] = [1, 3, 5].map(i => parseInt(hex.slice(i, i + 2), 16));
  let n = 0;
  for (let i = 0; i < data.length; i += 4) if (data[i] === r && data[i + 1] === g && data[i + 2] === b) n++;
  return n;
}, color);
async function runHalf(page: Page, origin: string) {
  const traffic = await open(page, origin);
  await choose(page, 'fixed_shares', '1', ['Benchmark shares', '0.50000000']);
  await apply(page); await run(page);
  await paired(page, '7 paired evaluation releases. Every relative value is defined.');
  return traffic;
}
// Every state of the inspector, from the first observation, read in one turn.
const observations = (box: Locator) => box.evaluate(node => {
  const find = (text: string) => Array.from(node.querySelectorAll('button')).find(b => b.textContent === text)!;
  const next = find('Next paired observation'), back = find('Previous paired observation');
  const read = () => Object.fromEntries([
    ...Array.from(node.querySelectorAll('[aria-label="Selected paired observation"] dl > div'), c => [c.querySelector('dt')!.textContent!, [c.querySelector('dd')!.textContent!]] as const),
    ...Array.from(node.querySelectorAll('[aria-label="Selected values"] tbody tr'), r => { const [k, ...v] = Array.from((r as HTMLTableRowElement).cells, c => c.textContent!); return [k!, v] as const; })]) as Record<string, string[]>;
  while (!back.disabled) back.click();
  const all = [read()];
  while (!next.disabled) { next.click(); all.push(read()); }
  return all;
});

test('both clocks show the exact comparison', async ({ page }, info) => {
  await withMinute('b', async ({ origin, oracle }) => {
    const traffic = await open(page, origin), box = comparison(page), want = oracle.comparison;
    await choose(page, 'fixed_shares', '1', ['Benchmark shares', '0.50000000']);
    await expect(runButton(page)).toBeDisabled();
    await apply(page);
    await editor(page).screenshot({ path: info.outputPath('benchmark-configuration.png') });
    let asked = '';
    page.once('dialog', dialog => { asked = dialog.message(); void dialog.accept(); });
    await runButton(page).click();
    await paired(page, '7 paired evaluation releases. Every relative value is defined.');
    expect(asked).toContain('Benchmark: Buy and hold — fixed shares: 0.50000000 shares of A ');
    expect(traffic.posts.at(-1)!.body).toMatchObject({ benchmark: half });
    const both = await table(box, 'Strategy and benchmark'), cards = page.getByRole('group', { name: 'Differences' });
    expect(both['Ending equity']).toEqual(['121.00000000', '110.50000000']);
    expect(both['Final cash']).toEqual([oracle.account.final_cash, want.account.final_cash]);
    expect(both['Maximum drawdown, releases']).toEqual(['26.6667%', '14.5455%']);
    for (const text of ['+10.50000000 USD', '+10.5000 percentage points', '+9.5023%', '1.0950']) await expect(cards).toContainText(text);
    for (const [key, noun, points] of [['releases', '7 paired evaluation releases', oracle.equity], ['sessions', '3 paired trading sessions', oracle.sessions]] as const) {
      await clock(page).selectOption(key); await paired(page, new RegExp(noun));
      const seen = await observations(box), view = want[key].rows;
      expect(seen.map(r => [r.Evaluation![0], r['Release sequence']![0], r['Trading session']![0], r['Bar label (UTC)']![0], r['Modeled availability (UTC)']![0], ...r.Equity!]))
        .toEqual(points.map((p, i) => [String(p.evaluation), String(p.sequence), p.day, p.label, p.available_at, p.equity, view[i]!.benchmark]));
      seen.forEach((r, i) => {
        const w = view[i]!;
        near(r['Normalized wealth']![0]!, w.strategy_wealth); near(r['Normalized wealth']![1]!, w.benchmark_wealth);
        near(r['Relative wealth']![0]!, w.relative_wealth); near(r['Cumulative relative return']![0]!, w.cumulative_return);
        near(r['Active period return']![0]!, w.active_return); near(r['Relative drawdown']![0]!, w.loss === null ? null : -w.loss);
      });
      const episode = await table(box, 'Maximum drawdown episodes');
      expect(episode['Relative wealth']![0]).toBe(key === 'releases' ? '14.1844%' : '5.0251%');
      expect(episode['Relative wealth']![3]).toContain('evaluation 7');
    }
    await box.screenshot({ path: info.outputPath('session-comparison.png') });
    const stats = await table(box, 'Relative statistics');
    expect(stats['Annualized tracking error']![0]).toBe('Not annualized');
    expect(stats['Wins / losses / ties']).toEqual(['3 / 2 / 2', '2 / 1 / 0']);
    expect(traffic.violations).toEqual([]);
  }, false, half);
});

test('charts share one inspection, and presentation changes request nothing', async ({ page }, info) => {
  await withMinute('b', async ({ origin }) => {
    const traffic = await runHalf(page, origin), box = comparison(page);
    await expect(prices(page).getByText(/7 admitted minutes/)).toBeVisible();
    await expect(equity(page).getByText(/7 evaluation releases/)).toBeVisible();
    const value = box.getByLabel('Strategy and benchmark equity'), loss = box.getByLabel('Strategy and benchmark drawdown'), relative = box.getByLabel('Relative performance');
    const asks: string[] = []; page.on('request', r => asks.push(r.url()));
    await expect.poll(() => painted(value, '#82d6ff')).toBeGreaterThan(100);
    await box.getByLabel('Show benchmark').uncheck();
    await expect.poll(() => painted(value, '#c9a0ff')).toBe(0);
    await box.getByLabel('Show benchmark').check(); await box.getByLabel('Show strategy').uncheck();
    await expect.poll(() => painted(value, '#c9a0ff')).toBeGreaterThan(50);
    await box.getByLabel('Show strategy').check(); await box.getByLabel('Equity scale').selectOption('normalized');
    for (const kind of ['cumulative_return', 'active_return', 'relative_drawdown', 'relative_wealth']) {
      await box.getByLabel('Relative presentation').selectOption(kind);
      await expect.poll(() => painted(relative, '#f0f4fa')).toBeGreaterThan(50);
      if (kind.startsWith('relative')) await relative.screenshot({ path: info.outputPath(`${kind.replace('_', '-')}.png`) });
    }
    await box.getByLabel('Equity scale').selectOption('usd'); await settle(page);
    await value.screenshot({ path: info.outputPath('strategy-benchmark-equity.png') });
    await loss.screenshot({ path: info.outputPath('absolute-drawdowns.png') });
    // The crosshair of any chart selects the observation for all of them.
    const chosen = async () => (await inspected(page, 'Selected paired observation')).Evaluation;
    for (const node of [value, loss, relative]) {
      await node.scrollIntoViewIfNeeded();
      const area = (await node.locator('canvas').first().boundingBox())!;
      await page.mouse.move(area.x + area.width * .3, area.y + area.height / 2);
      await expect.poll(chosen).toMatch(/^[1-3]$/);
      await page.mouse.move(area.x + area.width * .7, area.y + area.height / 2);
      await expect.poll(chosen).toMatch(/^[4-6]$/);
    }
    await page.mouse.move(0, 0);
    const before = Number(await chosen());
    await box.getByRole('button', { name: 'Next paired observation' }).focus(); await page.keyboard.press('Enter');
    await expect.poll(chosen).toBe(String(before + 1));
    await page.getByRole('group', { name: 'Selected paired observation' }).screenshot({ path: info.outputPath('paired-inspector.png') });
    await page.setViewportSize({ width: 390, height: 844 }); await settle(page);
    expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(390);
    await value.scrollIntoViewIfNeeded(); await settle(page);
    await page.screenshot({ path: info.outputPath('narrow-comparison.png') });
    expect(asks).toEqual([]); expect(traffic.violations).toEqual([]);
    expect(traffic.posts.filter(p => p.path.includes('/runs'))).toHaveLength(1);
  });
});

test('benchmark settings are a draft and never replace an instrument', async ({ page }) => {
  await withMinute('c', async ({ origin }) => {
    const traffic = await open(page, origin), form = editor(page), policy = form.getByLabel('Benchmark policy');
    await expect(policy).toHaveValue('none');
    await expect(form.getByText('Benchmark: No benchmark.')).toBeVisible();
    await choose(page, 'fixed_shares', '2', ['Benchmark shares', '2.00000000']); await apply(page);
    const applied = form.getByText(/^Benchmark: Buy and hold — fixed shares: 2.00000000 shares of AAA /);
    await expect(applied).toBeVisible(); await expect(runButton(page)).toBeEnabled();
    // Leaving out the chosen instrument needs an explicit decision.
    await form.getByRole('checkbox', { name: /^AAA / }).uncheck();
    await expect(form.getByText(/benchmark instrument is no longer included/)).toBeVisible();
    await expect(form.getByLabel('Benchmark instrument')).toHaveValue('');
    await press(form, 'Apply settings');
    await expect(form.getByText(/The previously applied settings are unchanged/)).toBeVisible();
    await expect(applied).toBeVisible(); await expect(runButton(page)).toBeDisabled();
    // Refused by the server and overtaken by a later edit: nothing is replaced.
    await form.getByLabel('Benchmark instrument').selectOption('3');
    const rejected = await hold(page, /research\/apply$/, undefined, { status: 400, contentType: 'application/json', body: '{}' });
    await press(form, 'Apply settings'); await rejected.received; await rejected.deliver();
    await expect(form.getByText('Ada rejected the settings or page selection.')).toBeVisible(); await expect(applied).toBeVisible();
    const late = await hold(page, /research\/apply$/);
    await press(form, 'Apply settings'); await late.received; await policy.selectOption('allocated_capital'); await late.deliver(); await settle(page);
    await expect(form.getByText('Unapplied edits.')).toBeVisible(); await expect(applied).toBeVisible(); await expect(runButton(page)).toBeDisabled();
    await form.getByLabel('Benchmark allocation (bps)').fill('3333');
    await expect(form.getByText('= 33.33% of starting capital')).toBeVisible();
    await form.getByLabel('Benchmark allocation (bps)').fill('10001'); await press(form, 'Apply settings');
    await expect(form.getByText(/The previously applied settings are unchanged/)).toBeVisible();
    await policy.selectOption('none'); await apply(page);
    await expect(form.getByText('Benchmark: No benchmark.')).toBeVisible();
    expect(traffic.posts.at(-1)!.body).not.toHaveProperty('benchmark');
    await run(page); await expect(page.getByText(/This run has no benchmark/)).toBeVisible();
    await expect(prices(page).getByText(/admitted minutes/)).toBeVisible();
    await expect(comparison(page)).toHaveCount(0);
    expect(traffic.violations).toEqual([]);
  });
});

test('a deferred purchase shows its decision, execution, costs and stale mark', async ({ page }, info) => {
  await withMinute('deferral', async ({ origin, oracle }) => {
    await open(page, origin); await choose(page, 'allocated_capital', '1', ['Benchmark allocation (bps)', '10000']); await apply(page); await run(page);
    await paired(page, /5 paired evaluation releases/);
    expect(await inspected(page, 'Benchmark execution')).toMatchObject({ Allocation: '10000 bps (100.00%) of starting capital', 'Selected quantity': '9.90000000', 'Decision close': '10.00000000',
      'Execution opening (UTC)': String(oracle.comparison.execution.acquisition!.opens_at), 'Historical opening price': '10.00000000', 'Executed quantity': '9.90000000', Notional: '99.00000000',
      Commission: '1.00000000', 'Cash deferrals': '1', 'Remaining cash': '0.00000000', 'Final shares': '9.90000000', 'Outstanding target': 'None' });
    const both = await table(comparison(page), 'Strategy and benchmark');
    expect([both['Ending equity']![1], both['Releases with a stale holding']![1]]).toEqual(['108.90000000', '1']);
    expect((await table(comparison(page), 'Effect of execution costs'))['Difference in costs']).toEqual([oracle.comparison.costs.difference]);
    await page.getByRole('group', { name: 'Benchmark execution' }).screenshot({ path: info.outputPath('benchmark-acquisition.png') });
  }, false, { mode: 'allocated_capital', series: 1, allocation_bps: 10_000 });
});

test('undefined ratios are gaps, never zero', async ({ page }) => {
  await withMinute('zero', async ({ origin }) => {
    await open(page, origin); await choose(page, 'allocated_capital', '1'); await apply(page); await run(page);
    await paired(page, '6 paired evaluation releases. 3 have an undefined relative value, shown as a gap.');
    const box = comparison(page);
    await box.getByText('Paired observation table').click();
    expect((await rows(box.getByRole('table', { name: 'Paired observations' }))).map(r => [r[7] === 'Unavailable', r[9] === 'Unavailable', r[10] === 'Unavailable'])).toEqual([
      [false, false, false], [false, false, false], [false, false, false], [true, false, true], [false, true, true], [false, false, true]]);
    expect((await table(box, 'Relative statistics'))['Mean active return']).toEqual(['Unavailable', 'Unavailable']);
    await expect(box).not.toContainText(/NaN|Infinity/);
  });
});

test('every purchase outcome has its own words', async ({ page }) => {
  await withMinute('prefix', async ({ origin }) => {
    await open(page, origin);
    for (const [policy, id, amount, words] of [['cash', undefined, undefined, 'Cash benchmark'], ['fixed_shares', '1', '1.00000000', 'No eligible evaluation bar'],
      ['fixed_shares', '2', '0.00000000', 'Zero quantity selected'], ['fixed_shares', '2', '4.00000000', 'Purchase pending'], ['fixed_shares', '2', '1.00000000', 'Simulated purchase completed']] as const) {
      await choose(page, policy, id, amount && ['Benchmark shares', amount]); await apply(page); await run(page);
      await expect(page.getByRole('group', { name: 'Benchmark execution' }).locator('.badge')).toHaveText(words);
      const shown = await inspected(page, 'Benchmark execution');
      expect('Executed quantity' in shown).toBe(words === 'Simulated purchase completed');
      expect(shown['Outstanding target']).toBe(words === 'Purchase pending' ? '4.00000000' : 'None');
      await press(page, 'Acknowledge and clear run'); await expect(page.getByText('Run status: idle')).toBeVisible();
      await expect(comparison(page)).toHaveCount(0);
    }
  });
});

test('late clocks and responses of retired runs never replace the comparison', async ({ page }) => {
  await withMinute('b', async ({ origin }) => {
    await runHalf(page, origin);
    const sessions = await hold(page, /comparison-sessions\?/);
    await clock(page).selectOption('sessions'); await sessions.received;
    await clock(page).selectOption('releases'); await paired(page, /7 paired/);
    await sessions.deliver(); await settle(page); await paired(page, /7 paired/);
    await clock(page).selectOption('sessions'); await paired(page, /3 paired trading sessions/);
    // Lock, then acknowledge, while the comparison is loading.
    for (const pattern of [/result\/comparison\?/, /comparison-releases\?/]) {
      await clock(page).selectOption('releases'); await paired(page, /7 paired/);
      const old = await hold(page, pattern);
      await press(comparison(page), 'Reload comparison'); await old.received;
      await press(page, 'Lock'); await expect(comparison(page)).toHaveCount(0); await unlock(page);
      await paired(page, /7 paired/); await old.deliver(); await settle(page); await paired(page, /7 paired/);
    }
    const retired = await hold(page, /result\/comparison\?/);
    await press(comparison(page), 'Reload comparison'); await retired.received;
    await press(page, 'Acknowledge and clear run'); await expect(page.getByText('Run status: idle')).toBeVisible();
    await expect(comparison(page)).toHaveCount(0);
    await choose(page, 'cash'); await apply(page); await run(page); await paired(page, /7 paired/);
    await retired.deliver(); await settle(page);
    await expect(page.getByRole('group', { name: 'Benchmark execution' }).locator('.badge')).toHaveText('Cash benchmark');
  });
});

test('failed, expired and restarted requests recover without a second run', async ({ page }) => {
  await withMinute('b', async ({ origin, restart }) => {
    const traffic = await runHalf(page, origin), box = comparison(page);
    const down = await hold(page, /comparison-sessions\?/, undefined, { status: 500, contentType: 'application/json', body: '{}' });
    await clock(page).selectOption('sessions'); await down.received; await down.deliver();
    await paired(page, 'Research service unavailable.');
    await expect(box.locator('canvas')).toHaveCount(0);
    await clock(page).selectOption('releases'); await paired(page, /7 paired/);
    await clock(page).selectOption('sessions'); await paired(page, /3 paired/);
    const expired = await hold(page, /result\/comparison\?/, undefined, { status: 401, contentType: 'application/json', body: '{}' });
    await press(box, 'Reload comparison'); await expired.received; await expired.deliver();
    await expect(page.locator('#workspace')).toBeEmpty();
    await unlock(page); await paired(page, /7 paired/);
    await page.reload(); await unlock(page); await paired(page, /7 paired/);
    expect(traffic.posts.filter(p => p.path.includes('/runs'))).toHaveLength(1);
    await restart(); await press(page, 'Lock'); await unlock(page);
    await expect(page.getByText('Run status: idle')).toBeVisible(); await expect(comparison(page)).toHaveCount(0);
  });
});

test('altered comparisons show nothing, and a reload recovers', async ({ page }) => {
  await withMinute('b', async ({ origin }) => {
    await runHalf(page, origin);
    const box = comparison(page), id = 'a'.repeat(64);
    const defects: [string, RegExp, (d: any) => void][] = [
      ['excess profit', /result\/comparison\?/, d => { d.comparison.relative.excess_profit = '10.50000001'; }],
      ['policy', /result\/comparison\?/, d => { d.comparison.policy.shares = '0.50000001'; }],
      ['benchmark identity', /result\/comparison\?/, d => { d.comparison.identity.benchmark_sha256 = id; }],
      ['tied opening', /result\/comparison\?/, d => { d.comparison.execution.acquisition.opens_at = '2024-01-02T14:31:00Z'; }],
      ['another run', /comparison-releases\?/, d => { d.run_id += '0'; }],
      ['another benchmark', /comparison-releases\?/, d => { d.comparison_sha256 = id; }],
      ['missing pair', /comparison-releases\?/, d => { d.rows.splice(2, 1); }],
      ['one tick', /comparison-releases\?/, d => { d.rows[3].benchmark.equity = '105.00000001'; }],
      ['active return', /comparison-releases\?/, d => { d.rows[3].active_return = '0.0E+00'; }]];
    for (const [name, pattern, change] of defects) {
      const bad = await hold(page, pattern, d => { change(d); return d; });
      await press(box, 'Reload comparison'); await bad.received; await bad.deliver();
      await expect(box.getByText(refused), name).toBeVisible();
      for (const gone of [box.locator('canvas'), box.getByRole('table'), page.getByRole('group', { name: 'Benchmark execution' })]) await expect(gone, name).toHaveCount(0);
      // The strategy result keeps its own evidence.
      await expect(equity(page).getByText(/7 evaluation releases/)).toBeVisible();
      await press(box, 'Reload comparison'); await paired(page, /7 paired/);
    }
  });
});

for (const first of ['comparison', 'valuations']) test(`the strategy side must repeat the valuations, ${first} first`, async ({ page }) => {
  await withMinute('b', async ({ origin }) => {
    await open(page, origin); await choose(page, 'cash'); await apply(page);
    await page.route('**/*', route => route.continue());
    // The altered last digit satisfies every relation within the comparison.
    const bad = await hold(page, /comparison-releases\?/, d => {
      const r = d.rows[2].strategy; r.period_return = r.period_return.replace(/\d(?=E)/, (n: string) => String((Number(n) + 1) % 10)); return d;
    });
    const values = await hold(page, /result\/equity\?/);
    await run(page); await bad.received; await values.received;
    if (first === 'comparison') { await bad.deliver(); await paired(page, /7 paired/); await values.deliver(); }
    else { await values.deliver(); await expect(equity(page).getByText(/7 evaluation releases/)).toBeVisible(); await bad.deliver(); }
    await expect(comparison(page).getByText(refused)).toBeVisible();
    await expect(equity(page).getByText(/7 evaluation releases/)).toBeVisible();
    await press(comparison(page), 'Reload comparison'); await paired(page, /7 paired/);
  });
});

test('paired page boundaries are checked, and a reload during paging recovers', async ({ page }) => {
  await withMinute('long', async ({ origin, oracle }) => {
    await open(page, origin); await choose(page, 'fixed_shares', '2', ['Benchmark shares', '1.00000000']); await apply(page); await run(page);
    const box = comparison(page);
    for (const [kind, noun, pattern, count] of [['releases', 'evaluation releases', /comparison-releases\?.*after=224/, oracle.equity.length],
      ['sessions', 'trading sessions', /comparison-sessions\?.*after=112/, oracle.sessions.length]] as const) {
      const complete = () => paired(page, new RegExp(`${count} paired ${noun}`));
      await clock(page).selectOption(kind); await complete();
      const bad = await hold(page, pattern, d => { d.rows[0].benchmark.change = '0.00000001'; return d; });
      await press(box, 'Reload comparison'); await bad.received; await bad.deliver();
      await expect(box.getByText(refused)).toBeVisible(); await expect(box.locator('canvas')).toHaveCount(0);
      const slow = await hold(page, pattern);
      await press(box, 'Reload comparison'); await slow.received; await press(box, 'Reload comparison');
      await complete(); await slow.deliver(); await settle(page); await complete();
    }
  });
});

test('the largest comparison pages completely', async ({ page }) => {
  await withMinute('max', async ({ origin }) => {
    await open(page, origin); await choose(page, 'fixed_shares', '32', ['Benchmark shares', '1.00000000']); await apply(page);
    const start = Date.now(); await run(page);
    await expect(comparison(page).getByText(/4032 paired evaluation releases/)).toBeVisible({ timeout: 40_000 });
    await expect(equity(page).getByText(/4032 evaluation releases/)).toBeVisible({ timeout: 30_000 });
    await expect(prices(page).getByText(/4096 admitted minutes/)).toBeVisible({ timeout: 30_000 });
    const elapsed = Date.now() - start;
    const sizes = await page.evaluate(() => (performance.getEntriesByType('resource') as PerformanceResourceTiming[])
      .filter(r => r.name.includes('/research/result/')).map(r => ({ path: new URL(r.name).pathname.split('/').at(-1)!, bytes: r.decodedBodySize })));
    const added = sizes.filter(r => r.path.startsWith('comparison')), sum = (items: typeof sizes) => items.reduce((n, r) => n + r.bytes, 0);
    expect([sizes.length, added.length, added.filter(r => r.path === 'comparison-releases').length]).toEqual([76, 37, 36]);
    console.log(`Maximum comparison: ${elapsed} ms from confirmation to visible results; ${sizes.length} result responses, ${sum(sizes)} bytes, `
      + `of which ${added.length} responses and ${sum(added)} bytes for the comparison.`);
    await expect(comparison(page).locator('canvas').first()).toBeVisible();
  });
});
