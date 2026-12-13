// SPDX-License-Identifier: Apache-2.0
import { execFileSync, spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { createServer } from 'node:net';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';
import { expect, test, type Page } from '@playwright/test';

const root = fileURLToPath(new URL('../../../..', import.meta.url));
const token = 'b0123456789ABCDF'.repeat(4);
const audit = join(root, 'build/research-terminal/research_audit.so');
const fixture = join(root, 'services/market_research/tests/test_research_web.py');
type Oracle = Record<string, { portfolio: Record<string, string>; execution: Record<string, number> }>;

async function withServer<T>(action: (origin: string, oracle: Oracle, release: () => void) => Promise<T>, maximum = false) {
  const cwd = await mkdtemp(join(tmpdir(), 'market-research-browser-invented-'));
  const socket = createServer().listen(0, '127.0.0.1');
  await once(socket, 'listening');
  const at = socket.address();
  if (!at || typeof at === 'string') throw new Error('Expected loopback socket');
  await new Promise<void>((resolve, reject) => socket.close(error => error ? reject(error) : resolve()));
  const origin = `http://127.0.0.1:${at.port}`;
  try {
    const oracle = JSON.parse(execFileSync('/usr/bin/python3', ['-B', fixture, maximum ? '--fixture-max' : '--fixture', cwd],
      { encoding: 'utf8', timeout: 10_000 })) as Oracle;
    const db = join(cwd, 'invented.db'); const before = await readFile(db);
    const server = spawn(join(root, 'build/bin/market-backtest-terminal'), ['--config', join(cwd, 'research.json'),
      '--token-file', join(cwd, 'research-token'), '--port', String(at.port)],
    { cwd, env: { LANG: 'C', HOME: cwd, PATH: '/nonexistent', LD_PRELOAD: audit, RESEARCH_RELEASE: '0' } });
    let log = '', released = false;
    const release = () => { if (!released) { released = true; server.stdin.end('G'); } };
    server.stdin.on('error', () => {});
    for (const stream of [server.stdout, server.stderr]) stream.on('data', chunk => { log += chunk.toString(); });
    const closed = once(server, 'close');
    try {
      for (let i = 0; i < 150; i++) {
        if (server.exitCode !== null) break;
        if ((await fetch(origin + '/api/v1/health').catch(() => null))?.ok) break;
        await delay(25);
      }
      expect(log).toContain('ready');
      return await action(origin, oracle, release);
    } finally {
      release(); server.kill('SIGTERM');
      const timer = setTimeout(() => server.kill('SIGKILL'), 8_000);
      try {
        expect((await closed)[0], log).toBe(0);
        expect(log).toBe('market-backtest-terminal: ready\nmarket-backtest-terminal: stopped\n');
        expect(await readFile(db)).toEqual(before);
      } finally { clearTimeout(timer); }
    }
  } finally { await rm(cwd, { recursive: true, force: true }); }
}

async function unlock(page: Page) {
  await page.getByLabel('Research token').fill(token);
  await page.getByRole('button', { name: 'Unlock', exact: true }).click();
  await expect(page.getByRole('heading', { name: 'Research configuration' })).toBeVisible();
}
async function runNow(page: Page) {
  page.once('dialog', dialog => void dialog.accept());
  await page.getByRole('button', { name: 'Run backtest', exact: true }).click();
}
const block = (page: Page, name: string) => page.locator('article').filter({ has: page.getByRole('heading', { name, exact: true }) });

test('embedded research runs all four rules explicitly and preserves state across lock, reload and supersession', async ({ page }, testInfo) => {
  await withServer(async (origin, oracle, release) => {
    const outbound: string[] = [], errors: string[] = [];
    let simulations = 0;
    page.on('request', req => {
      if (!req.url().startsWith(origin + '/')) outbound.push(req.url());
      if (req.url().includes('/research/runs?') && req.method() === 'POST') simulations++;
    });
    page.on('pageerror', err => errors.push(err.message));
    await page.goto(origin + '/research');
    await unlock(page);
    await expect(page.getByText('Run status: idle')).toBeVisible();
    expect(simulations).toBe(0);

    const editor = block(page, 'Research configuration');
    await editor.getByLabel('INVENT00', { exact: false }).uncheck();
    await editor.getByLabel('Replay start (warm-up begins)').fill('2000-01-04');
    await editor.getByRole('button', { name: 'Apply settings' }).click();
    await expect(editor.getByText('Settings applied. No backtest started.')).toBeVisible();
    expect(simulations).toBe(0);
    await editor.getByLabel('INVENT00', { exact: false }).check();
    await editor.getByLabel('Replay start (warm-up begins)').fill('2000-01-03');
    await editor.getByRole('button', { name: 'Apply settings' }).click();
    await expect(editor.getByText('Settings applied. No backtest started.')).toBeVisible();
    await editor.screenshot({ path: testInfo.outputPath('strategy-configuration.png') });

    for (const [i, kind] of ['dual_sma', 'cash', 'buy_hold', 'rsi'].entries()) {
      await editor.getByLabel('Reference strategy').selectOption(kind);
      if (kind === 'rsi') {
        await editor.getByLabel('Period', { exact: true }).fill('2');
        await editor.getByLabel('Target shares').fill('1.25000000');
      }
      await expect(page.getByRole('button', { name: 'Run backtest', exact: true })).toBeDisabled();
      await editor.getByRole('button', { name: 'Apply settings' }).click();
      await expect(editor.getByText('Settings applied. No backtest started.')).toBeVisible();
      expect(simulations).toBe(i);
      await runNow(page);
      if (i === 0) {
        await expect(page.getByText('Run status: capturing')).toBeVisible();
        const status = await (await fetch(origin + '/api/v1/research/status', { headers: { Authorization: `Bearer ${token}` } })).json();
        const configuration = await (await fetch(origin + '/api/v1/research/configuration', { headers: { Authorization: `Bearer ${token}` } })).json();
        const overlap = await fetch(`${origin}/api/v1/research/runs?idle=${status.instance}-0`, { method: 'POST',
          headers: { Authorization: `Bearer ${token}`, Origin: origin, 'Content-Type': 'application/json' }, body: JSON.stringify(configuration.settings) });
        expect(overlap.status).toBe(409);
        let deliver: () => void = () => {};
        const paused = new Promise<void>(resolve => { deliver = resolve; });
        let intercepted: () => void = () => {};
        const caught = new Promise<void>(resolve => { intercepted = resolve; });
        await page.route('**/api/v1/research/status', async route => {
          intercepted(); await paused;
          await route.fulfill({ status: 401, contentType: 'application/json', body: '{}' }).catch(() => {});
        }, { times: 1 });
        await page.getByRole('button', { name: 'Refresh run status' }).click(); await caught;
        await page.getByRole('button', { name: 'Lock', exact: true }).click();
        await expect(editor).toHaveCount(0); await unlock(page);
        deliver(); release();
      }
      await expect(page.getByRole('heading', { name: 'Completed backtest' })).toBeVisible();
      const dashboard = block(page, 'Performance dashboard');
      const expected = oracle[kind]!;
      await expect(dashboard.getByText(expected.portfolio.final_equity!, { exact: true }).first()).toBeVisible();
      const final = block(page, 'Final portfolio');
      await expect(final.getByText(expected.portfolio.final_cash!, { exact: true }).first()).toBeVisible();
      await expect(final.getByRole('table')).toBeVisible();
      const equity = block(page, 'Equity and drawdown');
      await expect(equity.getByText(/86 evaluation valuations/)).toBeVisible();
      await expect(equity.locator('canvas').first()).toBeVisible();
      await equity.getByLabel('Show cash').uncheck(); await equity.getByLabel('Show invested value').uncheck();
      const prices = block(page, 'Admitted prices and simulated fills');
      await expect(prices.getByText(/admitted bars/)).toBeVisible();
      const ledger = block(page, 'Execution and decision ledgers');
      await expect(ledger.getByRole('table', { name: 'Simulated execution ledger' })).toBeVisible();
      if (i === 0) {
        await dashboard.screenshot({ path: testInfo.outputPath('performance-dashboard.png') });
        await equity.screenshot({ path: testInfo.outputPath('equity-drawdown.png') });
        await final.screenshot({ path: testInfo.outputPath('final-positions.png') });
        await ledger.screenshot({ path: testInfo.outputPath('execution-ledger.png') });
        const instrument = prices.getByLabel('Completed-run instrument');
        await prices.screenshot({ path: testInfo.outputPath('candlesticks-executions.png') });
        await prices.getByText('Exact OHLCV and indicators table').click();
        const fill = prices.getByRole('table', { name: 'Admitted OHLCV' }).getByRole('button', { name: /^buy / }).first();
        await fill.click();
        await expect(prices.getByText('Origin sequence', { exact: true })).toBeVisible();
        await expect(prices.getByText('Execution price', { exact: true })).toBeVisible();
        let intercepted: () => void = () => {}, deliver: () => void = () => {};
        const caught = new Promise<void>(resolve => { intercepted = resolve; });
        const held = new Promise<void>(resolve => { deliver = resolve; });
        await page.route('**/api/v1/research/result/bars?**', async route => {
          const response = await route.fetch(); intercepted(); await held;
          await route.fulfill({ response }).catch(() => {});
        }, { times: 1 });
        await instrument.selectOption('2'); await caught; await instrument.selectOption('3'); deliver();
        await expect(prices.getByText(/admitted bars/)).toBeVisible();
        await expect(instrument).toHaveValue('3');
        await ledger.getByRole('combobox', { name: 'Ledger', exact: true }).selectOption('deferred');
        await expect(ledger.getByText('Missing', { exact: true }).first()).toBeVisible();
        await ledger.getByRole('button', { name: 'Next ledger page' }).click();
        await expect(ledger.getByText(/Page 2/)).toBeVisible();
        await ledger.getByRole('combobox', { name: 'Ledger', exact: true }).selectOption('decisions');
        await expect(ledger.getByRole('cell', { name: '0.00000000', exact: true }).first()).toBeVisible();
        await page.setViewportSize({ width: 640, height: 760 });
        expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(640);
        await page.setViewportSize({ width: 1320, height: 940 });
        await page.reload();
        await expect(page.getByLabel('Research token')).toBeVisible();
        await expect(dashboard).toHaveCount(0);
        await unlock(page);
        await expect(dashboard).toBeVisible();
      }
      expect(simulations).toBe(i + 1);
      await page.getByRole('button', { name: 'Acknowledge and clear run' }).click();
      await expect(page.getByText('Run status: idle')).toBeVisible();
    }
    expect(outbound).toEqual([]); expect(errors).toEqual([]);
    expect(await page.evaluate(() => [localStorage.length, sessionStorage.length, document.cookie])).toEqual([0, 0, '']);
  });
});

if (process.env.BENCHMARK_RESEARCH_BROWSER === '1') {
  test('measure browser loading at the bounded maximum', async ({ page }) => {
    await withServer(async (origin, _, release) => {
      release();
      await page.goto(origin + '/research'); await unlock(page);
      await expect(page.getByText('Run status: idle')).toBeVisible();
      const start = Date.now(); await runNow(page);
      const equity = block(page, 'Equity and drawdown'), prices = block(page, 'Admitted prices and simulated fills');
      await expect(equity.getByText(/4092 evaluation valuations/)).toBeVisible();
      await expect(prices.getByText(/4096 admitted bars/)).toBeVisible();
      await expect(equity.locator('canvas').first()).toBeVisible();
      await expect(prices.locator('canvas').first()).toBeVisible();
      const elapsed = Date.now() - start;
      const resources = await page.evaluate(() => (performance.getEntriesByType('resource') as PerformanceResourceTiming[])
        .filter(r => r.name.includes('/research/result/')).map(r => ({ path: new URL(r.name).pathname, bytes: r.decodedBodySize })));
      expect(resources.filter(r => r.path.endsWith('/bars'))).toHaveLength(16);
      expect(resources.filter(r => r.path.endsWith('/equity'))).toHaveLength(16);
      expect(resources.filter(r => r.path.endsWith('/events'))).toHaveLength(1);
      console.log(`Maximum research browser: ${elapsed} ms confirm → charts visible; ${resources.length} result responses, `
        + `${resources.reduce((n, r) => n + r.bytes, 0)} decoded body bytes.`);
    }, true);
  });
}