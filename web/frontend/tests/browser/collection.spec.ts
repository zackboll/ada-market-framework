// SPDX-License-Identifier: Apache-2.0
import { test, expect } from '@playwright/test';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { createInterface } from 'node:readline';
import { fileURLToPath } from 'node:url';

const fixture = fileURLToPath(new URL('./collection-fixture.py', import.meta.url));
const historyToken = 'a1'.repeat(32);
const operationToken = 'Bc'.repeat(32);
const base = '/api/v1/collection/';

test('actual collection terminal: explicit admission, lock, denied export, atomic import and chart refresh', async ({ page }, info) => {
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
    const collectionUnlock = async () => {
      await page.locator('#collection-token').fill(operationToken);
      await page.locator('#collection-unlock').click();
    };
    const historyUnlock = async () => {
      await page.locator('#token').fill(historyToken);
      await page.locator('#unlock').click();
      await page.locator('#symbols').selectOption('SYNTHA');
      await page.locator('#series').selectOption({ label: 'alpaca | SYNTHA | sip | raw | 1Day | USD | Asof 2024-12-31' });
      await expect(page.locator('#status')).toHaveText('2 historical observations loaded');
    };
    await page.goto(origin + '/history');
    await historyUnlock();
    expect(traffic).toHaveLength(0);
    await collectionUnlock();
    await expect(job).toHaveText('No retained job.');
    await page.locator('#collection-probe').click();
    await expect(page.locator('#collection-service')).toContainText('disabled');
    const request = { symbols: 'SYNTHA, SYNTHB', start: '2024-01-02', end: '2024-01-02', asof: '2024-12-31' };
    for (const [key, value] of Object.entries(request)) await page.locator(`#collection-${key}`).fill(value);
    await page.locator('#collection-review').click();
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
    await historyUnlock();
    await collectionUnlock();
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
    await page.locator('#collection-import').click();
    await expect(job).toHaveText('Import completed');
    await expect(page.locator('#status')).toHaveText('3 historical observations loaded');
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
  } finally {
    child.stdin.end();
    const kill = setTimeout(() => child.kill('SIGKILL'), 12_000);
    try { expect((await closed)[0], errors).toBe(0); } finally { clearTimeout(kill); }
  }
});