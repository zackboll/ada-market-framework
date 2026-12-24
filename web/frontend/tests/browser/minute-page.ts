// SPDX-License-Identifier: Apache-2.0
// Page helpers shared by the one-minute browser suites.
import { expect } from '@playwright/test';
import type { Page, Route } from '@playwright/test';
import type { Bar } from '../../src/api/contracts.ts';
import { inventedToken } from './server.ts';

export const api = '/api/v1/history/';
export const day = { provider: 'alpaca', symbol: 'SYNTHA', feed: 'sip', adjustment: 'raw', timeframe: '1Day', currency: 'USD', asof: '2024-12-31' } as const;
export const minute = { ...day, timeframe: '1Min' } as const;
export const name = (symbol: string, timeframe = '1Min') => `alpaca | ${symbol} | sip | raw | ${timeframe} | USD | Asof 2024-12-31`;
export const shared = '2024-01-02T05:00:00Z';
export const status = (page: Page) => page.getByRole('status');
export const button = (page: Page, label: string) => page.getByRole('button', { name: label, exact: true });
export const cells = (page: Page) => page.locator('#observation td');
export const text = (bar: Bar) => [bar.timestamp, bar.open, bar.high, bar.low, bar.close, bar.volume];
export const load = (page: Page) => button(page, 'Load minute data');

export async function authorize(page: Page, token = inventedToken) {
  await page.getByLabel('Local history token').fill(token);
  await page.getByLabel('Local history token').press('Enter');
}

export async function choose(page: Page, symbol: string, timeframe = '1Min') {
  await page.getByLabel('Symbol', { exact: true }).selectOption(symbol);
  await expect(status(page)).toHaveText('Select a complete stored series.');
  await page.getByLabel('Complete series identity').selectOption({ label: name(symbol, timeframe) });
}

export async function range(page: Page, start: string, end: string) {
  await page.getByLabel('First label (UTC)').fill(start);
  await page.getByLabel('Last label (UTC)').fill(end);
}

export async function open(page: Page, origin: string) {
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

// Holds the first matching real response, or the given reply, until released.
export async function hold(page: Page, route: string, reply?: Parameters<Route['fulfill']>[0]) {
  const received = Promise.withResolvers<void>();
  const released = Promise.withResolvers<void>();
  const delivered = Promise.withResolvers<void>();
  await page.route(`**${api}${route}?*`, async handler => {
    try {
      const answer = reply ?? { response: await handler.fetch({ maxRedirects: 0 }) };
      received.resolve();
      await released.promise;
      await handler.fulfill(answer).catch(() => undefined);
    } finally { delivered.resolve(); }
  }, { times: 1 });
  return { received: received.promise, deliver: async () => { released.resolve(); await delivered.promise; } };
}

// Reads the inspector back from the last to the first loaded observation. The
// pointer may rest on the chart, where the crosshair has selected another row.
export async function walk(page: Page) {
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
export const displayed = (page: Page) => page.evaluate(() => {
  const content = (id: string) => document.getElementById(id)!.textContent;
  const value = (id: string) => (document.getElementById(id) as HTMLInputElement).value;
  return { inputs: [value('minute-start'), value('minute-end')], extent: content('extent'), jumps: content('jumps'),
    visible: content('visible'), row: content('observation'), note: content('observation-note'), series: content('inspected-series'),
    calculation: content('calculation'), legend: content('legend'), derived: content('derived') };
});

// Captures a window that has just loaded. The status is announced before the
// chart fits its viewport in the next animation frame, so the snapshot waits for
// the range that the fixture's first and last labels call for.
export async function loaded(page: Page, rows: number, first: string, last: string) {
  await expect(status(page)).toHaveText(`${rows} one-minute observations loaded`);
  await expect(page.locator('#visible')).toHaveText(`${first.replace('T', ' ')} — ${last.replace('T', ' ')} UTC`);
  const window = await displayed(page);
  expect(window.inputs).toEqual([first, last]);
  return window;
}

// Lets an ignored late response reach the page before its state is checked.
export const settle = (page: Page) => page.evaluate(() => new Promise<void>(done => requestAnimationFrame(() => setTimeout(done))));

export const refusal = (status: number, code: string) => ({ status, contentType: 'application/json',
  body: JSON.stringify({ error: { code, message: 'Invented.' } }) });

export const none = 'No observation selected';
export async function expectCleared(page: Page) {
  await expect(page.locator('#observation')).toHaveText(none);
  for (const id of ['availability', 'extent', 'jumps', 'observation-note', 'inspected-series', 'calculation', 'legend', 'derived']) {
    await expect(page.locator('#' + id)).toBeEmpty();
  }
  await expect(page.locator('#visible')).toHaveText('No visible dates');
  await expect(page.locator('#minute-query')).toBeHidden();
  for (const id of ['minute-start', 'minute-end']) await expect(page.locator('#' + id)).toHaveValue('');
  for (const id of ['minute-load', 'minute-previous', 'minute-next', 'minute-latest']) await expect(page.locator('#' + id)).toBeDisabled();
  await expect(button(page, 'Retry availability')).toBeHidden();
}
