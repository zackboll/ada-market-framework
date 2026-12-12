// SPDX-License-Identifier: Apache-2.0
import { test as base, expect } from '@playwright/test';
import type { Page } from '@playwright/test';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { createInterface } from 'node:readline';
import { fileURLToPath } from 'node:url';

const fixture = fileURLToPath(new URL('./synchronization-fixture.py', import.meta.url));
const operationToken = 'Bc'.repeat(32);
const historyToken = 'a1'.repeat(32);
const test = base.extend<{ terminal: { origin: string; command: (action: string) => Promise<unknown> } }>({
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
    try {
      const { origin } = await read() as { origin: string };
      await use({ origin, command: async action => { child.stdin.write(action + '\n'); return (await read()).result; } });
    } finally {
      child.stdin.end();
      const kill = setTimeout(() => child.kill('SIGKILL'), 12_000);
      try { expect((await closed)[0], errors).toBe(0); } finally { clearTimeout(kill); }
    }
  },
});

async function unlock(page: Page) {
  await page.locator('#collection-token').fill(operationToken);
  await page.locator('#collection-unlock').click();
  await expect(page.locator('#sync-calendar')).toContainText('invented/1');
}
async function scope(page: Page, start = '2015-01-01', end = '2024-12-31') {
  await page.locator('#sync-symbols').fill('SYNTHA,SYNTHB');
  await page.locator('#sync-start').fill(start);
  await page.locator('#sync-end').fill(end);
  await page.locator('#sync-asof').fill('2024-12-31');
  await page.locator('#sync-plan').click();
}

test('offline review, bounded multi-window progress, chart ownership, and reduced gaps', async ({ page, terminal }, info) => {
  const { origin, command } = terminal;
  const execute = page.locator('#sync-execute');
  const state = page.locator('#sync-state');
  let mutations = 0;
  page.on('request', req => { if (req.url().endsWith('/sync/execute')) mutations++; });
  await page.goto(origin + '/history');
  await page.locator('#token').fill(historyToken);
  await page.locator('#unlock').click();
  await page.locator('#symbols').selectOption('SYNTHA');
  const series = page.locator('#series');
  await series.selectOption({ label: 'alpaca | SYNTHA | sip | raw | 1Day | USD | Asof 2024-12-31' });
  await expect(page.locator('#status')).toHaveText('2 historical observations loaded');
  const identity = await series.inputValue();
  const start = page.locator('#start');
  await start.fill('2023-12-29');
  await expect(page.locator('#sync-plan')).toBeDisabled();
  await unlock(page);
  await scope(page);
  await expect(state).toContainText('Review synchronization plan');
  await expect(page.locator('#sync-coverage tbody tr')).toHaveCount(3);
  await expect(page.locator('#sync-batch')).toContainText('multiple collection requests');
  await expect(execute).toBeEnabled();
  expect(await command('calls')).toEqual([]);
  await page.locator('#sync-ack').click(); // abandon the review without work
  await expect(state).toHaveText('');
  await scope(page);
  await expect(execute).toBeEnabled();
  await execute.evaluate(el => { (el as HTMLButtonElement).click(); (el as HTMLButtonElement).click(); });
  await expect(state).toContainText('Collecting approved window');
  expect(mutations).toBe(1);
  await page.locator('#studies summary').click();
  await page.locator('#add-study').click();
  await page.locator('#apply-studies').click();
  await expect(page.locator('#calculation')).toContainText('2 processed');
  await page.locator('#load').click();
  await expect(page.locator('#status')).toHaveText('2 historical observations loaded');
  await command('release');
  await expect(state).toContainText('Completed with unresolved gaps', { timeout: 15_000 });
  await expect(page.locator('#sync-progress')).toContainText('4 completed');
  await expect(page.locator('#sync-progress')).toContainText('4 new bars');
  await expect(series).toHaveValue(identity);
  await expect(start).toHaveValue('2023-12-29');
  await expect(page.locator('#availability')).toContainText('4 observations');
  await expect(page.locator('#calculation')).toContainText('2 processed'); // manual load retained
  await page.locator('#load').click();
  await expect(page.locator('#calculation')).toContainText('4 processed');
  await expect(page.locator('#symbols')).toBeEnabled();
  await page.locator('[aria-labelledby="sync-title"]').screenshot({ path: info.outputPath('invented-synchronization.png') });
  await page.locator('#sync-ack').click();
  await scope(page);
  await expect(state).toContainText('Review synchronization plan');
  await expect(page.locator('#sync-progress')).toContainText('4 remaining eligible gaps');
  await page.locator('#sync-ack').click();
  await scope(page, '2020-02-28', '2020-02-28');
  await expect(state).toHaveText('Synchronization complete');
  await expect(execute).toBeHidden();
  expect(await command('calls')).toEqual(Array.from({ length: 4 }, () => ['collect', 'export_dataset']).flat());
});

test('Lock ignores obsolete status, restart of browser polling, export-only retry and stop', async ({ page, terminal }) => {
  const { origin, command } = terminal;
  await page.goto(origin + '/history');
  await unlock(page);
  await command('deny');
  await scope(page);
  const state = page.locator('#sync-state');
  await page.locator('#sync-execute').click();
  await expect(state).toContainText('Collecting approved window');
  let obtained!: () => void, release!: () => void;
  const held = new Promise<void>(resolve => { obtained = resolve; });
  const gate = new Promise<void>(resolve => { release = resolve; });
  await page.route('**/api/v1/sync/status', async route => {
    const reply = await route.fetch(); obtained(); await gate;
    await route.fulfill({ response: reply }).catch(() => {});
  });
  await held;
  await page.locator('#collection-lock').click();
  await expect(state).toHaveText('');
  await command('release');
  await expect.poll(() => command('state')).toBe('export_required');
  release();
  await page.unrouteAll({ behavior: 'wait' });
  await expect(state).toHaveText('');
  await page.reload();
  await unlock(page);
  await expect(state).toContainText('Administrator export authorization required');
  await command('allow');
  await page.locator('#sync-retry').click();
  await expect(state).toContainText('review next batch');
  expect(await command('calls')).toEqual(['collect', 'export_dataset', 'export_dataset']);
  await command('hold');
  await page.locator('#sync-execute').click();
  await expect(state).toContainText('Collecting approved window');
  await page.locator('#sync-stop').click();
  await command('release');
  await expect(state).toContainText('Stopped at operation boundary');
  await expect(page.locator('#sync-retry')).toBeVisible();
  expect(await command('calls')).toEqual(['collect', 'export_dataset', 'export_dataset', 'collect']);
});