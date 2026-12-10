// SPDX-License-Identifier: Apache-2.0
import { expect } from '@playwright/test';
import type { Locator, Page } from '@playwright/test';
import { test } from './server.ts';
import { decodeChartBars } from '../../src/api/contracts.ts';

const chartPath = '/api/v1/demo/chart-bars';
const healthPath = '/api/v1/health';
const allowed = new Set(['/charts', '/charts-assets/terminal.css', '/charts-assets/terminal.js', healthPath, chartPath]);
const pixels = (canvas: Locator) => canvas.evaluate(node => {
  if (!(node instanceof HTMLCanvasElement)) throw new Error('Expected canvas');
  const { width, height } = node;
  const data = node.getContext('2d')?.getImageData(0, 0, width, height).data;
  if (!data) return { rising: 0, falling: 0, right: -1 };
  let rising = 0;
  let falling = 0;
  let right = -1;
  for (let offset = 0; offset < data.length; offset += 4) {
    const r = data[offset], g = data[offset + 1], b = data[offset + 2], a = data[offset + 3];
    if (a === 255 && ((r === 54 && g === 200 && b === 163) || (r === 244 && g === 123 && b === 132))) {
      if (r === 54) rising++; else falling++;
      right = Math.max(right, (offset / 4) % width);
    }
  }
  return { rising, falling, right };
});

function pane(page: Page, row: number) {
  // Pinned library: first canvas in the plot cell is its data layer, not the overlay or scale.
  return page.locator('#chart table tr').nth(row).locator('td').nth(1).locator('canvas').first();
}

async function watch(page: Page, origin: string, errors: string[]) {
  const requests: string[] = [];
  const forbidden: string[] = [];
  page.on('pageerror', error => errors.push(error.message));
  page.on('console', message => { if (message.type() === 'error') errors.push(message.text()); });
  await page.addInitScript(() => {
    window.addEventListener('securitypolicyviolation', e => console.error(`CSP violation: ${e.violatedDirective}`));
  });
  await page.context().route('**/*', route => {
    const url = new URL(route.request().url());
    requests.push(url.pathname);
    if (url.origin === origin && allowed.has(url.pathname)) return route.fallback();
    forbidden.push(url.href);
    return route.abort();
  });
  return { requests, forbidden };
}

test('production panes render exact-bar inspection, range, zoom, pan, resize and volume toggle', async ({ page, terminalOrigin }, info) => {
  const errors: string[] = [];
  const { requests, forbidden } = await watch(page, terminalOrigin, errors);
  const wire = page.waitForResponse(response => new URL(response.url()).pathname === chartPath);
  await page.goto(`${terminalOrigin}/charts`);
  const response = await wire;
  expect(response.ok()).toBe(true);
  const { bars } = decodeChartBars(await response.json());
  await expect(page.getByRole('heading', { name: 'Ada Market Terminal' })).toBeVisible();
  await expect(page.locator('#connection')).toContainText('connected');
  await expect(page.getByRole('status')).toHaveText('252 synthetic observations');
  await expect(page.getByText('SYNTHETIC DATA')).toBeVisible();
  await expect(page.getByRole('link', { name: 'TradingView, Inc.' })).toHaveAttribute('href', 'https://www.tradingview.com/');
  const visible = page.locator('#visible');
  const all = '2024-01-02 — 2024-12-18 UTC';
  await expect(visible).toHaveText(all);
  const price = pane(page, 0);
  const volume = pane(page, 2); // A separator row sits between the two plot rows.
  await expect.poll(async () => (await pixels(price)).rising).toBeGreaterThan(20);
  await expect.poll(async () => (await pixels(price)).falling).toBeGreaterThan(20);
  await expect.poll(async () => (await pixels(volume)).rising).toBeGreaterThan(100);
  await expect.poll(async () => (await pixels(volume)).falling).toBeGreaterThan(100);

  await page.getByRole('button', { name: '1 month', exact: true }).click();
  await expect(visible).toHaveText('2024-11-19 — 2024-12-18 UTC');
  await page.getByRole('button', { name: '3 months' }).click();
  await expect(visible).toHaveText('2024-09-18 — 2024-12-18 UTC');
  await page.getByRole('button', { name: '6 months' }).click();
  await expect(visible).toHaveText('2024-06-18 — 2024-12-18 UTC');
  await page.getByRole('button', { name: '1 year' }).click();
  await expect(visible).toHaveText(all);
  await page.getByRole('button', { name: '3 months' }).click();
  const preZoom = await visible.innerText();
  const box = await price.boundingBox();
  if (!box) throw new Error('Missing price plot');
  await page.mouse.move(box.x + box.width * .55, box.y + box.height * .5);
  await page.mouse.wheel(0, -500);
  await expect(visible).not.toHaveText(preZoom);
  const prePan = await visible.innerText();
  await page.mouse.down();
  await page.mouse.move(box.x + box.width * .78, box.y + box.height * .5, { steps: 12 });
  await page.mouse.up();
  await expect(visible).not.toHaveText(prePan);

  await page.getByRole('button', { name: '3 months' }).click();
  // Move away from the default last row, then locate the last painted candle in the plot.
  const previous = page.getByRole('button', { name: 'Previous observation' });
  await previous.focus();
  await previous.press('Enter');
  const last = bars.at(-1);
  if (!last) throw new Error('Missing fixture endpoint');
  await expect(page.locator('#observation')).not.toContainText(last.timestamp);
  const pixel = await pixels(price);
  const nativeWidth = await price.evaluate(node => node instanceof HTMLCanvasElement ? node.width : 0);
  expect(pixel.right).toBeGreaterThan(0);
  const lastX = box.x + pixel.right * box.width / nativeWidth;
  await page.mouse.move(lastX, box.y + box.height * .42);
  await expect(page.locator('#observation td')).toHaveText([last.timestamp, last.open, last.high, last.low, last.close, last.volume]);
  await expect(page.locator('#observation td').last()).toHaveText('9999999999.99999999');
  expect(Number(last.volume).toFixed(8)).not.toBe(last.volume);

  const volumeBox = await volume.boundingBox();
  if (!volumeBox) throw new Error('Missing volume plot');
  await previous.click();
  await expect(page.locator('#observation')).not.toContainText(last.timestamp);
  await page.mouse.move(lastX, volumeBox.y + volumeBox.height / 2);
  await expect(page.locator('#observation td')).toHaveText([last.timestamp, last.open, last.high, last.low, last.close, last.volume]);
  const divider = page.locator('#chart table tr').nth(1);
  const dividerBox = await divider.boundingBox();
  if (!dividerBox) throw new Error('Missing pane divider');
  await page.mouse.move(volumeBox.x + volumeBox.width / 2, dividerBox.y + dividerBox.height / 2);
  await page.mouse.down();
  await page.mouse.move(volumeBox.x + volumeBox.width / 2, dividerBox.y - 35, { steps: 7 });
  await page.mouse.up();
  await expect.poll(async () => (await volume.boundingBox())?.height ?? 0).toBeGreaterThan(volumeBox.height + 15);
  await page.getByRole('checkbox', { name: 'Volume pane' }).uncheck();
  await expect(volume).toHaveCount(0);
  await expect.poll(async () => (await pixels(price)).rising).toBeGreaterThan(20);
  await page.getByRole('checkbox', { name: 'Volume pane' }).check();
  await expect.poll(async () => (await pixels(volume)).rising).toBeGreaterThan(100);

  await page.setViewportSize({ width: 555, height: 740 });
  await expect.poll(async () => (await price.boundingBox())?.width ?? 1000).toBeLessThan(555);
  await expect.poll(async () => (await pixels(volume)).rising).toBeGreaterThan(20);
  expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(555);
  await page.screenshot({ path: info.outputPath('terminal-compact.png'), fullPage: true, animations: 'disabled' });
  await page.setViewportSize({ width: 1320, height: 940 });
  await page.getByRole('button', { name: 'All / Fit' }).click();
  await expect(visible).toHaveText(all);
  await page.getByRole('button', { name: '3 months' }).click();
  await page.mouse.move(15, 15);
  await page.screenshot({ path: info.outputPath('terminal-desktop.png'), fullPage: true, animations: 'disabled' });

  expect(requests.filter(path => path.startsWith('/api/'))).toEqual([healthPath, chartPath]);
  expect(new Set(requests)).toEqual(allowed);
  expect(forbidden).toEqual([]);
  expect(errors).toEqual([]);
});

test('empty Ada result, failed request, malformed response and recovery', async ({ page, terminalOrigin }) => {
  const errors: string[] = [];
  const { forbidden } = await watch(page, terminalOrigin, errors);
  const routePattern = `**${chartPath}?*`;
  await page.route(routePattern, async route => {
    const url = new URL(route.request().url());
    url.searchParams.set('end', '2024-01-01T23:59:59Z');
    await route.fulfill({ response: await route.fetch({ url: url.href }) });
  });
  await page.goto(`${terminalOrigin}/charts`);
  const status = page.getByRole('status');
  await expect(status).toHaveAttribute('data-state', 'empty');
  await expect(status).toContainText('No synthetic observations');
  await expect(page.getByRole('button', { name: 'All / Fit' })).toBeDisabled();
  await expect(page.locator('#observation')).toHaveText('No observation selected');

  const reload = page.getByRole('button', { name: 'Reload local data' });
  await page.unroute(routePattern);
  await page.route(routePattern, route => route.abort('failed'));
  await reload.click();
  await expect(status).toHaveAttribute('data-state', 'error');
  await expect(status).toContainText('Use Reload local data to retry');
  await page.unroute(routePattern);
  await page.route(routePattern, route => route.fulfill({ contentType: 'application/json', body: '{' }));
  await reload.click();
  await expect(status).toContainText('Invalid JSON response');
  await page.unroute(routePattern);
  await page.route(routePattern, route => route.fulfill({ json: { schema_version: 2 } }));
  await reload.click();
  await expect(status).toContainText('Unsupported chart schema');
  await page.unroute(routePattern);
  await reload.click();
  await expect(status).toHaveAttribute('data-state', 'success');
  expect(forbidden).toEqual([]);
  expect(errors.filter(message => !/Failed to load resource: net::ERR_FAILED/.test(message))).toEqual([]);
});