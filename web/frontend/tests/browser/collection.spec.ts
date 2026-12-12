// SPDX-License-Identifier: Apache-2.0
import { test as baseTest, expect } from '@playwright/test';
import type { Page } from '@playwright/test';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { createInterface } from 'node:readline';
import { fileURLToPath } from 'node:url';

const fixture = fileURLToPath(new URL('./collection-fixture.py', import.meta.url));
const historyToken = 'a1'.repeat(32);
const operationToken = 'Bc'.repeat(32);
const base = '/api/v1/collection/';
const history = '/api/v1/history/';
const daily = 'alpaca | SYNTHA | sip | raw | 1Day | USD | Asof 2024-12-31';

const test = baseTest.extend<{ terminal: { origin: string; command: (action: string) => Promise<unknown> } }>({
  terminal: async ({}, use) => {
    const child = spawn('/usr/bin/python3', ['-B', fixture]);
    const closed = once(child, 'close');
    let errors = '';
    child.stderr.on('data', data => { errors += String(data); });
    const lines = createInterface({ input: child.stdout })[Symbol.asyncIterator]();
    async function read() {
      const line = await lines.next();
      if (line.done) throw new Error(`Synthetic fixture exited: ${errors}`);
      return JSON.parse(line.value);
    }
    async function command(action: string) {
      child.stdin.write(action + '\n');
      return (await read()).result;
    }
    try {
      const { origin } = await read() as { origin: string };
      await use({ origin, command });
    } finally {
      child.stdin.end();
      const kill = setTimeout(() => child.kill('SIGKILL'), 12_000);
      try { expect((await closed)[0], errors).toBe(0); } finally { clearTimeout(kill); }
    }
  },
});

async function collectionUnlock(page: Page) {
  await page.locator('#collection-token').fill(operationToken);
  await page.locator('#collection-unlock').click();
}

async function historyUnlock(page: Page) {
  await page.locator('#token').fill(historyToken);
  await page.locator('#unlock').click();
}

async function loadInitialSeries(page: Page) {
  await historyUnlock(page);
  await page.locator('#symbols').selectOption('SYNTHA');
  await page.locator('#series').selectOption({ label: daily });
  await expect(page.locator('#status')).toHaveText('2 historical observations loaded');
}

async function reviewCollection(page: Page) {
  const request = { symbols: 'SYNTHA, SYNTHB', start: '2024-01-02', end: '2024-01-02', asof: '2024-12-31' };
  for (const [key, value] of Object.entries(request)) await page.locator(`#collection-${key}`).fill(value);
  await page.locator('#collection-review').click();
}

test('actual collection terminal: explicit admission, lock, denied export, atomic import and chart refresh', async ({ page, terminal: { origin, command } }, info) => {
    const submissions: string[] = [];
    const violations: string[] = [];
    const traffic: string[] = [];
    page.on('request', request => {
      const url = new URL(request.url());
      const auth = request.headers().authorization;
      if (url.origin !== origin || url.href.includes(operationToken) || url.href.includes(historyToken)
        || auth !== (url.pathname.startsWith(base) ? `Bearer ${operationToken}`
          : url.pathname.startsWith('/api/v1/history/') ? `Bearer ${historyToken}` : undefined)) {
        violations.push(url.pathname);
      }
      if (url.pathname.startsWith(base)) traffic.push(url.pathname);
      if (url.pathname === base + 'jobs') submissions.push(request.postData() ?? '');
    });
    const job = page.locator('#collection-job');
    await page.goto(origin + '/history');
    await loadInitialSeries(page);
    expect(traffic).toHaveLength(0);
    await collectionUnlock(page);
    await expect(job).toHaveText('No retained job.');
    await page.locator('#collection-probe').click();
    await expect(page.locator('#collection-service')).toContainText('disabled');
    await reviewCollection(page);
    await expect(page.locator('#collection-summary')).toContainText('SYNTHA, SYNTHB · 2024-01-02 through 2024-01-02 inclusive · As of 2024-12-31');
    await expect(page.locator('#collection-summary')).toContainText('Development database');
    expect(submissions).toHaveLength(0);
    await page.locator('#collection-confirm').evaluate(button => {
      (button as HTMLButtonElement).click();
      (button as HTMLButtonElement).click();
    });
    await expect(job).toHaveText('Collecting');
    expect(submissions).toHaveLength(1);
    const duplicate = await page.request.post(origin + base + 'jobs', { data: submissions[0]!, headers: {
      Authorization: `Bearer ${operationToken}`, Origin: origin, 'Content-Type': 'application/json',
    } });
    expect(duplicate.status()).toBe(200);
    await page.locator('#load').click();
    await expect(page.locator('#status')).toHaveText('2 historical observations loaded');
    await page.locator('#lock').click();
    await expect(job).toHaveText('');
    const atLock = traffic.length;
    await page.waitForTimeout(850);
    expect(traffic).toHaveLength(atLock);
    await page.reload();
    await expect(page.locator('#collection-token')).toHaveValue('');
    await expect(page.locator('#collection-symbols')).toHaveValue('');
    await command('release');
    await loadInitialSeries(page);
    await collectionUnlock(page);
    await expect(job).toContainText('Collection completed');
    await expect(page.locator('#collection-stats')).toContainText('Requested 2 · Received 2 · Missing 0 · Observations 2');
    await page.locator('#collection-import').click();
    await expect(job).toContainText('Awaiting separate administrator export authorization');
    await command('stop-service');
    await page.locator('#collection-probe').click();
    await expect(page.locator('#collection-service')).toContainText('unavailable');
    await command('authorize-export');
    await command('hold-db');
    await page.locator('#collection-import').click();
    await expect(job).toContainText('database_busy');
    await command('release-db');
    await page.locator('#studies summary').click();
    await page.getByLabel('Period', { exact: true }).fill('3');
    await page.locator('#add-study').click();
    await page.locator('#apply-studies').click();
    await expect(page.locator('#derived')).toContainText('Not ready');
    await page.locator('#collection-import').click();
    await expect(job).toHaveText('Import completed');
    await expect(page.locator('#status')).toHaveText('3 historical observations loaded');
    await expect(page.locator('#derived')).toContainText('≈');
    await expect(page.locator('#calculation')).toContainText('3 processed');
    await expect(page.locator('#symbols option[value="SYNTHB"]')).toHaveCount(1);
    await expect(page.locator('#metadata')).toContainText('Asof 2024-12-31');
    await expect(page.locator('#availability')).toContainText('3 observations');
    await expect(page.locator('#chart canvas').first()).toBeVisible();
    await expect(page.locator('#observation')).toContainText('101.23456789');
    expect(await command('values')).toEqual([[10112345678, 10212345678, 10000000001, 10123456789, 1200000000000]]);
    expect(await command('attempts')).toBe(1);
    expect(submissions).toHaveLength(1);
    expect(violations).toEqual([]);
    expect(await page.evaluate(() => [localStorage.length, sessionStorage.length, document.cookie])).toEqual([0, 0, '']);
    await page.screenshot({ path: info.outputPath('invented-collection.png'), fullPage: true });
    await page.goto('about:blank');
    await page.goBack();
    await expect(page.locator('#collection-token')).toHaveValue('');
    await expect(job).toHaveText('');
});

// The gate starts only after the invented server's response has been captured.
// Releasing it after supersession attempts a late delivery even if fetch aborted.
async function holdHistory(page: Page, origin: string, endpoint: 'symbols' | 'series' | 'availability', status?: number) {
  const received = Promise.withResolvers<void>();
  const released = Promise.withResolvers<void>();
  const delivered = Promise.withResolvers<void>();
  let captured = false;
  await page.route(`${origin}${history}${endpoint}?*`, async route => {
    // Do not remove the last route while its request is held: Firefox can
    // resume that request when Playwright disables interception.
    if (captured) { await route.fallback(); return; }
    captured = true;
    try {
      const reply = status === undefined ? { response: await route.fetch({ maxRedirects: 0 }) } : { status };
      if (reply.response) expect(reply.response.ok()).toBe(true);
      received.resolve();
      await released.promise;
      await route.fulfill(reply).catch(() => undefined);
    } catch (error) { received.reject(error); }
    finally { delivered.resolve(); }
  });
  return { received: received.promise, release: released.resolve, delivered: delivered.promise };
}

async function startImport(page: Page) {
  await page.locator('#collection-import').click();
  await expect(page.locator('#collection-job')).toHaveText('Import completed');
}

async function prepareImport(page: Page, origin: string, command: (action: string) => Promise<unknown>) {
  await page.goto(origin + '/history');
  await loadInitialSeries(page);
  await command('authorize-export');
  await command('release');
  await collectionUnlock(page);
  await reviewCollection(page);
  await page.locator('#collection-confirm').click();
  await expect(page.locator('#collection-import')).toBeEnabled();
}

for (const [endpoint, action] of [['symbols', 'date edit'], ['series', 'explicit load']] as const) {
  test(`post-import ${endpoint} refresh releases catalog controls after ${action}`, async ({ page, terminal: { origin, command } }) => {
    await prepareImport(page, origin, command);
    const held = await holdHistory(page, origin, endpoint);
    const status = page.locator('#status');
    try {
      await startImport(page);
      await held.received;
      await expect(page.locator('#symbols')).toBeDisabled();
      await expect(page.locator('#series')).toBeDisabled();
      if (action === 'date edit') {
        await page.locator('#start').fill('2024-01-01');
        await expect(status).toHaveText('Query range changed. Load historical data to apply it.');
        // Editing alone must release the controls, before a second request.
        await expect(page.locator('#symbols')).toBeEnabled({ timeout: 2_000 });
      }
      await page.locator('#load').click();
      await expect(status).toHaveText(action === 'date edit' ? '1 historical observations loaded' : '2 historical observations loaded');
    } finally { held.release(); }
    await held.delivered;
    await expect(page.locator('#symbols')).toBeEnabled({ timeout: 2_000 });
    await expect(page.locator('#series')).toBeEnabled({ timeout: 2_000 });
    await expect(page.locator('#connection')).toHaveText('Local history API · unlocked');
    await expect(page.locator('#symbols-page')).toHaveText('Page 1 · 1 symbols');
    await expect(page.locator('#metadata')).toHaveText(daily);
    await expect(page.locator('#availability')).toContainText('2 observations');
    await expect(page.locator('#extent')).toHaveText(action === 'date edit'
      ? 'Loaded UTC extent: 2024-01-01T05:00:00Z — 2024-01-01T05:00:00Z'
      : 'Loaded UTC extent: 2023-12-29T05:00:00Z — 2024-01-01T05:00:00Z');
    await expect(page.locator('#start')).toHaveValue(action === 'date edit' ? '2024-01-01' : '2023-12-29');
    await expect(page.locator('#end')).toHaveValue('2024-01-01');
    const alternate = daily.replace('2024-12-31', '2024-10-31');
    await page.locator('#series').selectOption({ label: alternate });
    await expect(page.locator('#metadata')).toHaveText(alternate);
    await expect(status).toHaveText('1 historical observations loaded');
    await page.locator('#symbols-first').click();
    await page.locator('#symbols').selectOption('SYNTHB');
    await page.locator('#series').selectOption({ label: daily.replace('SYNTHA', 'SYNTHB') });
    await expect(status).toHaveText('1 historical observations loaded');
  });
}

test('a late post-import 401 cannot release a newer catalog request or lock history', async ({ page, terminal: { origin, command } }) => {
  await prepareImport(page, origin, command);
  const old = await holdHistory(page, origin, 'series', 401);
  try {
    await startImport(page);
    await old.received;
    const newer = await holdHistory(page, origin, 'symbols');
    try {
      // Start the new request in the same turn as the edit, before the
      // aborted refresh can run its asynchronous cleanup.
      await page.evaluate(() => {
        const start = document.querySelector<HTMLInputElement>('#start')!;
        start.value = '2024-01-01';
        start.dispatchEvent(new Event('input', { bubbles: true }));
        document.querySelector<HTMLButtonElement>('#symbols-first')!.click();
      });
      await newer.received;
      old.release();
      await old.delivered;
      await expect(page.locator('#status')).toHaveText('Loading symbols…');
      await expect(page.locator('#symbols')).toBeDisabled();
      await expect(page.locator('#series-first')).toBeDisabled();
      await expect(page.locator('#connection')).toHaveText('Local history API · unlocked');
    } finally { newer.release(); }
    await newer.delivered;
  } finally { old.release(); }
  await page.locator('#symbols').selectOption('SYNTHB');
  const other = daily.replace('SYNTHA', 'SYNTHB');
  await page.locator('#series').selectOption({ label: other });
  await expect(page.locator('#metadata')).toHaveText(other);
  await expect(page.locator('#availability')).toContainText('1 observations');
  await expect(page.locator('#status')).toHaveText('1 historical observations loaded');
});

for (const endpoint of ['symbols', 'series'] as const) {
  test(`failed post-import ${endpoint} request leaves the prior catalog usable`, async ({ page, terminal: { origin, command } }) => {
    await prepareImport(page, origin, command);
    await page.route(`${origin}${history}${endpoint}?*`, route => route.fulfill({ status: 503 }), { times: 1 });
    await startImport(page);
    await expect(page.locator('#status')).toContainText('service unavailable');
    await expect(page.locator('#symbols-page')).toHaveText('Page 1 · 1 symbols');
    await expect(page.locator('#metadata')).toHaveText(daily);
    await expect(page.locator('#availability')).toContainText('2 observations');
    await expect(page.locator('#observation')).toContainText('101.00000000');
    await expect(page.locator('#symbols-first')).toBeEnabled();
    await expect(page.locator('#series-first')).toBeEnabled();
    await page.locator('#series').selectOption({ label: daily.replace('2024-12-31', '2024-10-31') });
    await expect(page.locator('#status')).toHaveText('1 historical observations loaded');
  });
}

async function expectLocked(page: Page, reason: 'Locked' | 'Unauthorized') {
  await expect(page.locator('#status')).toContainText(reason);
  await expect(page.locator('#symbols')).toBeDisabled();
  await expect(page.locator('#series')).toBeDisabled();
  await expect(page.locator('#symbols option')).toHaveCount(1);
  await expect(page.locator('#availability')).toBeEmpty();
  await expect(page.locator('#extent')).toBeEmpty();
  await expect(page.locator('#start')).toHaveValue('');
  await expect(page.locator('#collection-job')).toBeEmpty();
  await expect(page.locator('#unlock')).toBeEnabled();
}

for (const [endpoint, action] of [['symbols', 'lock'], ['series', 'navigation']] as const) {
  test(`post-import ${endpoint} reply cannot repopulate history after ${action}`, async ({ page, terminal: { origin, command } }) => {
    await prepareImport(page, origin, command);
    const held = await holdHistory(page, origin, endpoint);
    try {
      await startImport(page);
      await held.received;
      if (action === 'lock') await page.locator('#lock').click();
      else await page.goto('about:blank');
    } finally { held.release(); }
    await held.delivered;
    if (action === 'navigation') await page.goBack();
    await expectLocked(page, 'Locked');
    await historyUnlock(page);
    await expect(page.locator('#symbols')).toBeEnabled();
  });
}

test('a current post-import 401 locks both panels', async ({ page, terminal: { origin, command } }) => {
  await prepareImport(page, origin, command);
  const held = await holdHistory(page, origin, 'series', 401);
  try {
    await startImport(page);
    await held.received;
  } finally { held.release(); }
  await held.delivered;
  await expectLocked(page, 'Unauthorized');
  await historyUnlock(page);
  await expect(page.locator('#symbols')).toBeEnabled();
});

test('post-import refresh retains off-page identity and manual range, not a stale chart or availability', async ({ page, terminal: { origin, command } }) => {
  await prepareImport(page, origin, command);
  await command('fill-first-pages');
  await page.locator('#start').fill('2024-01-01');
  await page.locator('#load').click();
  await expect(page.locator('#status')).toHaveText('1 historical observations loaded');
  await startImport(page);
  await expect(page.locator('#availability')).toContainText('3 observations');
  await expect(page.locator('#symbols-page')).toHaveText('Page 1 · 100 symbols');
  await expect(page.locator('#series-page')).toHaveText('Page 1 · 100 series');
  await expect(page.locator('#symbols option:checked')).toHaveText('SYNTHA (retained selection)');
  await expect(page.locator('#series option:checked')).toHaveText(`${daily} (retained selection)`);
  for (const name of ['symbols', 'series']) await expect(page.locator(`#${name} option`)).toHaveCount(102);
  await expect(page.locator('#metadata')).toHaveText(daily);
  for (const date of ['start', 'end']) await expect(page.locator(`#${date}`)).toHaveValue('2024-01-01');
  await expect(page.locator('#extent')).toHaveText('Loaded UTC extent: 2024-01-01T05:00:00Z — 2024-01-01T05:00:00Z');

  // Both Next buttons must use the server cursor, not the appended choice.
  await page.locator('#series-next').click();
  await expect(page.locator('#series-page')).toHaveText('Page 2 · 2 series');
  await expect(page.locator('#series')).toHaveValue('');
  const alternate = daily.replace('2024-12-31', '2024-10-31');
  const old = await holdHistory(page, origin, 'availability');
  try {
    await page.locator('#series').selectOption({ label: daily });
    await old.received;
    await page.locator('#series').selectOption({ label: alternate });
    await expect(page.locator('#status')).toHaveText('1 historical observations loaded');
  } finally { old.release(); }
  await old.delivered;
  await expect(page.locator('#series option:checked')).toHaveText(alternate);
  await expect(page.locator('#metadata')).toHaveText(alternate);
  await expect(page.locator('#availability')).toContainText('1 observations');
  await expect(page.locator('#extent')).toHaveText('Loaded UTC extent: 2024-01-02T05:00:00Z — 2024-01-02T05:00:00Z');
  await page.locator('#symbols-next').click();
  await expect(page.locator('#symbols-page')).toHaveText('Page 2 · 2 symbols');
  await expect(page.locator('#symbols')).toHaveValue('');
  await page.locator('#symbols').selectOption('SYNTHB');
  await page.locator('#series').selectOption({ label: daily.replace('SYNTHA', 'SYNTHB') });
  await expect(page.locator('#status')).toHaveText('1 historical observations loaded');
});