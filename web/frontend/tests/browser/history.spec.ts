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
    if (url.origin !== origin || ![...historyAssets, '/api/v1/health', ...['symbols', 'series', 'bars'].map(p => api + p)].includes(url.pathname)) {
      violations.push('unexpected destination');
    }
    if (url.href.includes(inventedToken)) violations.push('token in URL');
    const bearer = request.headers().authorization;
    if (url.pathname.startsWith(api) ? !bearer : bearer) violations.push('incorrect header placement');
  });
  return { requests, violations };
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
    await expect(page.getByLabel('End date')).toHaveValue(new Date().toISOString().slice(0, 10));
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
    await series(page).selectOption({ label: daily });
    await expect(page.locator('#metadata')).toHaveText(daily);
    await dates(page, '2024-01-02', '2024-05-01');
    const wire = page.waitForResponse(r => new URL(r.url()).pathname === api + 'bars');
    await button(page, 'Load historical data').click();
    const response = await wire;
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

    await series(page).selectOption({ label: iex });
    await expect(page.locator('#observation')).toHaveText('No observation selected');
    await dates(page, '2024-05-01', '2024-05-01');
    await button(page, 'Load historical data').click();
    const lastDay = utcRange('2024-05-01', '2024-05-01');
    const [variant] = oracle({ series: { ...base, feed: 'iex' }, ...lastDay });
    await expect(cells).toHaveText(inspect(variant!));
    expect(inspect(variant!).slice(1).every(value => value.length === 19)).toBe(true);
    await series(page).selectOption({ label: daily.replace('2024-12-31', '2023-12-31') });
    await button(page, 'Load historical data').click();
    await expect(cells).toHaveText(inspect(oracle({ series: { ...base, asof: '2023-12-31' }, ...lastDay })[0]!));
    await dates(page, '1900-01-01', '1900-01-01');
    await button(page, 'Load historical data').click();
    await expect(status(page)).toContainText('No observations in the selected range');
    await expect(page.locator('#visible')).toHaveText('No visible dates');
    await expect(page.locator('#observation')).toHaveText('No observation selected');

    await button(page, 'Next symbol page').click();
    await selectSymbol(page, wideSymbol);
    await series(page).selectOption('0');
    await dates(page, '2020-01-01', '2023-01-01');
    await button(page, 'Load historical data').click();
    await expect(status(page)).toContainText('Narrow the database query range');
    await dates(page, '2020-01-02', '2023-01-01');
    const full = page.waitForResponse(r => new URL(r.url()).pathname === api + 'bars');
    await button(page, 'Load historical data').click();
    const fullResponse = await full;
    const wide = { provider: 'synthetic', feed: 'synthetic', symbol: wideSymbol, adjustment: 'dividend', timeframe: '1Day', currency: 'ZZZ', asof: '2024-12-31' } as const;
    const widest = oracle({ series: wide, ...utcRange('2020-01-02', '2023-01-01') });
    expect(widest).toHaveLength(1000);
    expect(await fullResponse.json()).toEqual({ schema_version: 1, series: wide, bars: widest });
    await expect(status(page)).toHaveText('1000 historical observations loaded');
    await expect(cells).toHaveText(inspect(widest.at(-1)!));

    await button(page, 'First symbol page').click();
    await selectSymbol(page, 'DAYCLASH');
    await series(page).selectOption('0');
    await dates(page, '2024-01-01', '2024-01-02');
    await button(page, 'Load historical data').click();
    await expect(status(page)).toContainText('multiple observations on the same UTC day');
    await selectSymbol(page, 'DATEEDGE');
    await series(page).selectOption('0');
    await dates(page, '0001-01-01', '1901-01-01');
    await button(page, 'Load historical data').click();
    await expect(page.locator('#visible')).toHaveText('0001-01-01 — 1901-01-01 UTC');
    await button(page, 'Lock').click();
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
    await series(page).selectOption({ label: daily });
    await dates(page, '2024-05-01', '2024-05-01');
    const barURL = `${origin}${api}bars?*`;
    const held = Promise.withResolvers<void>();
    const received = Promise.withResolvers<void>();
    const delivered = Promise.withResolvers<void>();
    await page.route(barURL, async route => {
      try {
        const old = await route.fetch({ maxRedirects: 0 });
        received.resolve();
        await held.promise;
        await route.fulfill({ response: old }).catch(() => undefined);
      } finally { delivered.resolve(); }
    }, { times: 1 });
    await button(page, 'Load historical data').click();
    try {
      await received.promise;
      await expect(status(page)).toContainText('Loading historical observations');
      await selectSymbol(page, 'TEST000');
      await series(page).selectOption('0');
      await button(page, 'Load historical data').click();
      await expect(status(page)).toHaveText('1 historical observations loaded');
    } finally { held.resolve(); }
    await delivered.promise;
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
    await series(page).selectOption({ label: daily });
    await stop();
    await button(page, 'Load historical data').click();
    await expect(status(page)).toContainText('service unavailable');
    await expect(page.locator('#connection')).toContainText('connection issue');
    expect(violations).toEqual([]);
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
    await page.goto(origin + '/history');
    await authorize(page);
    await expect(status(page)).toContainText('database contains no stored observations');
    await expect(button(page, 'Next symbol page')).toBeDisabled();
  });
});