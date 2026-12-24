// SPDX-License-Identifier: Apache-2.0
import { expect, test } from '@playwright/test';
import type { Page, Route } from '@playwright/test';
import { painted, pane, pixels } from './chart.ts';
import { api, authorize, button, cells, choose, displayed, expectCleared, hold, load, loaded, minute, name, none, open, range,
  refusal, settle, shared, status, text } from './minute-page.ts';
import { withHistory } from './server.ts';

const defaults = 's20-e50-b20_2-r14-m12_26_9-a14';
const kinds = ['s', 'e', 'b', 'r', 'm', 'a'];
const from = (page: Page) => page.getByLabel('Calculate from (optional UTC minute)');
const apply = (page: Page) => button(page, 'Apply indicators');
const shortcut = (page: Page) => button(page, 'Calculate from requested start');
const listed = (page: Page) => page.locator('#study-list > div').evaluateAll(rows => rows.map(row => row.firstChild!.textContent));
const minuteRequests = (requests: URL[]) => requests.filter(url => url.pathname.includes('/minute-')).map(url => url.pathname.slice(api.length));
const expand = (page: Page) => page.locator('#studies summary').click();

async function add(page: Page, kind: string, period?: string) {
  await page.locator('#study-kind').selectOption(kind);
  if (period) await page.getByLabel('Period', { exact: true }).fill(period);
  await button(page, 'Add indicator').click();
}

// Reads every loaded observation with its samples back through the inspector.
async function inspected(page: Page) {
  await page.mouse.move(0, 0);
  const rows = await page.evaluate(() => {
    const previous = document.getElementById('previous') as HTMLButtonElement;
    const next = document.getElementById('next') as HTMLButtonElement;
    const read = () => ({ bar: Array.from(document.querySelectorAll('#observation td'), cell => cell.textContent),
      samples: Array.from(document.querySelectorAll('#derived > div'), cell => cell.lastChild!.textContent) });
    while (!next.disabled) next.click();
    const result = [read()];
    while (!previous.disabled) { previous.click(); result.unshift(read()); }
    while (!next.disabled) next.click();
    return result;
  });
  const columns = rows[0]!.samples.map((_, i) => rows.map(({ samples }) => {
    const sample = samples[i]!;
    if (sample !== 'Not ready') expect(sample).toMatch(/^≈ -?\d\.\d{20}E[+-]\d{4}$/);
    return sample === 'Not ready' ? null : sample.slice(2);
  }));
  return { bars: rows.map(row => row.bar), columns };
}

for (const timezoneId of ['America/New_York', 'Asia/Kolkata']) test.describe(timezoneId, () => {
  test.use({ timezoneId });
  test('every sample of six indicators matches the reference across midnight, a DST change and gaps', async ({ page }, info) => {
    await withHistory('minute-studies', async ({ origin, oracle, checkSamples }) => {
      const { requests, violations } = await open(page, origin);
      await choose(page, 'STUDY');
      const bounds = ['2024-03-08T14:30', '2024-03-11T13:54'] as const;
      const plain = await loaded(page, 130, ...bounds);
      expect(plain.calculation).toBe('');
      await expand(page);
      for (const kind of kinds) await add(page, kind);
      const count = requests.length;
      const wire = page.waitForResponse(r => new URL(r.url()).pathname === api + 'minute-analysis');
      await apply(page).click();
      const response = await wire;
      const window = await loaded(page, 130, ...bounds);
      // One request replaces the bars request; both series parts come from it.
      expect(requests.slice(count).map(url => url.pathname)).toEqual([api + 'minute-analysis']);
      const series = { ...minute, symbol: 'STUDY' };
      const query = { series, start: bounds[0] + ':00Z', end: bounds[1] + ':00Z' };
      expect(Object.fromEntries(new URL(response.url()).searchParams)).toEqual({ ...series, start: query.start, end: query.end, indicators: defaults });
      expect(window.calculation).toBe('Calculation: full stored prefix · first 2024-03-08T14:30:00Z · 0 preceding · 130 processed');
      expect({ ...window, calculation: '', legend: '', derived: '' }).toEqual(plain);
      expect(window.jumps).toContain('4 time jumps');
      expect(window.jumps).toContain('2024-03-10T06:57:00Z → 2024-03-10T06:59:00Z (1 minute label not stored)');

      const { bars, columns } = await inspected(page);
      expect(bars).toEqual(oracle(query).map(text));
      expect(columns).toHaveLength(11);
      checkSamples({ ...query, configs: defaults, from: '' }, columns);
      // The inspector shows the server's strings, including the deviation, which is not drawn.
      const body = await response.json() as { indicators: Record<string, (string | null)[]>[] };
      expect(columns).toEqual(body.indicators.flatMap(({ config: _, ...outputs }) => Object.values(outputs)));
      await expect(page.locator('#derived')).toContainText('standard deviation');

      // Panes in order: price with overlays, volume, RSI, MACD, ATR.
      const drawn = requests.length;
      for (const [row, colors] of [[0, ['#ffd166', '#6ad5ff', '#bf9aff', '#b399ff', '#988ae8']], [4, ['#d2a1ff']],
        [6, ['#6ad5ff', '#ffba65', '#718aaf']], [8, ['#65dec7']]] as const) {
        for (const color of colors) await expect.poll(() => painted(pane(page, row), color), color).toBeGreaterThan(0);
      }
      await expect.poll(async () => (await pixels(pane(page, 2))).rising).toBeGreaterThan(10);
      await expand(page);
      await page.mouse.move(0, 0);
      await page.screenshot({ path: info.outputPath('minute-indicators-desktop.png'), fullPage: true });

      // The crosshair of any pane selects the same observation and samples.
      const seen = new Set<string>();
      for (const row of [0, 2, 4, 6, 8]) {
        const target = pane(page, row);
        await target.evaluate(node => node.scrollIntoView({ block: 'center' }));
        const box = (await target.boundingBox())!;
        await page.mouse.move(box.x + box.width * .2, box.y + box.height * .5);
        await page.mouse.move(box.x + box.width * .6, box.y + box.height * .5);
        await expect(cells(page).first()).not.toHaveText(bars.at(-1)![0]!);
        const label = (await cells(page).first().textContent())!;
        seen.add(label);
        const index = bars.findIndex(bar => bar[0] === label);
        const shown = await page.locator('#derived > div').evaluateAll(items => items.map(item => item.lastChild!.textContent));
        expect(shown).toEqual(columns.map(column => column[index] === null ? 'Not ready' : `≈ ${column[index]}`));
        await page.mouse.move(0, 0);
        await button(page, 'All / Fit').click();
        while (await button(page, 'Next observation').isEnabled()) await page.evaluate(() => {
          const next = document.getElementById('next') as HTMLButtonElement;
          while (!next.disabled) next.click();
        });
      }
      expect(seen.size).toBe(1);

      // Hidden studies keep their inspector values; panes come back.
      const last = await page.locator('#derived').textContent();
      for (const label of ['Volume pane', 'RSI', 'MACD', 'ATR', 'SMA', 'Bollinger']) await page.getByRole('checkbox', { name: new RegExp(label) }).uncheck();
      await expect(pane(page, 2)).toHaveCount(0);
      await expect.poll(() => painted(pane(page, 0), '#ffd166')).toBe(0);
      expect(await page.locator('#derived').textContent()).toBe(last);
      for (const label of ['MACD', 'Volume pane', 'RSI', 'ATR', 'SMA', 'Bollinger']) await page.getByRole('checkbox', { name: new RegExp(label) }).check();
      await expect(pane(page, 8)).toBeVisible();
      await expect.poll(() => painted(pane(page, 0), '#ffd166')).toBeGreaterThan(0);
      // The pointer may rest on the chart; start from the last row again.
      await inspected(page);
      await button(page, 'Previous observation').focus();
      await page.keyboard.press('Enter');
      await expect(cells(page)).toHaveText(bars.at(-2)! as string[]);
      await expect(page.locator('#derived > div').first()).toContainText(columns[0]!.at(-2)!);
      await button(page, 'Last 60 rows').click();
      await expect(page.locator('#visible')).not.toHaveText(window.visible!);
      await button(page, 'All / Fit').click();
      await expect(page.locator('#visible')).toHaveText(window.visible!);

      await page.setViewportSize({ width: 390, height: 780 });
      await expect.poll(async () => (await pane(page, 0).boundingBox())?.width ?? 1000).toBeLessThan(390);
      expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(390);
      await button(page, 'All / Fit').click();
      await expect(page.locator('#visible')).toHaveText(window.visible!);
      await expect(pane(page, 8)).toBeVisible();
      await page.screenshot({ path: info.outputPath('minute-indicators-narrow.png'), fullPage: true });
      expect(requests).toHaveLength(drawn);
      expect(violations).toEqual([]);
    });
  });
});

test('paging and applying replace a window with its samples or not at all', async ({ page }) => {
  await withHistory('minute-studies', async ({ origin, checkSamples }) => {
    const { requests, violations } = await open(page, origin);
    const preceding = button(page, 'Load preceding window');
    const following = button(page, 'Load following window');
    const series = { ...minute, symbol: 'PAGED' };
    const latest = ['2024-03-11T16:41', '2024-03-12T09:20'] as const;
    const middle = ['2024-03-11T00:01', '2024-03-11T16:40'] as const;
    const sent = () => Object.fromEntries(requests.at(-1)!.searchParams);
    await choose(page, 'PAGED');
    await loaded(page, 1000, ...latest);
    await expand(page);
    await add(page, 's');
    await add(page, 'r');
    // Editing changes nothing on display and asks for nothing.
    let count = requests.length;
    await expect(status(page)).toContainText('still uses the last applied settings');
    await expect(page.locator('#derived')).toBeEmpty();
    expect(requests).toHaveLength(count);
    await apply(page).click();
    const last = await loaded(page, 1000, ...latest);
    expect(last.calculation).toContain('full stored prefix · first 2024-03-11T00:00:00Z · 1001 preceding · 2001 processed');
    checkSamples({ series, start: latest[0] + ':00Z', end: latest[1] + ':00Z', configs: 's20-r14', from: '' }, (await inspected(page)).columns);

    // Repeated and opposite clicks while the replacement is on its way.
    for (const route of ['minute-availability', 'minute-analysis']) {
      let late = await hold(page, route);
      await preceding.click();
      await late.received;
      expect(await displayed(page)).toEqual(last);
      await preceding.click();
      const window = await loaded(page, 1000, ...middle);
      expect(window.calculation).toContain('1 preceding · 1001 processed');
      expect(sent()).toMatchObject({ indicators: 's20-r14', start: middle[0] + ':00Z' });
      await late.deliver();
      await settle(page);
      expect(await displayed(page)).toEqual(window);
      late = await hold(page, route);
      await preceding.click();
      await late.received;
      await following.click();
      expect(await loaded(page, 1000, ...latest)).toEqual(last);
      await late.deliver();
      await settle(page);
      expect(await displayed(page)).toEqual(last);
    }
    await following.click();
    await expect(status(page)).toHaveText('No stored observations follow the current window.');
    expect(await displayed(page)).toEqual(last);

    // A failed step, and a failed or superseded application of other settings,
    // leave the window, its samples and the settings that paging uses.
    const failures = [[refusal(503, 'database_busy'), 'database is busy'], [refusal(500, 'numerical_error'), 'calculation failed'],
      [refusal(400, 'history_limit'), 'exceeds 16,384'], [{ status: 200, contentType: 'application/json', body: '{}' }, 'Malformed']] as const;
    await add(page, 'a');
    for (const control of [preceding, apply(page)]) for (const [reply, diagnostic] of failures) {
      await page.route(`**${api}minute-analysis?*`, handler => handler.fulfill(reply), { times: 1 });
      await control.click();
      await expect(status(page)).toContainText(diagnostic);
      await expect(status(page)).toContainText('The last loaded window is still shown.');
      expect(await displayed(page)).toEqual(last);
    }
    const late = await hold(page, 'minute-analysis');
    await apply(page).click();
    await late.received;
    expect(await displayed(page)).toEqual(last);
    await page.locator('#study-kind').selectOption('e');
    await late.deliver();
    await settle(page);
    expect(await displayed(page)).toEqual(last);
    await preceding.click();
    await loaded(page, 1000, ...middle);
    expect(sent().indicators).toBe('s20-r14');
    await apply(page).click();
    const three = await loaded(page, 1000, ...middle);
    expect(sent().indicators).toBe('s20-r14-a14');
    expect(three.legend).toContain('ATR (14)');
    const prefixed = (await inspected(page)).columns;

    // An explicit start is never moved: earlier windows are refused.
    await from(page).fill('2024-03-11T00:01');
    expect(await displayed(page)).toEqual(three);
    await apply(page).click();
    const seeded = await loaded(page, 1000, ...middle);
    expect(sent().from).toBe('2024-03-11T00:01:00Z');
    expect(seeded.calculation).toContain('explicit start 2024-03-11T00:01:00Z · first 2024-03-11T00:01:00Z · 0 preceding · 1000 processed');
    // One observation less of warm-up: readiness moves by a row, and the
    // recursive ATR differs where the seed still matters.
    const reseeded = (await inspected(page)).columns;
    expect([prefixed[0]![18], reseeded[0]![18]]).toEqual([expect.any(String), null]);
    expect(reseeded[0]!.slice(19)).toEqual(prefixed[0]!.slice(19));
    expect(reseeded[2]![20]).not.toBe(prefixed[2]![20]);
    await preceding.click();
    await expect(status(page)).toContainText('starts at 2024-03-11T00:00:00Z, before Calculate from 2024-03-11T00:01:00Z');
    expect(requests.at(-1)!.pathname).toBe(api + 'minute-availability');
    expect(await displayed(page)).toEqual(seeded);
    await expect(from(page)).toHaveValue('2024-03-11T00:01');
    await following.click();
    expect((await loaded(page, 1000, ...latest)).calculation).toContain('explicit start 2024-03-11T00:01:00Z');
    expect(sent().from).toBe('2024-03-11T00:01:00Z');

    // Editing the range still clears the window at once; the samples go with it.
    await range(page, '2024-03-11T00:01', '2024-03-13T00:00');
    await expect(page.locator('#observation')).toHaveText(none);
    for (const id of ['calculation', 'legend', 'derived']) await expect(page.locator('#' + id)).toBeEmpty();
    await load(page).click();
    await expect(status(page)).toContainText('More than 1,000');
    await range(page, '2024-03-12T10:00', '2024-03-13T00:00');
    await load(page).click();
    await expect(status(page)).toContainText('No observations in the selected range');
    await expect(page.locator('#calculation')).toContainText('2000 preceding · 2000 processed');
    await expect(page.locator('#derived')).toBeEmpty();

    // Without indicators the plain route serves the window again.
    await button(page, 'Clear all indicators').click();
    await apply(page).click();
    await expect(page.locator('#calculation')).toBeEmpty();
    count = requests.length;
    await button(page, 'Load latest window').click();
    expect((await loaded(page, 1000, ...latest)).derived).toBe('');
    expect(minuteRequests(requests.slice(count))).toEqual(['minute-availability', 'minute-bars']);
    expect(violations).toEqual([]);
  });
});

test('a history over the calculation limit is refused and recovered only by an explicit start', async ({ page }) => {
  await withHistory('minute-studies', async ({ origin, checkSamples }) => {
    const { requests, violations } = await open(page, origin);
    const latest = ['2024-06-14T02:40', '2024-06-14T19:19'] as const;
    const earlier = ['2024-06-13T10:00', '2024-06-14T02:39'] as const;
    await choose(page, 'LONG');
    const plain = await loaded(page, 1000, ...latest);
    await expand(page);
    await shortcut(page).click();
    await expect(status(page)).toContainText('Add an indicator before choosing a calculation start.');
    await add(page, 'e');
    await apply(page).click();
    await expect(status(page)).toContainText('nothing was shortened. Choose Calculate from requested start');
    expect(await displayed(page)).toEqual(plain);
    await expect(from(page)).toHaveValue('');
    await shortcut(page).click();
    const seeded = await loaded(page, 1000, ...latest);
    await expect(from(page)).toHaveValue(latest[0]);
    expect(seeded.calculation).toContain(`explicit start ${latest[0]}:00Z · first ${latest[0]}:00Z · 0 preceding · 1000 processed`);
    const series = { ...minute, symbol: 'LONG' };
    checkSamples({ series, start: latest[0] + ':00Z', end: latest[1] + ':00Z', configs: 'e50', from: latest[0] + ':00Z' }, (await inspected(page)).columns);
    // The refused preceding window is the requested one; the shortcut takes its start.
    await button(page, 'Load preceding window').click();
    await expect(status(page)).toContainText('The calculation start was not changed.');
    expect(await displayed(page)).toEqual(seeded);
    await shortcut(page).click();
    expect((await loaded(page, 1000, ...earlier)).calculation).toContain(`explicit start ${earlier[0]}:00Z`);

    // Applied settings survive a new selection. If they do not fit, the
    // requested range is filled in, ready for the same recovery.
    await from(page).fill('');
    await apply(page).click();
    await loaded(page, 1000, ...earlier);
    await choose(page, 'STUDY');
    await loaded(page, 130, '2024-03-08T14:30', '2024-03-11T13:54');
    await choose(page, 'LONG');
    await expect(status(page)).toContainText('exceeds 16,384');
    await expect(page.locator('#observation')).toHaveText(none);
    await expect(page.getByLabel('First label (UTC)')).toHaveValue(latest[0]);
    await shortcut(page).focus();
    await page.keyboard.press('Enter');
    await loaded(page, 1000, ...latest);
    expect(requests.at(-1)!.searchParams.get('from')).toBe(latest[0] + ':00Z');

    // A range typed while availability was pending stays the operator's own:
    // after the shortcut, a retry reports availability and replaces nothing.
    const late = await hold(page, 'minute-availability');
    await choose(page, 'LONG');
    await late.received;
    await range(page, '2024-06-14T10:00', '2024-06-14T10:09');
    await late.deliver();
    await shortcut(page).click();
    const typed = await loaded(page, 10, '2024-06-14T10:00', '2024-06-14T10:09');
    await button(page, 'Retry availability').click();
    await expect(status(page)).toContainText('Load minute data to apply your query range');
    expect(await displayed(page)).toEqual(typed);
    expect(violations).toEqual([]);
  });
});

test('daily and one-minute indicators keep separate lists, starts and visibility', async ({ page }) => {
  await withHistory('minute-studies', async ({ origin }) => {
    const { requests, violations } = await open(page, origin);
    const select = (timeframe: string) => page.getByLabel('Complete series identity').selectOption({ label: name('SYNTHA', timeframe) });
    const daily = page.getByLabel('Calculate from (optional UTC date)');
    await choose(page, 'SYNTHA', '1Day');
    await expect(status(page)).toHaveText('1 historical observations loaded');
    await expand(page);
    await add(page, 's', '1');
    await add(page, 'a');
    await daily.fill('2023-12-01');
    await apply(page).click();
    await expect(page.locator('#calculation')).toContainText('explicit start 2023-12-01');
    await page.getByRole('checkbox', { name: /SMA/ }).uncheck();
    const day = { list: await listed(page), derived: await page.locator('#derived').textContent() };

    await select('1Min');
    await expect(status(page)).toHaveText('1 one-minute observations loaded');
    expect(await listed(page)).toEqual([]);
    await expect(daily).toBeHidden();
    await expect(from(page)).toHaveValue('');
    await expect(page.locator('#derived')).toBeEmpty();
    expect(minuteRequests(requests).at(-1)).toBe('minute-bars');
    await add(page, 's', '1');
    await from(page).fill('2024-01-02T04:00');
    await apply(page).click();
    await expect(page.locator('#calculation')).toContainText('explicit start 2024-01-02T04:00:00Z');
    await expect(page.getByRole('checkbox', { name: /SMA/ })).toBeChecked();
    await expect(page.locator('#derived')).toContainText('4.1000000');
    const intraday = { list: await listed(page), derived: await page.locator('#derived').textContent() };

    for (let cycle = 0; cycle < 2; cycle++) {
      // Late replies of the other timeframe belong to nobody.
      const late = await hold(page, cycle ? 'analysis' : 'minute-analysis');
      if (cycle) await select('1Day'); else await load(page).click();
      await late.received;
      await select(cycle ? '1Min' : '1Day');
      await late.deliver();
      if (cycle) await expect(page.locator('#calculation')).toContainText('2024-01-02T04:00:00Z');
      await select('1Day');
      await expect(status(page)).toHaveText('1 historical observations loaded');
      expect({ list: await listed(page), derived: await page.locator('#derived').textContent() }).toEqual(day);
      await expect(daily).toHaveValue('2023-12-01');
      await expect(page.getByRole('checkbox', { name: /SMA/ })).not.toBeChecked();
      expect(requests.at(-1)!.searchParams.get('from')).toBe('2023-12-01');
      await select('1Min');
      await expect(status(page)).toHaveText('1 one-minute observations loaded');
      expect({ list: await listed(page), derived: await page.locator('#derived').textContent() }).toEqual(intraday);
      expect(requests.at(-1)!.searchParams.get('from')).toBe('2024-01-02T04:00:00Z');
    }
    for (const url of requests.filter(url => url.searchParams.has('indicators'))) {
      expect(url.searchParams.get('timeframe')).toBe(url.pathname.endsWith('/minute-analysis') ? '1Min' : '1Day');
    }
    expect(violations).toEqual([]);
  });
});

test('withdrawal, an older server, Lock and 401 clear one-minute indicators', async ({ page }) => {
  await withHistory('minute-studies', async ({ origin, restart }) => {
    const { requests, violations } = await open(page, origin);
    const seed = async () => {
      await choose(page, 'SYNTHA');
      await expect(status(page)).toHaveText('1 one-minute observations loaded');
      if (!await from(page).isVisible()) await expand(page);
      expect(await listed(page)).toEqual([]);
      await add(page, 's', '1');
      await from(page).fill('2024-01-02T04:00');
      await apply(page).click();
      await expect(page.locator('#calculation')).toContainText('explicit start');
    };
    await choose(page, 'SYNTHA', '1Day');
    await expect(status(page)).toHaveText('1 historical observations loaded');
    await expand(page);
    await add(page, 'e', '1');
    await apply(page).click();
    await expect(page.locator('#calculation')).toContainText('full stored prefix');

    // The operator withdraws minutes: daily settings stay, minute ones go.
    await seed();
    await restart(false);
    await apply(page).click();
    await expect(status(page)).toContainText('not enabled by the operator');
    await expectCleared(page);
    expect(await listed(page)).toEqual(['EMA (1)']); // The daily list, disabled until a daily series is selected.
    await expect(page.locator('#apply-studies')).toBeDisabled();
    await expect(page.locator('#minute-calculate-from')).toHaveValue('');
    await expect(page.getByLabel('Complete series identity')).toBeFocused();
    await page.getByLabel('Complete series identity').selectOption({ label: name('SYNTHA', '1Day') });
    await expect(page.locator('#calculation')).toContainText('full stored prefix');
    expect(await listed(page)).toEqual(['EMA (1)']);
    await restart(true);
    await button(page, 'First symbol page').click();
    await expect(status(page)).toHaveText('Select a symbol to discover its stored series.');
    await seed();

    // A server that offers minute bars only stays usable for them.
    await page.route(`**${api}symbols?*`, async handler => {
      const response = await handler.fetch();
      const headers = response.headers();
      delete headers['market-history-analysis-capabilities'];
      await handler.fulfill({ response, headers });
    }, { times: 1 });
    await button(page, 'First symbol page').click();
    await expect(status(page)).toHaveText('Select a symbol to discover its stored series.');
    const count = requests.length;
    await choose(page, 'PAGED');
    await loaded(page, 1000, '2024-03-11T16:41', '2024-03-12T09:20');
    await expect(page.locator('#studies')).toBeHidden();
    await expect(page.locator('#minute-analysis-note')).toBeVisible();
    await button(page, 'Load preceding window').click();
    await loaded(page, 1000, '2024-03-11T00:01', '2024-03-11T16:40');
    expect(minuteRequests(requests.slice(count))).toEqual(['minute-availability', 'minute-bars', 'minute-availability', 'minute-bars']);
    await button(page, 'First symbol page').click();
    await expect(status(page)).toHaveText('Select a symbol to discover its stored series.');

    for (const end of ['lock', '401', 'navigation'] as const) {
      await seed();
      const late = await hold(page, 'minute-analysis');
      await apply(page).click();
      await late.received;
      if (end === '401') {
        // The obsolete reply is ignored; the current 401 locks.
        await page.route(`**${api}minute-analysis?*`, route => route.fulfill({ status: 401 }), { times: 1 });
        await apply(page).click();
        await expect(status(page)).toContainText('Unauthorized');
      } else if (end === 'lock') await button(page, 'Lock').click();
      else await page.evaluate(() => { dispatchEvent(new PageTransitionEvent('pagehide', { persisted: true })); });
      await expectCleared(page);
      await late.deliver();
      await settle(page);
      await expectCleared(page);
      expect(await listed(page)).toEqual([]);
      await expect(from(page)).toHaveValue('');
      await authorize(page);
      await expect(page.getByLabel('Symbol', { exact: true })).toBeEnabled();
    }
    expect(await page.evaluate(() => [localStorage.length, sessionStorage.length, location.search])).toEqual([0, 0, '']);
    expect(shared).toBe('2024-01-02T05:00:00Z');
    expect(violations).toEqual([]);
  });
});

// PAGED in three windows: one row, then two of 1,000.
const latest = ['2024-03-11T16:41', '2024-03-12T09:20'] as const;
const middle = ['2024-03-11T00:01', '2024-03-11T16:40'] as const;
const busy = refusal(503, 'database_busy');
const answer = (page: Page, reply: Parameters<Route['fulfill']>[0]) =>
  page.route(`**${api}minute-analysis?*`, handler => handler.fulfill(reply), { times: 1 });
// What the page has asked the server to calculate, in order.
const calculations = (requests: URL[]) => requests.filter(url => url.pathname === api + 'minute-analysis').map(({ searchParams }) =>
  ['start', 'end', 'from', 'indicators'].map(field => searchParams.get(field)));
const calculated = (bounds: readonly [string, string], start: string | null, indicators: string) =>
  [bounds[0] + ':00Z', bounds[1] + ':00Z', start && start + ':00Z', indicators];

// The latest window with a hidden SMA (20) over the full prefix, successfully applied.
async function applied(page: Page, origin: string) {
  const { requests, violations } = await open(page, origin);
  await choose(page, 'PAGED');
  await loaded(page, 1000, ...latest);
  await expand(page);
  await add(page, 's');
  await apply(page).click();
  await expect(page.locator('#calculation')).toContainText('full stored prefix');
  await page.getByRole('checkbox', { name: /SMA/ }).uncheck();
  return { requests, violations, last: () => calculations(requests).at(-1) };
}

// Load must still use, and show, what `applied` has applied.
async function unchanged(page: Page, requests: URL[], rows: number, bounds: readonly [string, string]) {
  const count = requests.length;
  await load(page).click();
  const window = await loaded(page, rows, ...bounds);
  expect(calculations(requests.slice(count))).toEqual([calculated(bounds, null, 's20')]);
  expect(window.legend).toBe(' SMA (20)');
  expect(window.calculation).toContain('full stored prefix');
  await expect(page.getByRole('checkbox', { name: /SMA/ })).not.toBeChecked();
}

for (const control of ['Apply indicators', 'Calculate from requested start']) {
  test(`${control}: settings of a failed or overtaken request are not applied after a range edit`, async ({ page }) => {
    await withHistory('minute-studies', async ({ origin }) => {
      const { requests, violations, last } = await applied(page, origin);
      const start = control === 'Apply indicators' ? null : latest[0];
      await add(page, 'e');
      let minute = 19;
      for (const reply of [busy, refusal(400, 'history_limit'), refusal(500, 'numerical_error'),
        { status: 200, contentType: 'application/json', body: '{}' }]) {
        const bounds = [latest[0], `2024-03-12T09:${minute}`] as const;
        await range(page, ...bounds);
        await expect(page.locator('#observation')).toHaveText(none); // Editing still clears the chart.
        await answer(page, reply);
        await button(page, control).click();
        await expect(status(page)).toHaveAttribute('data-state', 'error');
        expect(last()).toEqual(calculated(bounds, start, 's20-e50'));
        await unchanged(page, requests, 980 + minute--, bounds);
      }
      // Overtaken by an edit of the range, then by another series.
      for (const next of ['range', 'series']) {
        const bounds = [latest[0], `2024-03-12T09:${minute}`] as const;
        await range(page, ...bounds);
        const late = await hold(page, 'minute-analysis');
        await button(page, control).click();
        await late.received;
        const other = [latest[0], `2024-03-12T09:${--minute}`] as const;
        if (next === 'range') await range(page, ...other);
        else {
          await choose(page, 'CROWDED');
          await loaded(page, 1000, '2024-03-05T00:01', '2024-03-05T16:40');
          expect(last()).toEqual(calculated(['2024-03-05T00:01', '2024-03-05T16:40'], null, 's20'));
        }
        await late.deliver();
        await settle(page);
        if (next === 'range') await unchanged(page, requests, 980 + minute, other);
      }
      // A valid empty result is a success: its settings are the applied ones now.
      const empty = ['2024-03-12T10:00', '2024-03-12T11:00'] as const;
      await range(page, ...empty);
      await button(page, control).click();
      await expect(status(page)).toContainText('No observations in the selected range');
      await load(page).click();
      await expect.poll(() => calculations(requests).slice(-2)).toEqual(
        Array(2).fill(calculated(empty, start && empty[0], 's20-e50')));
      expect(violations).toEqual([]);
    });
  });
}

test('a calculation start that is refused locally is not applied by a later load', async ({ page }) => {
  await withHistory('minute-studies', async ({ origin }) => {
    const { requests, violations } = await applied(page, origin);
    const bounds = [latest[0], '2024-03-12T09:19'] as const;
    await range(page, ...bounds);
    await from(page).fill('2024-03-11T16:42');
    const count = requests.length;
    await apply(page).click();
    await expect(status(page)).toContainText('The calculation start was not changed.');
    expect(requests).toHaveLength(count);
    await unchanged(page, requests, 999, bounds);
    // The draft is still there, and applies once it fits.
    await expect(from(page)).toHaveValue('2024-03-11T16:42');
    await from(page).fill(latest[0]);
    await apply(page).click();
    await expect(page.locator('#calculation')).toContainText('explicit start 2024-03-11T16:41:00Z');
    expect(violations).toEqual([]);
  });
});

for (const control of ['Apply indicators', 'Calculate from requested start']) {
  test(`${control} without a range keeps the applied settings`, async ({ page }) => {
    await withHistory('minute-studies', async ({ origin }) => {
      const { requests, violations, last } = await applied(page, origin);
      const late = await hold(page, 'minute-availability');
      await choose(page, 'PAGED');
      await late.received;
      await add(page, 'e');
      const count = requests.length;
      await button(page, control).click();
      await expect(status(page)).toContainText('Indicators not applied: there is no range to load.');
      await late.deliver();
      await settle(page);
      expect(requests).toHaveLength(count);
      expect(await listed(page)).toEqual(['SMA (20)', 'EMA (50)']);
      await button(page, 'Retry availability').click();
      await loaded(page, 1000, ...latest);
      expect(last()).toEqual(calculated(latest, null, 's20'));
      await apply(page).click();
      await expect(page.locator('#legend')).toContainText('EMA (50)');
      expect(last()).toEqual(calculated(latest, null, 's20-e50'));
      expect(violations).toEqual([]);
    });
  });
}

// The latest window from an explicit start, and the preceding one refused because of it.
async function refusedWindow(page: Page, origin: string) {
  const state = await applied(page, origin);
  await from(page).fill(latest[0]);
  await apply(page).click();
  await expect(page.locator('#calculation')).toContainText('explicit start 2024-03-11T16:41:00Z');
  const shown = await loaded(page, 1000, ...latest);
  await refusePreceding(page);
  expect(await displayed(page)).toEqual(shown);
  return { ...state, shown };
}
async function refusePreceding(page: Page) {
  await button(page, 'Load preceding window').click();
  await expect(status(page)).toContainText('The calculation start was not changed.');
}
const recovery = calculated(middle, middle[0], 's20');

test('a recovery keeps its window through failures, a timeout and repeated clicks', async ({ page }) => {
  await page.clock.install(); // Time passes as usual; only the request timeout is fast-forwarded.
  await withHistory('minute-studies', async ({ origin }) => {
    const { requests, violations, shown } = await refusedWindow(page, origin);
    const count = calculations(requests).length;
    for (const reply of [busy, refusal(400, 'history_limit'), refusal(500, 'numerical_error')]) {
      await answer(page, reply);
      await shortcut(page).click();
      await expect(status(page)).toHaveAttribute('data-state', 'error');
      await expect(status(page)).toContainText('The last loaded window is still shown.');
      expect(await displayed(page)).toEqual(shown);
    }
    let late = await hold(page, 'minute-analysis');
    await shortcut(page).click();
    await late.received;
    await page.clock.fastForward(5_000);
    await expect(status(page)).toContainText('timed out');
    expect(await displayed(page)).toEqual(shown);
    await late.deliver();
    // Clicks while a recovery is pending repeat it, also after an edit of the list.
    late = await hold(page, 'minute-analysis');
    await shortcut(page).click();
    await late.received;
    const second = await hold(page, 'minute-analysis');
    await shortcut(page).click();
    await second.received;
    await page.locator('#study-kind').selectOption('e');
    expect(await displayed(page)).toEqual(shown);
    await shortcut(page).click();
    const window = await loaded(page, 1000, ...middle);
    expect(window.calculation).toContain('explicit start 2024-03-11T00:01:00Z · first 2024-03-11T00:01:00Z · 0 preceding · 1000 processed');
    await late.deliver();
    await second.deliver();
    await settle(page);
    expect(await displayed(page)).toEqual(window);
    expect(calculations(requests).slice(count)).toEqual(Array(7).fill(recovery));

    // Done: the anchor has moved, and the shortcut means the window on display.
    await shortcut(page).click();
    await expect.poll(() => calculations(requests).length).toBe(count + 8);
    expect(calculations(requests).at(-1)).toEqual(recovery);
    expect(await loaded(page, 1000, ...middle)).toEqual(window);
    await button(page, 'Load following window').click();
    await loaded(page, 1000, ...latest);
    expect(calculations(requests).at(-1)).toEqual(calculated(latest, middle[0], 's20'));
    await shortcut(page).click();
    await expect.poll(() => calculations(requests).at(-1)).toEqual(calculated(latest, latest[0], 's20'));
    await expect(page.locator('#calculation')).toContainText('explicit start 2024-03-11T16:41:00Z');
    expect(violations).toEqual([]);
  });
});

test('an abandoned recovery is not resumed, whatever its late reply says', async ({ page }) => {
  await withHistory('minute-studies', async ({ origin }) => {
    const { requests, violations, shown } = await refusedWindow(page, origin);
    // Each late reply would name the abandoned window as the one to recover.
    const abandoned = async () => {
      const late = await hold(page, 'minute-analysis', refusal(400, 'history_limit'));
      await shortcut(page).click();
      await late.received;
      expect(calculations(requests).at(-1)).toEqual(recovery);
      return late;
    };
    for (const control of ['Load following window', 'Load latest window', 'Load minute data', 'Apply indicators']) {
      const late = await abandoned();
      if (control === 'Apply indicators') await from(page).fill(latest[0]);
      await button(page, control).click();
      const message = control === 'Load following window' ? 'No stored observations follow the current window.'
        : '1000 one-minute observations loaded';
      await expect(status(page)).toHaveText(message);
      await expect(page.locator('#visible')).toHaveText(shown.visible!);
      expect(await displayed(page)).toEqual(shown);
      await late.deliver();
      await settle(page);
      await expect(status(page)).toHaveText(message);
      expect(await displayed(page)).toEqual(shown);
      const count = calculations(requests).length;
      await shortcut(page).click();
      await expect.poll(() => calculations(requests).length).toBe(count + 1);
      expect(calculations(requests).at(-1), control).toEqual(calculated(latest, latest[0], 's20'));
      expect(await loaded(page, 1000, ...latest)).toEqual(shown);
      await refusePreceding(page);
    }

    // The other action gives the window up even if it fails itself.
    for (const control of ['Load minute data', 'Apply indicators']) {
      const late = await abandoned();
      await answer(page, busy);
      await button(page, control).click();
      await expect(status(page)).toContainText('database is busy');
      await late.deliver();
      await settle(page);
      expect(await displayed(page)).toEqual(shown);
      const count = calculations(requests).length;
      await shortcut(page).click();
      await expect.poll(() => calculations(requests).length).toBe(count + 1);
      expect(calculations(requests).at(-1), control).toEqual(calculated(latest, latest[0], 's20'));
      expect(await loaded(page, 1000, ...latest)).toEqual(shown);
      await refusePreceding(page);
    }

    // A range typed instead is the operator's own, also through a failed recovery.
    const typed = ['2024-03-11T10:00', '2024-03-11T10:09'] as const;
    const late = await abandoned();
    await range(page, ...typed);
    await expect(page.locator('#observation')).toHaveText(none);
    await late.deliver();
    await settle(page);
    await answer(page, busy);
    for (const message of ['database is busy', '10 one-minute observations loaded']) {
      await shortcut(page).click();
      await expect(status(page)).toContainText(message);
      expect(calculations(requests).at(-1)).toEqual(calculated(typed, typed[0], 's20'));
    }
    await loaded(page, 10, ...typed);
    expect(violations).toEqual([]);
  });
});

test('another series, withdrawal and Lock discard a pending recovery', async ({ page }) => {
  await withHistory('minute-studies', async ({ origin, restart }) => {
    const { requests, violations } = await refusedWindow(page, origin);
    const crowded = ['2024-03-05T00:01', '2024-03-05T16:40'] as const;
    let late = await hold(page, 'minute-analysis', refusal(400, 'history_limit'));
    await shortcut(page).click();
    await late.received;
    // The applied start does not fit here, so this window becomes the target.
    await choose(page, 'CROWDED');
    await expect(status(page)).toContainText('The calculation start was not changed.');
    await late.deliver();
    await settle(page);
    await shortcut(page).click();
    await loaded(page, 1000, ...crowded);
    expect(calculations(requests).at(-1)).toEqual(calculated(crowded, crowded[0], 's20'));

    for (const end of ['withdrawal', 'lock'] as const) {
      await choose(page, 'PAGED');
      await loaded(page, 1000, ...latest);
      if (end === 'lock') await add(page, 's');
      await from(page).fill(latest[0]);
      await apply(page).click();
      await expect(page.locator('#calculation')).toContainText('explicit start 2024-03-11T16:41:00Z');
      await refusePreceding(page);
      if (end === 'withdrawal') {
        await restart(false);
        await shortcut(page).click();
        await expect(status(page)).toContainText('not enabled by the operator');
        await expectCleared(page);
        await restart(true);
        await button(page, 'First symbol page').click();
        await expect(status(page)).toHaveText('Select a symbol to discover its stored series.');
      } else {
        late = await hold(page, 'minute-analysis', refusal(400, 'history_limit'));
        await shortcut(page).click();
        await late.received;
        await button(page, 'Lock').click();
        await expectCleared(page);
        await late.deliver();
        await settle(page);
        await expectCleared(page);
        await authorize(page);
        await expect(page.getByLabel('Symbol', { exact: true })).toBeEnabled();
      }
    }
    // Nothing is left: the shortcut recovers the window now on display.
    await choose(page, 'PAGED');
    await loaded(page, 1000, ...latest);
    await expand(page);
    expect(await listed(page)).toEqual([]);
    await add(page, 's');
    await shortcut(page).click();
    await expect(page.locator('#calculation')).toContainText('explicit start 2024-03-11T16:41:00Z');
    expect(calculations(requests).at(-1)).toEqual(calculated(latest, latest[0], 's20'));
    expect(violations).toEqual([]);
  });
});
