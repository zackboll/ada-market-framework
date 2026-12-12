// SPDX-License-Identifier: Apache-2.0
import { createHash } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { expect, test } from '@playwright/test';
import type { Page } from '@playwright/test';
import type { Bar } from '../../src/api/contracts.ts';
import { utcRange } from '../../src/api/history-contracts.ts';
import { pane, pixels } from './chart.ts';
import { inventedToken, withHistory } from './server.ts';

const api = '/api/v1/history/';
const historyAssets = ['/history', '/charts-assets/terminal.js', '/charts-assets/terminal.css', '/charts-assets/notices.txt'];
const daily = 'alpaca | SYNTHA | sip | raw | 1Day | USD | Asof 2024-12-31';
const iex = daily.replace(' | sip |', ' | iex |');
const base = { provider: 'alpaca', symbol: 'SYNTHA', feed: 'sip', adjustment: 'raw', timeframe: '1Day', currency: 'USD', asof: '2024-12-31' } as const;
const wideSymbol = 'Z'.repeat(32);
const token = (page: Page) => page.getByLabel('Local history token');
const status = (page: Page) => page.getByRole('status');
const button = (page: Page, name: string) => page.getByRole('button', { name, exact: true });
const symbols = (page: Page) => page.getByLabel('Symbol', { exact: true });
const series = (page: Page) => page.getByLabel('Complete series identity');
const inspect = (bar: Bar) => [bar.timestamp, bar.open, bar.high, bar.low, bar.close, bar.volume];

async function authorize(page: Page, value = inventedToken) {
  await token(page).fill(value);
  await token(page).press('Enter');
}

async function selectSymbol(page: Page, name = 'SYNTHA') {
  await symbols(page).selectOption(name);
  await expect(status(page)).toHaveText('Select a complete stored series.');
  await expect(series(page)).toHaveValue('');
}

async function dates(page: Page, start: string, end: string) {
  await page.getByLabel('Start date').fill(start);
  await page.getByLabel('End date').fill(end);
}

async function watch(page: Page, origin: string) {
  const requests: URL[] = [];
  const violations: string[] = [];
  page.on('pageerror', () => violations.push('page error'));
  await page.addInitScript(() => {
    window.addEventListener('securitypolicyviolation', () => console.error('Unexpected policy violation'));
  });
  page.on('console', message => {
    if (message.text().includes(inventedToken)) violations.push('token in console');
    if (message.text() === 'Unexpected policy violation') violations.push('CSP error');
  });
  page.on('request', request => {
    const url = new URL(request.url());
    requests.push(url);
    if (url.origin !== origin || ![...historyAssets, '/api/v1/health', ...['symbols', 'series', 'availability', 'bars', 'analysis'].map(p => api + p)].includes(url.pathname)) {
      violations.push('unexpected destination');
    }
    if (url.href.includes(inventedToken)) violations.push('token in URL');
    const bearer = request.headers().authorization;
    if (url.pathname.startsWith(api) ? !bearer : bearer) violations.push('incorrect header placement');
  });
  return { requests, violations };
}

async function holdResponse(page: Page, pattern: string) {
  const held = Promise.withResolvers<void>();
  const received = Promise.withResolvers<void>();
  const delivered = Promise.withResolvers<void>();
  await page.route(pattern, async route => {
    try {
      const old = await route.fetch({ maxRedirects: 0 });
      received.resolve();
      await held.promise;
      await route.fulfill({ response: old }).catch(() => undefined);
    } finally { delivered.resolve(); }
  }, { times: 1 });
  return { received: received.promise, release: held.resolve, delivered: delivered.promise };
}

test('real loopback terminal: authorized pages, exact charts, UTC range, viewport and read-only data', async ({ page }, info) => {
  await withHistory('seed', async ({ origin, oracle }) => {
    const { requests, violations } = await watch(page, origin);
    await page.goto(origin + '/history');
    await expect(page.getByRole('heading', { name: 'Ada Historical Market Terminal' })).toBeVisible();
    await expect(status(page)).toContainText('Locked');
    await expect(token(page)).toHaveAttribute('type', 'password');
    expect(requests.some(url => url.pathname.startsWith(api))).toBe(false);
    await authorize(page, 'not valid');
    await expect(status(page)).toContainText('exactly 64 hexadecimal characters');
    expect(requests.some(url => url.pathname.startsWith(api))).toBe(false);
    await authorize(page, inventedToken.toLowerCase());
    await expect(status(page)).toContainText('Unauthorized');
    await expect(token(page)).toHaveValue('');
    await authorize(page);
    await expect(page.locator('#symbols-page')).toHaveText('Page 1 · 100 symbols');
    await expect(token(page)).toHaveValue('');
    await expect(symbols(page)).toHaveValue('');
    await expect(page.getByLabel('End date')).toHaveValue('');
    const first = await symbols(page).evaluate(node => Array.from((node as HTMLSelectElement).options, o => o.text));
    expect(first.slice(1)).toEqual([...first.slice(1)].sort());
    await button(page, 'Next symbol page').click();
    await expect(page.locator('#symbols-page')).toHaveText('Page 2 · 12 symbols');
    expect(requests.at(-1)?.searchParams.get('after')).toBe(first.at(-1));
    await expect(button(page, 'Next symbol page')).toBeDisabled();
    await button(page, 'First symbol page').click();
    await expect(page.locator('#symbols-page')).toHaveText('Page 1 · 100 symbols');
    await selectSymbol(page);
    await expect(page.locator('#series-page')).toHaveText('Page 1 · 100 series');
    const firstSeries = await series(page).evaluate(node => Array.from((node as HTMLSelectElement).options, o => o.text));
    await button(page, 'Next series page').click();
    await expect(page.locator('#series-page')).toHaveText('Page 2 · 14 series');
    expect(requests.at(-1)?.searchParams.get('after')).toBe(firstSeries.at(-1)?.replace('Asof ', '').split(' | ').join('~'));
    const minute = daily.replace('1Day', '1Min') + ' (unsupported timeframe)';
    const beforeMinute = requests.length;
    await series(page).selectOption({ label: minute });
    await expect(status(page)).toContainText('Unsupported timeframe');
    await expect(button(page, 'Load historical data')).toBeDisabled();
    expect(requests.length).toBe(beforeMinute);

    await button(page, 'First series page').click();
    await expect(page.locator('#series-page')).toHaveText('Page 1 · 100 series');
    expect(requests.filter(url => url.pathname.startsWith(api) && !url.pathname.endsWith('series') && !url.pathname.endsWith('symbols'))).toHaveLength(0);
    const wire = page.waitForResponse(r => new URL(r.url()).pathname === api + 'bars');
    await series(page).selectOption({ label: daily });
    await expect(page.locator('#metadata')).toHaveText(daily);
    await expect(page.locator('#availability')).toHaveText('Stored availability: 104 observations · 2024-01-02T05:00:00Z — 2024-05-01T23:59:59Z');
    await expect(page.getByLabel('Start date')).toHaveValue('2024-01-02');
    await expect(page.getByLabel('End date')).toHaveValue('2024-05-01');
    const response = await wire;
    expect(requests.slice(-2).map(url => url.pathname)).toEqual([api + 'availability', api + 'bars']);
    const search = Object.fromEntries(new URL(response.url()).searchParams);
    const range = utcRange('2024-01-02', '2024-05-01');
    expect(search).toEqual({ ...base, ...range, limit: '1000' });
    const expected = oracle({ series: base, ...range });
    expect(await response.json()).toEqual({ schema_version: 1, series: base, bars: expected });
    expect(expected).toHaveLength(104);
    expect(expected.some(bar => bar.timestamp.startsWith('2024-01-03'))).toBe(false);
    await expect(status(page)).toHaveText('104 historical observations loaded');
    await expect(page.locator('#extent')).toHaveText('Loaded UTC extent: 2024-01-02T05:00:00Z — 2024-05-01T23:59:59Z');
    const cells = page.locator('#observation td');
    const last = expected.at(-1)!;
    await expect(cells).toHaveText(inspect(last));
    expect(last.volume).toBe('9999999999.99999999');
    const price = pane(page, 0);
    const volume = pane(page, 2);
    for (const canvas of [price, volume]) {
      await expect.poll(async () => (await pixels(canvas)).rising).toBeGreaterThan(10);
      await expect.poll(async () => (await pixels(canvas)).falling).toBeGreaterThan(10);
    }
    const beforeViewport = requests.length;
    const visible = page.locator('#visible');
    // The maximum volume is painted in the last column. Move off the plot
    // before keyboard inspection so scrolling cannot change the selection.
    await volume.evaluate(node => node.scrollIntoView({ block: 'center' }));
    const crosshairBox = (await volume.boundingBox())!;
    const right = (await pixels(volume)).right;
    const nativeWidth = await volume.evaluate(node => (node as HTMLCanvasElement).width);
    expect(right).toBeGreaterThan(0);
    await page.mouse.move(crosshairBox.x + crosshairBox.width * .25, crosshairBox.y + crosshairBox.height * .4);
    await expect(cells).not.toHaveText(inspect(last));
    await page.mouse.move(crosshairBox.x + (right - 2) * crosshairBox.width / nativeWidth, crosshairBox.y + crosshairBox.height * .4);
    await expect(cells).toHaveText(inspect(last));
    await page.mouse.move(0, 0);
    await button(page, 'Previous observation').press('Enter');
    await expect(cells).toHaveText(inspect(expected.at(-2)!));
    await button(page, 'Next observation').press('Enter');
    await expect(cells).toHaveText(inspect(last));

    await price.scrollIntoViewIfNeeded();
    for (const preset of ['1 month', '3 months', '6 months', '1 year', 'All / Fit']) await button(page, preset).click();
    await expect(visible).toHaveText('2024-01-02 — 2024-05-01 UTC');
    const box = (await price.boundingBox())!;
    await page.mouse.move(box.x + box.width * .55, box.y + box.height * .5);
    await page.mouse.wheel(0, -500);
    await expect(visible).not.toHaveText('2024-01-02 — 2024-05-01 UTC');
    const beforePan = await visible.innerText();
    await page.mouse.down();
    await page.mouse.move(box.x + box.width * .78, box.y + box.height * .5, { steps: 12 });
    await page.mouse.up();
    await expect(visible).not.toHaveText(beforePan);
    await button(page, 'All / Fit').click();
    await expect(visible).toHaveText('2024-01-02 — 2024-05-01 UTC');
    const toggle = page.getByRole('checkbox', { name: 'Volume pane' });
    await toggle.uncheck();
    await expect(volume).toHaveCount(0);
    await toggle.check();
    await expect.poll(async () => (await pixels(volume)).rising).toBeGreaterThan(10);
    await page.setViewportSize({ width: 425, height: 740 });
    await expect.poll(async () => (await price.boundingBox())?.width ?? 1000).toBeLessThan(425);
    expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(425);
    await page.screenshot({ path: info.outputPath('history-compact.png'), fullPage: true });
    await page.setViewportSize({ width: 1320, height: 1080 });
    await button(page, 'All / Fit').click();
    await page.screenshot({ path: info.outputPath('history-desktop.png'), fullPage: true });
    expect(requests.length).toBe(beforeViewport);

    const beforePreset = requests.length;
    for (const [name, start] of [['Latest month', '2024-04-01'], ['Latest year', '2024-01-02'],
      ['Latest 1,000', '2024-01-02'], ['All stored', '2024-01-02']] as const) {
      await button(page, name).click();
      await expect(page.getByLabel('Start date')).toHaveValue(start);
      await expect(page.getByLabel('End date')).toHaveValue('2024-05-01');
    }
    expect(requests.length).toBe(beforePreset);

    await series(page).selectOption({ label: iex });
    const lastDay = utcRange('2024-05-01', '2024-05-01');
    const [variant] = oracle({ series: { ...base, feed: 'iex' }, ...lastDay });
    await expect(cells).toHaveText(inspect(variant!));
    expect(inspect(variant!).slice(1).every(value => value.length === 19)).toBe(true);
    await series(page).selectOption({ label: daily.replace('2024-12-31', '2023-12-31') });
    await expect(cells).toHaveText(inspect(oracle({ series: { ...base, asof: '2023-12-31' }, ...lastDay })[0]!));
    await dates(page, '1900-01-01', '1900-01-01');
    await button(page, 'Load historical data').click();
    await expect(status(page)).toContainText('No observations in the selected range');
    await expect(page.locator('#visible')).toHaveText('No visible dates');
    await expect(page.locator('#observation')).toHaveText('No observation selected');

    await button(page, 'Next symbol page').click();
    await selectSymbol(page, wideSymbol);
    const full = page.waitForResponse(r => new URL(r.url()).pathname === api + 'bars');
    await series(page).selectOption('0');
    const fullResponse = await full;
    const wide = { provider: 'synthetic', feed: 'synthetic', symbol: wideSymbol, adjustment: 'dividend', timeframe: '1Day', currency: 'ZZZ', asof: '2024-12-31' } as const;
    const widest = oracle({ series: wide, ...utcRange('2020-01-02', '2022-09-27') });
    expect(widest).toHaveLength(1000);
    expect(await fullResponse.json()).toEqual({ schema_version: 1, series: wide, bars: widest });
    await expect(status(page)).toHaveText('1000 historical observations loaded');
    await expect(cells).toHaveText(inspect(widest.at(-1)!));
    await expect(page.locator('#availability')).toContainText('1001 observations');
    await expect(button(page, 'All stored')).toBeDisabled();
    const beforeBoundedPreset = requests.length;
    await button(page, 'Latest 1,000').click();
    await expect(page.getByLabel('Start date')).toHaveValue('2020-01-02');
    await expect(page.getByLabel('End date')).toHaveValue('2022-09-27');
    expect(requests.length).toBe(beforeBoundedPreset);
    await dates(page, '2020-01-01', '2022-09-27');
    await button(page, 'Load historical data').click();
    await expect(status(page)).toContainText('Narrow the database query range');

    await button(page, 'First symbol page').click();
    await selectSymbol(page, 'DAYCLASH');
    await series(page).selectOption('0');
    await expect(status(page)).toContainText('multiple observations on the same UTC day');
    const beforeCrowded = requests.length;
    await series(page).selectOption('1');
    await expect(status(page)).toContainText('No bounded range of whole UTC dates');
    await expect(page.locator('#availability')).toContainText('1001 observations');
    await expect(page.getByLabel('Start date')).toHaveValue('');
    await expect(button(page, 'Latest 1,000')).toBeDisabled();
    expect(requests.slice(beforeCrowded).map(url => url.pathname)).toEqual([api + 'availability']);
    await selectSymbol(page, 'DATEEDGE');
    await series(page).selectOption('0');
    await expect(page.locator('#visible')).toHaveText('0001-01-01 — 1901-01-01 UTC');
    await button(page, 'Lock').click();
    await expect(page.locator('#availability')).toBeEmpty();
    await expect(page.getByLabel('Start date')).toHaveValue('');
    await expect(page.locator('#observation')).toHaveText('No observation selected');
    await expect.poll(async () => (await pixels(price)).rising + (await pixels(price)).falling).toBe(0);
    await expect(symbols(page).locator('option')).toHaveCount(1);
    await expect(series(page).locator('option')).toHaveCount(1);
    await expect(token(page)).toHaveValue('');
    expect(await page.context().cookies()).toEqual([]);
    expect(await page.evaluate(async () => ({ local: localStorage.length, session: sessionStorage.length,
      indexed: await indexedDB.databases(), cache: await caches.keys(), url: location.pathname + location.search + location.hash,
      token: document.querySelector('input[type=password]')?.getAttribute('value') })))
      .toEqual({ local: 0, session: 0, indexed: [], cache: [], url: '/history', token: null });
    expect(violations).toEqual([]);
  });
});

test('real busy/unavailable states and obsolete requests, 401, redirects, navigation', async ({ page }) => {
  await withHistory('seed', async ({ origin, busy, stop }) => {
    const url = origin + '/history';
    const { requests, violations } = await watch(page, origin);
    await page.goto(url);
    await authorize(page);
    await selectSymbol(page);
    const barURL = `${origin}${api}bars?*`;
    const old = await holdResponse(page, barURL);
    await series(page).selectOption({ label: daily });
    try {
      await old.received;
      await expect(status(page)).toContainText('Loading historical observations');
      await selectSymbol(page, 'TEST000');
      await series(page).selectOption('0');
      await expect(status(page)).toHaveText('1 historical observations loaded');
    } finally { old.release(); }
    await old.delivered;
    await expect(page.locator('#observation td').last()).toHaveText('0.00000000');

    await busy(async () => {
      const wire = page.waitForResponse(r => new URL(r.url()).pathname === api + 'bars');
      await button(page, 'Load historical data').click();
      const response = await wire;
      expect(response.status()).toBe(503);
      expect(response.headers()['content-type']).toBe('application/json');
      await expect(status(page)).toContainText('database is busy');
    });
    await expect(page.locator('#observation')).toHaveText('No observation selected');
    for (const [reply, expected] of [
      [{ status: 503, contentType: 'text/plain', body: 'Service Unavailable\n' }, /worker queue is full/],
      [{ status: 200, contentType: 'application/json', body: '{' }, /Malformed or unsupported/],
      [{ status: 302, headers: { Location: `${origin}/api/v1/health` } }, /service unavailable/],
      [{ status: 401, body: 'arbitrary text not for display' }, /Unauthorized/],
    ] as const) {
      const count = requests.length;
      await page.route(barURL, route => route.fulfill(reply), { times: 1 });
      await button(page, 'Load historical data').click();
      await expect(status(page)).toContainText(expected);
      expect(requests.length).toBe(count + 1);
      await expect(page.locator('#observation')).toHaveText('No observation selected');
    }
    await expect(symbols(page)).toBeDisabled();
    await expect(page.locator('#availability')).toBeEmpty();
    await authorize(page);
    await expect(symbols(page)).toBeEnabled();
    let count = requests.filter(request => request.pathname.startsWith(api)).length;
    await page.reload();
    await expect(status(page)).toContainText('Locked');
    expect(requests.filter(request => request.pathname.startsWith(api))).toHaveLength(count);
    await authorize(page);
    await expect(symbols(page)).toBeEnabled();
    count++;
    // Exercise the persisted-event branch even if the browser elects to reload
    // no-store pages instead of restoring their document from the cache.
    await page.evaluate(() => {
      dispatchEvent(new PageTransitionEvent('pagehide', { persisted: true }));
      dispatchEvent(new PageTransitionEvent('pageshow', { persisted: true }));
    });
    await expect(status(page)).toContainText('Locked');
    await authorize(page);
    await expect(symbols(page)).toBeEnabled();
    count++;
    await page.goto('about:blank');
    await page.goBack();
    await expect(status(page)).toContainText('Locked');
    await page.goForward();
    await page.goBack();
    await expect(status(page)).toContainText('Locked');
    expect(requests.filter(request => request.pathname.startsWith(api))).toHaveLength(count);
    await authorize(page);
    await selectSymbol(page);
    await stop();
    await series(page).selectOption({ label: daily });
    await expect(status(page)).toContainText('service unavailable');
    await expect(button(page, 'Retry availability')).toBeVisible();
    await expect(page.locator('#connection')).toContainText('connection issue');
    expect(violations).toEqual([]);
  });
});

test('availability lifecycle: stale selection, manual dates, retry, empty series and lock', async ({ page }) => {
  await withHistory('seed', async ({ origin, busy }) => {
    const { requests, violations } = await watch(page, origin);
    const availURL = `${origin}${api}availability?*`;
    const barsRequests = () => requests.filter(url => url.pathname === api + 'bars').length;
    const availability = page.locator('#availability');
    const retry = button(page, 'Retry availability');
    const load = button(page, 'Load historical data');
    const start = page.getByLabel('Start date');
    const end = page.getByLabel('End date');
    await page.goto(origin + '/history');
    await authorize(page);
    await selectSymbol(page);
    const old = await holdResponse(page, availURL);
    try {
      await series(page).selectOption({ label: daily });
      await old.received;
      await expect(status(page)).toContainText('Checking stored availability');
      await selectSymbol(page, 'TEST000');
      await series(page).selectOption('0');
      await expect(status(page)).toHaveText('1 historical observations loaded');
    } finally { old.release(); }
    await old.delivered;
    await expect(start).toHaveValue('2024-05-01');
    await expect(availability).toContainText('1 observations');
    expect(barsRequests()).toBe(1);

    await selectSymbol(page);
    const editing = await holdResponse(page, availURL);
    try {
      await series(page).selectOption({ label: daily });
      await editing.received;
      await dates(page, '2024-04-30', '2024-05-01');
    } finally { editing.release(); }
    await editing.delivered;
    await expect(availability).toBeEmpty();
    await expect(start).toHaveValue('2024-04-30');
    expect(barsRequests()).toBe(1);
    await retry.click();
    await expect(availability).toContainText('104 observations');
    await expect(start).toHaveValue('2024-04-30');
    expect(barsRequests()).toBe(1);
    await load.click();
    await expect(status(page)).toHaveText('2 historical observations loaded');

    await busy(async () => {
      await series(page).selectOption({ label: iex });
      await expect(status(page)).toContainText('database is busy');
      await expect(availability).toBeEmpty();
      await expect(retry).toBeVisible();
    });
    expect(barsRequests()).toBe(2);
    await retry.click();
    await expect(status(page)).toHaveText('1 historical observations loaded');

    // Discovery and availability use different snapshots. Simulate a series
    // disappearing after discovery without mutating the fixture database.
    await page.route(availURL, route => route.fulfill({ json: { schema_version: 1, series: base,
      observation_count: '0', first_timestamp: null, last_timestamp: null, suggested_range: null } }), { times: 1 });
    await series(page).selectOption({ label: daily });
    await expect(status(page)).toHaveText('This series contains no stored observations.');
    await expect(availability).toContainText('0 observations');
    await expect(start).toHaveValue('');
    await expect(end).toHaveValue('');
    await expect(load).toBeDisabled();
    expect(barsRequests()).toBe(3);

    const locking = await holdResponse(page, availURL);
    try {
      await series(page).selectOption({ label: iex });
      await locking.received;
      await button(page, 'Lock').click();
    } finally { locking.release(); }
    await locking.delivered;
    await expect(status(page)).toContainText('Locked');
    await expect(availability).toBeEmpty();
    await expect(start).toHaveValue('');
    await expect(retry).toBeHidden();
    expect(barsRequests()).toBe(3);

    await authorize(page);
    await selectSymbol(page);
    await page.route(availURL, route => route.fulfill({ status: 401 }), { times: 1 });
    await series(page).selectOption({ label: daily });
    await expect(status(page)).toContainText('Unauthorized');
    await expect(symbols(page)).toBeDisabled();
    await expect(availability).toBeEmpty();
    expect(violations).toEqual([]);
  });
});

test('causal overlays, independent panes and exact same-observation inspection', async ({ page }, info) => {
  await withHistory('seed', async ({ origin, indicatorOracle }) => {
    const { requests, violations } = await watch(page, origin);
    await page.goto(origin + '/history');
    await authorize(page);
    await selectSymbol(page);
    await series(page).selectOption({ label: daily });
    await expect(status(page)).toContainText('104 historical');
    await page.locator('#studies summary').click();
    for (const kind of ['s', 'e', 'b', 'r', 'm', 'a']) {
      await page.locator('#study-kind').selectOption(kind);
      await button(page, 'Add indicator').click();
    }
    const wire = page.waitForResponse(r => new URL(r.url()).pathname === api + 'analysis');
    await button(page, 'Apply indicators').click();
    const result = await (await wire).json();
    await expect(page.locator('#calculation')).toContainText('0 preceding · 104 processed');
    await expect(page.locator('#inspected-series')).toHaveText(daily);
    const derived = page.locator('#derived div');
    await expect(derived).toHaveCount(11);
    const reference = indicatorOracle();
    const columns = result.indicators.flatMap((item: Record<string, unknown>) =>
      Object.entries(item).filter(([key]) => key !== 'config').map(([, column]) => column)) as (string | null)[][];
    for (const [j, row] of reference.entries()) {
      for (const [i, value] of row.entries()) {
        const sample = columns[i]![j];
        if (value === null) expect(sample).toBeNull();
        else expect(Number(sample)).toBeCloseTo(value, 10);
      }
    }
    await expect(derived.first()).toContainText(result.indicators[0].values.at(-1));
    const snapshot = await derived.allTextContents();
    snapshot.forEach((text, i) => expect(text).toContain(`≈ ${columns[i]!.at(-1)}`));
    await expect(pane(page, 8)).toBeVisible();
    await page.locator('#studies summary').click();
    await page.mouse.move(0, 0);
    await page.locator('.terminal').screenshot({ path: info.outputPath('invented-indicators.png'), animations: 'disabled' });
    const count = requests.length;
    await button(page, '1 month').click();
    await expect(page.locator('#visible')).not.toHaveText('2024-01-02 — 2024-05-01 UTC');
    for (let cycle = 0; cycle < 2; cycle++) {
      for (const label of ['Volume pane', 'RSI', 'MACD', 'ATR', 'SMA']) await page.getByRole('checkbox', { name: new RegExp(label) }).uncheck();
      await expect(pane(page, 2)).toHaveCount(0);
      for (const label of ['MACD', 'Volume pane', 'RSI', 'ATR', 'SMA']) await page.getByRole('checkbox', { name: new RegExp(label) }).check();
      await expect(pane(page, 8)).toBeVisible();
    }
    expect(requests).toHaveLength(count);
    await page.mouse.move(0, 0);
    await button(page, 'Previous observation').click();
    await expect(derived.first()).toContainText(result.indicators[0].values.at(-2));
    await button(page, 'Next observation').click();
    await dates(page, '2024-04-01', '2024-05-01');
    await button(page, 'Load historical data').click();
    await expect(derived).toHaveText(snapshot);
    await page.locator('#studies summary').click();
    await button(page, 'Edit SMA (20)').click();
    await page.getByLabel('Period', { exact: true }).fill('200');
    await button(page, 'Update indicator').click();
    await button(page, 'Apply indicators').click();
    await expect(derived.first()).toContainText('Not ready');
    await expect(page.locator('#start')).toHaveValue('2024-04-01');
    await button(page, 'Remove SMA (200)').click();
    await button(page, 'Apply indicators').click();
    await expect(derived).toHaveCount(10);
    await page.setViewportSize({ width: 425, height: 740 });
    expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(425);
    await page.setViewportSize({ width: 1320, height: 940 });
    await selectSymbol(page, 'TEST001');
    await series(page).selectOption({ index: 1 });
    await expect(status(page)).toContainText('16,384');
    await page.locator('#calculate-from').fill('2009-01-01');
    await button(page, 'Apply indicators').click();
    await expect(page.locator('#calculation')).toContainText('explicit start 2009-01-01');
    await button(page, 'Clear all indicators').click();
    await button(page, 'Apply indicators').click();
    await expect(status(page)).toContainText('1000 historical');
    await expect(derived).toHaveCount(0);
    expect(violations).toEqual([]);
  });
});

test('edits, symbol changes, lock and current 401 own historical analysis', async ({ page }) => {
  await withHistory('seed', async ({ origin }) => {
    await page.goto(origin + '/history');
    await authorize(page);
    await selectSymbol(page);
    await series(page).selectOption({ label: daily });
    await expect(status(page)).toContainText('104 historical');
    await page.locator('#studies summary').click();
    await button(page, 'Add indicator').click();
    const pattern = '**/history/analysis?*';
    for (const action of ['config', 'from', 'dates', 'series', 'symbol', 'lock']) {
      const pending = await holdResponse(page, pattern);
      await button(page, 'Apply indicators').click();
      await pending.received;
      if (action === 'config') await page.locator('#study-kind').selectOption('e');
      if (action === 'from') await page.locator('#calculate-from').fill('2020-01-01');
      if (action === 'dates') await page.locator('#start').fill('2024-03-01');
      if (action === 'series') await series(page).selectOption({ label: iex });
      if (action === 'symbol') await selectSymbol(page, 'DATEEDGE');
      if (action === 'lock') await button(page, 'Lock').click();
      pending.release();
      await pending.delivered;
      if (action === 'series') {
        await expect(page.locator('#inspected-series')).toHaveText(iex);
        await expect(page.locator('#derived')).toContainText('Not ready');
      } else await expect(page.locator('#derived')).toBeEmpty();
      if (action === 'symbol') {
        await selectSymbol(page);
        await series(page).selectOption({ label: daily });
        await expect(status(page)).toContainText('104 historical');
      }
    }
    await expect(page.locator('#study-list')).toBeEmpty();
    await authorize(page);
    await selectSymbol(page);
    await series(page).selectOption({ label: daily });
    await expect(status(page)).toContainText('104 historical');
    await page.locator('#studies summary').click();
    await button(page, 'Add indicator').click();
    await page.route(pattern, route => route.fulfill({ status: 401 }), { times: 1 });
    await button(page, 'Apply indicators').click();
    await expect(status(page)).toContainText('Unauthorized');
    await expect(page.locator('#study-list')).toBeEmpty();
    await expect(page.locator('#derived')).toBeEmpty();
  });
});

test('public shell and exact embedded inventory; empty private database', async ({ page, request }) => {
  await withHistory('empty', async ({ origin }) => {
    const build = new URL('../../../../build/history-terminal/', import.meta.url);
    const manifest = JSON.parse(await readFile(new URL('generated/manifest.json', build), 'utf8')) as Record<string,
      { bytes: number; file: string; sha256: string }>;
    expect(Object.keys(manifest).sort()).toEqual([...historyAssets].sort());
    let total = 0;
    for (const path of historyAssets) {
      const reply = await request.get(origin + path);
      expect(reply.status()).toBe(200);
      const headers = reply.headers();
      expect(headers['cache-control']).toBe('no-store');
      expect(headers['x-frame-options']).toBe('DENY');
      expect(headers['x-content-type-options']).toBe('nosniff');
      expect(headers['access-control-allow-origin']).toBeUndefined();
      expect(headers['set-cookie']).toBeUndefined();
      expect(headers['content-security-policy']).toContain("frame-ancestors 'none'; form-action 'none'");
      expect(headers['content-security-policy']?.includes('img-src data:')).toBe(path === '/history');
      const bytes = await reply.body();
      const asset = manifest[path]!;
      expect(bytes.length).toBe(asset.bytes);
      expect(bytes.length).toBeLessThanOrEqual(393_216);
      expect(createHash('sha256').update(bytes).digest('hex')).toBe(asset.sha256);
      expect(bytes.equals(await readFile(new URL(`dist/${asset.file}`, build)))).toBe(true);
      expect(['SYNTHA', inventedToken, 'invented.sqlite3', 'invented-token'].some(secret => bytes.includes(secret))).toBe(false);
      total += bytes.length;
    }
    expect(total).toBeLessThanOrEqual(524_288);
    for (const path of ['/', '/charts', '/history/', '/%68istory', '/api/v1/demo/chart-bars', '/src/history.ts', '/history.html']) {
      expect((await request.get(origin + path)).status()).toBe(404);
    }
    expect((await request.get(origin + '/history?x=1')).status()).toBe(400);
    expect((await request.get(origin + '/history', { headers: { Origin: 'https://foreign.invalid' } })).status()).toBe(400);
    expect((await request.get(origin + '/history', { headers: { Host: 'foreign.invalid' } })).status()).toBe(400);
    expect((await request.get(origin + api + 'symbols')).status()).toBe(401);
    expect((await request.get(origin + api + 'availability?' + new URLSearchParams(base))).status()).toBe(401);
    await page.goto(origin + '/history');
    await authorize(page);
    await expect(status(page)).toContainText('database contains no stored observations');
    await expect(button(page, 'Next symbol page')).toBeDisabled();
  });
});