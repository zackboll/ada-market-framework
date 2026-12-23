// SPDX-License-Identifier: Apache-2.0
import { expect, test } from '@playwright/test';
import type { Page } from '@playwright/test';
import type { Bar } from '../../src/api/contracts.ts';
import { pane, pixels } from './chart.ts';
import { inventedToken, withHistory } from './server.ts';

const api = '/api/v1/history/';
const day = { provider: 'alpaca', symbol: 'SYNTHA', feed: 'sip', adjustment: 'raw', timeframe: '1Day', currency: 'USD', asof: '2024-12-31' } as const;
const minute = { ...day, timeframe: '1Min' } as const;
const name = (symbol: string, timeframe = '1Min') => `alpaca | ${symbol} | sip | raw | ${timeframe} | USD | Asof 2024-12-31`;
const shared = '2024-01-02T05:00:00Z';
const status = (page: Page) => page.getByRole('status');
const button = (page: Page, label: string) => page.getByRole('button', { name: label, exact: true });
const cells = (page: Page) => page.locator('#observation td');
const text = (bar: Bar) => [bar.timestamp, bar.open, bar.high, bar.low, bar.close, bar.volume];
const load = (page: Page) => button(page, 'Load minute data');

async function authorize(page: Page, token = inventedToken) {
  await page.getByLabel('Local history token').fill(token);
  await page.getByLabel('Local history token').press('Enter');
}

async function choose(page: Page, symbol: string, timeframe = '1Min') {
  await page.getByLabel('Symbol', { exact: true }).selectOption(symbol);
  await expect(status(page)).toHaveText('Select a complete stored series.');
  await page.getByLabel('Complete series identity').selectOption({ label: name(symbol, timeframe) });
}

async function range(page: Page, start: string, end: string) {
  await page.getByLabel('First label (UTC)').fill(start);
  await page.getByLabel('Last label (UTC)').fill(end);
}

async function open(page: Page, origin: string) {
  const requests: URL[] = [];
  const violations: string[] = [];
  page.on('pageerror', error => violations.push(`page error ${error.message}`));
  page.on('request', request => {
    const url = new URL(request.url());
    requests.push(url);
    if (url.origin !== origin || request.method() !== 'GET') violations.push(`unexpected request ${request.method()} ${url.origin}`);
    if (url.href.includes(inventedToken)) violations.push('token in URL');
  });
  await page.goto(origin + '/history');
  await authorize(page);
  await expect(page.locator('#connection')).toHaveText('Local history API · unlocked');
  return { requests, violations };
}

// Holds the first matching real response until released.
async function hold(page: Page, route: string) {
  const received = Promise.withResolvers<void>();
  const released = Promise.withResolvers<void>();
  const delivered = Promise.withResolvers<void>();
  await page.route(`**${api}${route}?*`, async handler => {
    try {
      const response = await handler.fetch({ maxRedirects: 0 });
      received.resolve();
      await released.promise;
      await handler.fulfill({ response }).catch(() => undefined);
    } finally { delivered.resolve(); }
  }, { times: 1 });
  return { received: received.promise, deliver: async () => { released.resolve(); await delivered.promise; } };
}

// Reads the inspector back from the last to the first loaded observation. The
// pointer may rest on the chart, where the crosshair has selected another row.
async function walk(page: Page) {
  await page.mouse.move(0, 0);
  return page.evaluate(() => {
    const previous = document.getElementById('previous') as HTMLButtonElement;
    const next = document.getElementById('next') as HTMLButtonElement;
    const read = () => Array.from(document.querySelectorAll('#observation td'), cell => cell.textContent);
    while (!next.disabled) next.click();
    const rows = [read()];
    while (!previous.disabled) { previous.click(); rows.unshift(read()); }
    return rows;
  });
}

// Everything that describes the window on display. It must change as a whole.
const displayed = (page: Page) => page.evaluate(() => {
  const content = (id: string) => document.getElementById(id)!.textContent;
  const value = (id: string) => (document.getElementById(id) as HTMLInputElement).value;
  return { inputs: [value('minute-start'), value('minute-end')], extent: content('extent'), jumps: content('jumps'),
    visible: content('visible'), row: content('observation'), note: content('observation-note'), series: content('inspected-series') };
});

// Captures a window that has just loaded. The status is announced before the
// chart fits its viewport in the next animation frame, so the snapshot waits for
// the range that the fixture's first and last labels call for.
async function loaded(page: Page, rows: number, first: string, last: string) {
  await expect(status(page)).toHaveText(`${rows} one-minute observations loaded`);
  await expect(page.locator('#visible')).toHaveText(`${first.replace('T', ' ')} — ${last.replace('T', ' ')} UTC`);
  const window = await displayed(page);
  expect(window.inputs).toEqual([first, last]);
  return window;
}

// Lets an ignored late response reach the page before its state is checked.
const settle = (page: Page) => page.evaluate(() => new Promise<void>(done => requestAnimationFrame(() => setTimeout(done))));

const refusal = (status: number, code: string) => ({ status, contentType: 'application/json',
  body: JSON.stringify({ error: { code, message: 'Invented.' } }) });

const none = 'No observation selected';
async function expectCleared(page: Page) {
  await expect(page.locator('#observation')).toHaveText(none);
  for (const id of ['availability', 'extent', 'jumps', 'observation-note', 'inspected-series']) {
    await expect(page.locator('#' + id)).toBeEmpty();
  }
  await expect(page.locator('#visible')).toHaveText('No visible dates');
  await expect(page.locator('#minute-query')).toBeHidden();
  for (const id of ['minute-start', 'minute-end']) await expect(page.locator('#' + id)).toHaveValue('');
  for (const id of ['minute-load', 'minute-previous', 'minute-next', 'minute-latest']) await expect(page.locator('#' + id)).toBeDisabled();
  await expect(button(page, 'Retry availability')).toBeHidden();
}

const axes: string[] = [];
for (const timezoneId of ['America/New_York', 'Asia/Kolkata']) test.describe(timezoneId, () => {
  test.use({ timezoneId });
  test('388 of 390 consecutive labels: exact inspector, visible gaps, UTC axis and local viewport', async ({ page }, info) => {
    await withHistory('minute', async ({ origin, oracle }) => {
      const { requests, violations } = await open(page, origin);
      const wire = page.waitForResponse(r => new URL(r.url()).pathname === api + 'minute-bars');
      await choose(page, 'SESSION');
      const response = await wire;
      await expect(status(page)).toHaveText('388 one-minute observations loaded');
      const session = { ...minute, symbol: 'SESSION' };
      const bounds = { start: '2024-01-03T14:30:00Z', end: '2024-01-03T20:59:00Z' };
      const expected = oracle({ series: session, ...bounds });
      expect(expected).toHaveLength(388);
      expect(Object.fromEntries(new URL(response.url()).searchParams)).toEqual({ ...session, ...bounds });
      expect(await response.json()).toEqual({ schema_version: 1, series: session, interval_seconds: 60, bars: expected });
      await expect(page.locator('#metadata')).toHaveText(name('SESSION'));
      await expect(page.locator('#inspected-series')).toHaveText(name('SESSION'));
      await expect(page.locator('#availability')).toContainText('388 observations · 2024-01-03T14:30:00Z — 2024-01-03T20:59:00Z');
      await expect(page.locator('#extent')).toContainText('Requested UTC labels: 2024-01-03T14:30:00Z — 2024-01-03T20:59:00Z (inclusive)');
      await expect(page.locator('#extent')).toContainText('last interval ends 2024-01-03T21:00:00Z');
      await expect(page.getByLabel('First label (UTC)')).toHaveValue('2024-01-03T14:30');
      await expect(page.locator('#visible')).toHaveText('2024-01-03 14:30 — 2024-01-03 20:59 UTC');
      await expect(page.locator('#jumps')).toContainText('2 time jumps');
      await expect(page.locator('#jumps')).toContainText('2024-01-03T16:09:00Z → 2024-01-03T16:11:00Z (1 minute label not stored)');
      await expect(page.locator('#jumps')).toContainText('2024-01-03T18:39:00Z → 2024-01-03T18:41:00Z (1 minute label not stored)');
      await expect(page.locator('#studies')).toBeHidden();
      await expect(page.locator('#minute-query')).toContainText('Technical indicators are unavailable here');

      const rows = await walk(page);
      expect(rows).toEqual(expected.map(text));
      const labels = rows.map(row => row[0]);
      expect([labels[0], labels.at(-1)]).toEqual([bounds.start, bounds.end]);
      for (const [before, missing, after] of [['16:09', '16:10', '16:11'], ['18:39', '18:40', '18:41']]) {
        const index = labels.indexOf(`2024-01-03T${before}:00Z`);
        expect(labels[index + 1]).toBe(`2024-01-03T${after}:00Z`);
        expect(labels).not.toContain(`2024-01-03T${missing}:00Z`);
      }
      await expect(page.locator('#observation-note')).toContainText('Observation 1 of 388.');
      await button(page, 'Next observation').focus();
      await page.keyboard.press('Enter');
      await expect(cells(page)).toHaveText(text(expected[1]!));
      await expect(page.locator('#observation-note')).toContainText('interval end 2024-01-03T14:32:00Z, excluded. Publication time is not stored.');
      await expect(page.locator('#keyboard-status')).toContainText('Selected 2024-01-03T14:31:00Z');

      const price = pane(page, 0);
      for (const canvas of [price, pane(page, 2)]) {
        await expect.poll(async () => (await pixels(canvas)).rising).toBeGreaterThan(10);
        await expect.poll(async () => (await pixels(canvas)).falling).toBeGreaterThan(10);
      }
      // The axis is painted text. Identical pixels show that no label
      // depends on the browser's time zone; the screenshot shows the text.
      await page.mouse.move(0, 0);
      axes.push(await page.locator('#chart table tr').last().locator('canvas').first()
        .evaluate(node => (node as HTMLCanvasElement).toDataURL()));
      expect(new Set(axes).size).toBe(1);

      const count = requests.length;
      await price.scrollIntoViewIfNeeded();
      const box = (await price.boundingBox())!;
      await page.mouse.move(box.x + box.width * .4, box.y + box.height * .5);
      const hovered = (await cells(page).allTextContents())[0]!;
      expect(labels).toContain(hovered);
      expect(hovered > '2024-01-03T16:00:00Z' && hovered < '2024-01-03T18:00:00Z').toBe(true);
      await page.mouse.wheel(0, -500);
      await expect(page.locator('#visible')).not.toHaveText('2024-01-03 14:30 — 2024-01-03 20:59 UTC');
      const zoomed = await page.locator('#visible').innerText();
      await page.mouse.down();
      await page.mouse.move(box.x + box.width * .6, box.y + box.height * .5, { steps: 8 });
      await page.mouse.up();
      await expect(page.locator('#visible')).not.toHaveText(zoomed);
      await button(page, 'Last 60 rows').click();
      await expect(page.locator('#visible')).toHaveText('2024-01-03 20:00 — 2024-01-03 20:59 UTC');
      await expect(button(page, '1 month')).toBeHidden();
      await button(page, 'All / Fit').click();
      await expect(page.locator('#visible')).toHaveText('2024-01-03 14:30 — 2024-01-03 20:59 UTC');
      expect(requests).toHaveLength(count);
      await page.mouse.move(0, 0);
      await page.screenshot({ path: info.outputPath('minute-desktop.png'), fullPage: true });
      await page.setViewportSize({ width: 390, height: 780 });
      await expect.poll(async () => (await price.boundingBox())?.width ?? 1000).toBeLessThan(390);
      expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(390);
      await button(page, 'All / Fit').click();
      await expect(page.locator('#visible')).toHaveText('2024-01-03 14:30 — 2024-01-03 20:59 UTC');
      await page.screenshot({ path: info.outputPath('minute-narrow.png'), fullPage: true });
      expect(violations).toEqual([]);
    });
  });
});

test('one label in both timeframes keeps its own values and identity in both directions', async ({ page }) => {
  await withHistory('minute', async ({ origin, oracle }) => {
    const { requests, violations } = await open(page, origin);
    const at = { start: shared, end: shared };
    const [dailyBar] = oracle({ series: day, ...at });
    const [minuteBar] = oracle({ series: minute, ...at });
    expect(dailyBar!.close).toBe('110.00000003');
    expect(minuteBar!.close).toBe('41.00000007');
    const select = (timeframe: string) => page.getByLabel('Complete series identity').selectOption({ label: name('SYNTHA', timeframe) });
    const shows = async (timeframe: string) => {
      const isMinute = timeframe === '1Min';
      await expect(status(page)).toHaveText(isMinute ? '1 one-minute observations loaded' : '1 historical observations loaded');
      await expect(cells(page)).toHaveText(text(isMinute ? minuteBar! : dailyBar!));
      await expect(page.locator('#inspected-series')).toHaveText(name('SYNTHA', timeframe));
      await expect(page.locator('#visible')).toHaveText(isMinute ? '2024-01-02 05:00 — 2024-01-02 05:00 UTC' : '2024-01-02 — 2024-01-02 UTC');
      await expect(page.locator('#studies')).toBeVisible({ visible: !isMinute });
      await expect(page.locator('#minute-query')).toBeVisible({ visible: isMinute });
    };
    await choose(page, 'SYNTHA', '1Day');
    await shows('1Day');
    // Applied daily studies neither reach minute data nor get lost.
    await page.locator('#studies summary').click();
    await button(page, 'Add indicator').click();
    await button(page, 'Apply indicators').click();
    await expect(page.locator('#derived')).toContainText('Not ready');
    await select('1Min');
    await shows('1Min');
    await expect(page.locator('#derived')).toBeEmpty();
    await expect(page.locator('#legend')).toBeEmpty();
    await select('1Day');
    await shows('1Day');
    await expect(page.locator('#observation-note')).toBeEmpty();
    await expect(page.locator('#jumps')).toBeEmpty();
    await expect(page.locator('#derived')).toContainText('Not ready');

    // Rapid switches: whichever response arrives late, the selection wins.
    for (const [route, from, to] of [['minute-availability', '1Min', '1Day'], ['minute-bars', '1Min', '1Day'],
      ['availability', '1Day', '1Min'], ['analysis', '1Day', '1Min']] as const) {
      await select(to);
      await shows(to);
      const late = await hold(page, route);
      await select(from);
      await late.received;
      await select(to);
      await late.deliver();
      await shows(to);
    }
    expect(requests.some(url => url.pathname === api + 'analysis' && url.searchParams.get('timeframe') !== '1Day')).toBe(false);
    expect(violations).toEqual([]);
  });
});

test('windows, limits, midnight, extended hours, sparse, empty and one-quantum values', async ({ page }) => {
  await withHistory('minute', async ({ origin, oracle }) => {
    const { requests, violations } = await open(page, origin);
    const visible = page.locator('#visible');
    await choose(page, 'CROWDED');
    await expect(status(page)).toHaveText('1000 one-minute observations loaded');
    await expect(page.locator('#availability')).toContainText('1001 observations');
    await expect(page.getByLabel('First label (UTC)')).toHaveValue('2024-03-05T00:01');
    await button(page, 'Load preceding window').focus();
    await page.keyboard.press('Enter');
    await expect(status(page)).toHaveText('1 one-minute observations loaded');
    await expect(cells(page).first()).toHaveText('2024-03-05T00:00:00Z');
    await expect(button(page, 'Load preceding window')).toBeFocused();
    await page.keyboard.press('Enter');
    await expect(status(page)).toHaveText('No stored observations precede the current window.');
    await expect(cells(page).first()).toHaveText('2024-03-05T00:00:00Z');
    await button(page, 'Load following window').click();
    await expect(status(page)).toHaveText('1000 one-minute observations loaded');
    await button(page, 'Load following window').click();
    await expect(status(page)).toHaveText('No stored observations follow the current window.');
    await expect(cells(page).first()).toHaveText('2024-03-05T16:40:00Z');
    await range(page, '2024-03-05T00:00', '2024-03-05T16:40');
    await expect(page.locator('#observation')).toHaveText('No observation selected');
    await load(page).click();
    await expect(status(page)).toContainText('More than 1,000 observations match');
    await expect(page.locator('#observation')).toHaveText('No observation selected');
    await expect(button(page, 'Load preceding window')).toBeDisabled();
    await button(page, 'Load latest window').click();
    await expect(status(page)).toHaveText('1000 one-minute observations loaded');

    await choose(page, 'THOUSAND');
    await expect(status(page)).toHaveText('1000 one-minute observations loaded');
    await page.setViewportSize({ width: 390, height: 780 });
    await expect.poll(async () => (await pane(page, 0).boundingBox())?.width ?? 1000).toBeLessThan(390);
    await button(page, 'All / Fit').click();
    await expect(visible).toHaveText('2024-03-04 04:00 — 2024-03-04 20:39 UTC');
    await page.setViewportSize({ width: 1320, height: 940 });

    await choose(page, 'MIDNIGHT');
    await expect(status(page)).toHaveText('4 one-minute observations loaded');
    await expect(visible).toHaveText('2024-02-28 23:58 — 2024-02-29 00:01 UTC');
    await expect(page.locator('#jumps')).toHaveText('No time jumps between loaded observations.');
    expect((await walk(page)).map(row => row[0])).toEqual(['2024-02-28T23:58:00Z', '2024-02-28T23:59:00Z', '2024-02-29T00:00:00Z', '2024-02-29T00:01:00Z']);
    await range(page, '2024-02-28T23:59', '2024-02-29T00:00');
    await load(page).click();
    await expect(status(page)).toHaveText('2 one-minute observations loaded');
    await range(page, '2024-02-29T03:00', '2024-02-29T04:00');
    await load(page).click();
    await expect(status(page)).toContainText('No observations in the selected range');
    await expect(page.locator('#extent')).toHaveText('Requested UTC labels: 2024-02-29T03:00:00Z — 2024-02-29T04:00:00Z (inclusive) · Loaded: none');
    await button(page, 'Load preceding window').click();
    await expect(status(page)).toHaveText('4 one-minute observations loaded');
    const count = requests.length;
    await range(page, '2024-02-29T00:01', '2024-02-28T23:58');
    await load(page).click();
    await expect(status(page)).toContainText('Enter valid whole UTC minutes');
    expect(requests).toHaveLength(count);

    for (const [symbol, rows, jump] of [['EXTENDED', 4, '2024-01-04T14:30:00Z → 2024-01-05T00:59:00Z'],
      ['SPARSE', 3, '2021-03-01T15:00:00Z → 2022-07-05T13:31:00Z']] as const) {
      await choose(page, symbol);
      await expect(status(page)).toHaveText(`${rows} one-minute observations loaded`);
      await expect(page.locator('#jumps')).toContainText(jump);
      expect(await walk(page)).toHaveLength(rows);
    }
    await choose(page, 'QUANTUM');
    await expect(status(page)).toHaveText('2 one-minute observations loaded');
    const quantum = await walk(page);
    expect(quantum).toEqual(oracle({ series: { ...minute, symbol: 'QUANTUM' }, start: '2024-04-01T14:30:00Z', end: '2024-04-01T14:31:00Z' }).map(text));
    expect(quantum.map(row => row[4])).toEqual(['0.00000100', '0.00000101']);
    await choose(page, 'BADSECOND');
    await expect(status(page)).toContainText('service unavailable');
    await expect(button(page, 'Retry availability')).toBeVisible();
    expect(violations).toEqual([]);
  });
});

test('Lock, 401, wrong token, busy database and restarts own minute state', async ({ page }) => {
  await withHistory('minute', async ({ origin, busy, restart }) => {
    const { requests, violations } = await open(page, origin);
    const cleared = async () => {
      await expect(page.locator('#observation')).toHaveText('No observation selected');
      for (const id of ['availability', 'extent', 'jumps', 'observation-note']) await expect(page.locator('#' + id)).toBeEmpty();
      await expect(page.locator('#minute-query')).toBeHidden();
      await expect(page.locator('#minute-start')).toHaveValue('');
    };
    for (const route of ['minute-availability', 'minute-bars']) {
      const late = await hold(page, route);
      await choose(page, 'SESSION');
      await late.received;
      await button(page, 'Lock').click();
      await late.deliver();
      await expect(status(page)).toContainText('Locked');
      await cleared();
      await authorize(page);
      await expect(page.getByLabel('Symbol', { exact: true })).toBeEnabled();
    }
    await choose(page, 'SESSION');
    await expect(status(page)).toContainText('388');
    await busy(async () => {
      await load(page).click();
      await expect(status(page)).toContainText('database is busy');
    });
    await load(page).click();
    await expect(status(page)).toContainText('388');
    // An obsolete 401 is ignored; a current one locks.
    const obsolete = Promise.withResolvers<void>();
    const answered = Promise.withResolvers<void>();
    await page.route(`**${api}minute-bars?*`, async route => {
      await obsolete.promise;
      await route.fulfill({ status: 401 }).catch(() => undefined);
      answered.resolve();
    }, { times: 1 });
    const sent = page.waitForRequest(request => request.url().includes('minute-bars'));
    await load(page).click();
    await sent;
    await choose(page, 'MIDNIGHT');
    obsolete.resolve();
    await answered.promise;
    await expect(status(page)).toHaveText('4 one-minute observations loaded');
    await page.route(`**${api}minute-availability?*`, route => route.fulfill({ status: 401 }), { times: 1 });
    await button(page, 'Load preceding window').click();
    await expect(status(page)).toContainText('Unauthorized');
    await cleared();
    await authorize(page, 'f'.repeat(64));
    await expect(status(page)).toContainText('Unauthorized');

    // Restarted without the opt-in while the page still offers minute data.
    await authorize(page);
    await choose(page, 'SESSION');
    await expect(status(page)).toContainText('388');
    await restart(false);
    await load(page).click();
    await expect(status(page)).toContainText('not enabled by the operator');
    await expect(page.locator('#observation')).toHaveText('No observation selected');
    await button(page, 'Lock').click();
    await authorize(page);
    await page.getByLabel('Symbol', { exact: true }).selectOption('SESSION');
    const count = requests.length + 1;
    await page.getByLabel('Complete series identity').selectOption({ label: name('SESSION') + ' (unsupported timeframe)' });
    await expect(status(page)).toContainText('Unsupported timeframe');
    expect(requests.length).toBeLessThanOrEqual(count);
    await restart(true);
    await button(page, 'First symbol page').click();
    await choose(page, 'SESSION');
    await expect(status(page)).toContainText('388');
    expect(await page.context().cookies()).toEqual([]);
    expect(await page.evaluate(async () => [localStorage.length, sessionStorage.length, (await indexedDB.databases()).length,
      (await caches.keys()).length, location.search + location.hash])).toEqual([0, 0, 0, 0, '']);
    expect(violations).toEqual([]);
  });
});

test('a window stays whole until its replacement has loaded', async ({ page }) => {
  await withHistory('minute', async ({ origin }) => {
    const { violations } = await open(page, origin);
    const preceding = button(page, 'Load preceding window');
    const following = button(page, 'Load following window');
    const loadedLatest = () => loaded(page, 1000, '2024-03-05T00:01', '2024-03-05T16:40');
    await choose(page, 'CROWDED');
    const latest = await loadedLatest();
    expect(latest.visible).toBe('2024-03-05 00:01 — 2024-03-05 16:40 UTC');

    // Preceding, then following before the preceding bars arrive.
    let late = await hold(page, 'minute-bars');
    await preceding.focus();
    await page.keyboard.press('Enter');
    await late.received;
    expect(await displayed(page)).toEqual(latest);
    await following.focus();
    await page.keyboard.press('Enter');
    await expect(status(page)).toHaveText('No stored observations follow the current window.');
    expect(await displayed(page)).toEqual(latest);
    await late.deliver();
    await settle(page);
    await expect(status(page)).toHaveText('No stored observations follow the current window.');
    expect(await displayed(page)).toEqual(latest);
    await expect(following).toBeFocused();

    // The mirror image, from the single earliest row.
    await preceding.click();
    const earliest = await loaded(page, 1, '2024-03-05T00:00', '2024-03-05T00:00');
    late = await hold(page, 'minute-bars');
    await following.click();
    await late.received;
    expect(await displayed(page)).toEqual(earliest);
    await preceding.click();
    await expect(status(page)).toHaveText('No stored observations precede the current window.');
    await late.deliver();
    await settle(page);
    expect(await displayed(page)).toEqual(earliest);
    await following.click();
    expect(await loadedLatest()).toEqual(latest);

    // A repeated click repeats the pending step; it neither skips a window
    // nor lets the superseded reply through.
    const loadedLast = () => loaded(page, 1000, '2024-03-11T16:41', '2024-03-12T09:20');
    await choose(page, 'PAGED');
    const last = await loadedLast();
    for (const route of ['minute-availability', 'minute-bars']) {
      late = await hold(page, route);
      await preceding.click();
      await late.received;
      expect(await displayed(page)).toEqual(last);
      await preceding.click();
      const middle = await loaded(page, 1000, '2024-03-11T00:01', '2024-03-11T16:40');
      await late.deliver();
      await settle(page);
      expect(await displayed(page)).toEqual(middle);
      late = await hold(page, route);
      await following.click();
      await late.received;
      expect(await displayed(page)).toEqual(middle);
      await following.click();
      expect(await loadedLast()).toEqual(last);
      await late.deliver();
      await settle(page);
      expect(await displayed(page)).toEqual(last);
    }
    expect(violations).toEqual([]);
  });
});

test('failed and abandoned replacements keep or clear a window as a whole', async ({ page }) => {
  await withHistory('minute', async ({ origin }) => {
    const { violations } = await open(page, origin);
    const preceding = button(page, 'Load preceding window');
    const loadedLast = () => loaded(page, 1000, '2024-03-11T16:41', '2024-03-12T09:20');
    await choose(page, 'PAGED');
    const last = await loadedLast();
    for (const route of ['minute-bars', 'minute-availability']) {
      for (const [reply, diagnostic] of [[refusal(503, 'database_busy'), 'database is busy'], [refusal(500, 'database_failure'), 'service unavailable'],
        [refusal(400, 'result_limit'), 'More than 1,000'], [{ status: 200, contentType: 'application/json', body: '{}' }, 'Malformed']] as const) {
        await page.route(`**${api}${route}?*`, handler => handler.fulfill(reply), { times: 1 });
        await preceding.focus();
        await page.keyboard.press('Enter');
        await expect(status(page)).toContainText(diagnostic);
        expect(await displayed(page)).toEqual(last);
        await expect(status(page)).toContainText('The last loaded window is still shown.');
        await expect(preceding).toBeFocused();
        await expect(button(page, 'Load following window')).toBeEnabled();
      }
    }
    // The anchor survived too: the next step continues from the same window.
    await page.keyboard.press('Enter');
    await expect(page.getByLabel('Last label (UTC)')).toHaveValue('2024-03-11T16:40');
    await expect(status(page)).toHaveText('1000 one-minute observations loaded');

    // Explicit edits still clear the window at once, and an empty range that
    // loads successfully is a window of its own.
    let late = await hold(page, 'minute-bars');
    await preceding.click();
    await late.received;
    await range(page, '2024-03-13T00:00', '2024-03-13T00:05');
    await expect(page.locator('#observation')).toHaveText(none);
    await expect(page.locator('#extent')).toBeEmpty();
    await expect(preceding).toBeDisabled();
    await late.deliver();
    await settle(page);
    expect((await displayed(page)).inputs).toEqual(['2024-03-13T00:00', '2024-03-13T00:05']);
    await expect(page.locator('#observation')).toHaveText(none);
    await load(page).click();
    await expect(status(page)).toContainText('No observations in the selected range');
    await expect(page.locator('#visible')).toHaveText('No visible dates');
    const vacant = await displayed(page);
    expect(vacant.extent).toContain('Loaded: none');
    await button(page, 'Load following window').click();
    await expect(status(page)).toHaveText('No stored observations follow the current window.');
    expect(await displayed(page)).toEqual(vacant);
    await preceding.click();
    expect(await loadedLast()).toEqual(last);

    // Another series or Lock discards the window and its pending replacement.
    for (const route of ['minute-availability', 'minute-bars']) {
      late = await hold(page, route);
      await preceding.click();
      await late.received;
      await choose(page, 'MIDNIGHT');
      const other = await loaded(page, 4, '2024-02-28T23:58', '2024-02-29T00:01');
      await late.deliver();
      await settle(page);
      expect(await displayed(page)).toEqual(other);
      await choose(page, 'PAGED');
      await expect(status(page)).toHaveText('1000 one-minute observations loaded');
      late = await hold(page, route);
      await preceding.click();
      await late.received;
      await button(page, 'Lock').click();
      await expectCleared(page);
      await late.deliver();
      await settle(page);
      await expectCleared(page);
      await expect(status(page)).toContainText('Locked');
      await authorize(page);
      await choose(page, 'PAGED');
      await expect(status(page)).toHaveText('1000 one-minute observations loaded');
    }
    expect(violations).toEqual([]);
  });
});

test('withdrawing minute history clears it, keeps daily history and needs a fresh symbol page to return', async ({ page }) => {
  await withHistory('minute', async ({ origin, restart }) => {
    const { requests, violations } = await open(page, origin);
    const choices = page.getByLabel('Complete series identity');
    const offered = () => choices.locator('option').allTextContents();
    const unsupported = name('SYNTHA') + ' (unsupported timeframe)';
    for (const trigger of ['Load minute data', 'Load preceding window', 'Load latest window']) {
      await choose(page, 'SYNTHA');
      await expect(status(page)).toHaveText('1 one-minute observations loaded');
      await expect(page.locator('#availability')).toContainText('1 observations');
      expect(await offered()).toEqual(['Select a series', name('SYNTHA', '1Day'), name('SYNTHA')]);
      await restart(false);
      await button(page, trigger).click();
      await expect(status(page)).toContainText('not enabled by the operator');
      await expectCleared(page);
      await expect(choices).toBeFocused();
      expect(await offered()).toEqual(['Select a series', name('SYNTHA', '1Day'), unsupported]);
      await expect(page.locator('#connection')).toHaveText('Local history API · unlocked');

      // The same token and the same list still open daily history.
      await choices.selectOption({ label: name('SYNTHA', '1Day') });
      await expect(status(page)).toHaveText('1 historical observations loaded');
      await expect(cells(page).first()).toHaveText(shared);
      const count = requests.length;
      await choices.selectOption({ label: unsupported });
      await expect(status(page)).toContainText('Unsupported timeframe');
      await expectCleared(page);

      // Enabled again on the server: nothing changes before a symbol page says so.
      await restart(true);
      await choices.selectOption({ label: name('SYNTHA', '1Day') });
      await expect(status(page)).toHaveText('1 historical observations loaded');
      expect(await offered()).toContain(unsupported);
      expect(requests.slice(count).some(url => url.pathname.includes('/minute-'))).toBe(false);
      await button(page, 'First symbol page').click();
      await expect(status(page)).toHaveText('Select a symbol to discover its stored series.');
    }

    // A 403 for an abandoned request says nothing about the current state.
    await choose(page, 'SYNTHA');
    for (const route of ['minute-availability', 'minute-bars']) {
      await expect(status(page)).toHaveText('1 one-minute observations loaded');
      const sent = Promise.withResolvers<void>();
      const released = Promise.withResolvers<void>();
      const answered = Promise.withResolvers<void>();
      await page.route(`**${api}${route}?*`, async handler => {
        sent.resolve();
        await released.promise;
        await handler.fulfill(refusal(403, 'minute_history_disabled')).catch(() => undefined);
        answered.resolve();
      }, { times: 1 });
      await button(page, route === 'minute-bars' ? 'Load minute data' : 'Load latest window').click();
      await sent.promise;
      await choices.selectOption({ label: name('SYNTHA', '1Day') });
      released.resolve();
      await answered.promise;
      await settle(page);
      await expect(status(page)).toHaveText('1 historical observations loaded');
      expect(await offered()).toContain(name('SYNTHA'));
      await choices.selectOption({ label: name('SYNTHA') });
    }
    await expect(status(page)).toHaveText('1 one-minute observations loaded');
    expect(violations).toEqual([]);
  });
});

test('a series with a label off the minute grid inside its extent is refused', async ({ page }) => {
  await withHistory('minute', async ({ origin }) => {
    const { requests, violations } = await open(page, origin);
    for (const symbol of ['INTERIORA', 'INTERIORB']) {
      await choose(page, symbol);
      await expect(status(page)).toContainText('service unavailable');
      await expect(page.locator('#observation')).toHaveText(none);
      await expect(page.locator('#availability')).toBeEmpty();
      await expect(button(page, 'Retry availability')).toBeVisible();
    }
    expect(requests.some(url => url.pathname === api + 'minute-bars')).toBe(false);
    expect(violations).toEqual([]);
  });
});
