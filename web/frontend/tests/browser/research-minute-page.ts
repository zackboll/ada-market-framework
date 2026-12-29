// SPDX-License-Identifier: Apache-2.0
// Server and page helpers of the intraday research suite. All data is invented.
import { execFileSync, spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { createServer } from 'node:net';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';
import { expect, type Locator, type Page, type Route } from '@playwright/test';

const root = fileURLToPath(new URL('../../../..', import.meta.url));
export const token = 'b0123456789ABCDF'.repeat(4);
export const api = '/api/v1/research/';
interface Attempt { side: string; quantity: string; before: string; after: string; open: string; price: string; notional: string; commission: string;
  slippage: string; cash_before: string; cash_after: string; basis_before: string; basis_after: string; realized_pnl: string }
export interface OracleEvent { index: number; sequence: number; day: string; interval: number; slot: number; opens_at: string; disposition: string;
  intent: { sequence: number; label: string; available_at: string; target: string; delay_seconds: number } | null; attempt: Attempt | null }
export interface OraclePoint { sequence: number; day: string; interval: number; label: string; available_at: string; evaluation: number; equity: string;
  cash: string; invested: string; held: number; first: number; count: number; change: string; loss: string; fraction: number; peak: number }
export interface OracleBar { index: number; day: string; available_at: string; warmup: boolean; bar: Record<string, string>; fast: number | null;
  slow: number | null; decision: string | null; event: [number, string, string] | null }
type Nullable = number | null;
export interface OracleView { stats: Nullable[]; rows: { benchmark: string; strategy_wealth: number; benchmark_wealth: number; relative_wealth: Nullable;
  cumulative_return: Nullable; active_return: Nullable; loss: Nullable }[] }
// Present only when a benchmark was given to `withMinute`.
export interface OracleComparison { execution: { outcome: string; desired: { target: string; available_at: string } | null; decision_close: string | null;
  acquisition: Record<string, string | number> | null; shares: string; cash_deferrals: number }; costs: Record<string, string>; identity: Record<string, string>;
  account: Record<string, string>; excess: string; releases: OracleView; sessions: OracleView }
export interface Oracle { equity: OraclePoint[]; sessions: OraclePoint[]; bars: Record<string, OracleBar[]>; events: OracleEvent[];
  decisions: { slot: number; label: string; available_at: string; target: string; sequence: number }[];
  positions: { series: { symbol: string }; shares: string; remaining_basis: string; realized_pnl: string; unrealized_pnl: string;
    mark: { stale: boolean; label: string; price: string } | null; unresolved: { target: string } | null }[];
  account: Record<string, string>; counts: Record<string, number>; run_sha256: string; comparison: OracleComparison }
export interface Server { origin: string; oracle: Oracle; release: () => void; restart: () => Promise<void> }

// Starts the embedded executable on an invented database. With `pause`, the
// first capture waits for `release`.
export async function withMinute<T>(name: 'a' | 'b' | 'c' | 'long' | 'funded' | 'half' | 'epoch' | 'max' | 'over' | 'deferral' | 'zero' | 'prefix', action: (server: Server) => Promise<T>,
  pause = false, benchmark?: object): Promise<T> {
  const cwd = await mkdtemp(join(tmpdir(), 'market-research-minute-invented-'));
  const socket = createServer().listen(0, '127.0.0.1');
  await once(socket, 'listening');
  const at = socket.address();
  if (!at || typeof at === 'string') throw new Error('Expected loopback socket');
  await new Promise<void>((resolve, reject) => socket.close(error => error ? reject(error) : resolve()));
  const origin = `http://127.0.0.1:${at.port}`;
  try {
    const oracle = JSON.parse(execFileSync('/usr/bin/python3', ['-B', join(root, 'services/market_research/tests/test_research_minute.py'), '--fixture', name, cwd, ...(benchmark ? [JSON.stringify(benchmark)] : [])],
      { encoding: 'utf8', timeout: 20_000 })) as Oracle;
    const db = join(cwd, 'invented.db'), before = await readFile(db);
    async function launch(held: boolean) {
      const child = spawn(join(root, 'build/bin/market-backtest-terminal'), ['--minute-config', join(cwd, 'minute.json'),
        '--token-file', join(cwd, 'research-token'), '--port', String(at && typeof at !== 'string' ? at.port : 0)],
      { cwd, env: { LANG: 'C', HOME: cwd, PATH: '/nonexistent', LD_PRELOAD: join(root, 'build/research-terminal/research_audit.so'), ...(held && { RESEARCH_RELEASE: '0' }) } });
      let log = '', released = false;
      const release = () => { if (!released) { released = true; child.stdin.end('G'); } };
      child.stdin.on('error', () => {});
      for (const stream of [child.stdout, child.stderr]) stream.on('data', chunk => { log += String(chunk); });
      const closed = once(child, 'close');
      const stop = async () => {
        release(); child.kill('SIGTERM');
        const timer = setTimeout(() => child.kill('SIGKILL'), 8_000);
        try {
          expect((await closed)[0], log).toBe(0);
          expect(log).toBe('market-backtest-terminal: ready\nmarket-backtest-terminal: stopped\n');
        } finally { clearTimeout(timer); }
      };
      for (let i = 0; i < 150 && child.exitCode === null; i++) {
        if ((await fetch(origin + '/api/v1/health').catch(() => null))?.ok) break;
        await delay(25);
      }
      expect(log).toContain('ready');
      return { stop, release };
    }
    let current = await launch(pause);
    try {
      return await action({ origin, oracle, release: () => current.release(), restart: async () => { await current.stop(); current = await launch(false); } });
    } finally { await current.stop(); expect(await readFile(db)).toEqual(before); }
  } finally { await rm(cwd, { recursive: true, force: true }); }
}

export const block = (page: Page, name: string) => page.locator('article').filter({ has: page.getByRole('heading', { name, exact: true }) });
export const press = (scope: Page | Locator, name: string) => scope.getByRole('button', { name, exact: true }).click();
export const editor = (page: Page) => block(page, 'Intraday simulation configuration');
export const prices = (page: Page) => block(page, 'Minute prices and simulated executions');
export const equity = (page: Page) => block(page, 'Equity and drawdown');
export const ledgers = (page: Page) => block(page, 'Execution and target ledgers');
export const comparison = (page: Page) => block(page, 'Performance comparison');
// Chooses a policy in the settings form without applying it.
export async function choose(page: Page, policy: string, instrument?: string, amount?: [string, string]) {
  const form = editor(page);
  await form.getByLabel('Benchmark policy').selectOption(policy);
  if (instrument) await form.getByLabel('Benchmark instrument').selectOption(instrument);
  if (amount) await form.getByLabel(amount[0]).fill(amount[1]);
}
export const runButton = (page: Page) => page.getByRole('button', { name: 'Run backtest', exact: true });

export async function unlock(page: Page) {
  await page.getByLabel('Research token').fill(token);
  await press(page, 'Unlock');
  await expect(editor(page)).toBeVisible();
}
export interface Traffic { posts: { path: string; body: unknown }[]; violations: string[] }
export async function open(page: Page, origin: string): Promise<Traffic> {
  const traffic: Traffic = { posts: [], violations: [] };
  page.on('pageerror', error => traffic.violations.push(error.message));
  page.on('request', request => {
    const url = new URL(request.url());
    if (url.origin !== origin || request.url().includes(token)) traffic.violations.push(request.url());
    if (request.method() === 'POST') traffic.posts.push({ path: url.pathname + url.search, body: request.postDataJSON() });
  });
  await page.goto(origin + '/research');
  await unlock(page);
  await expect(page.getByText('Run status: idle')).toBeVisible();
  return traffic;
}
export async function apply(page: Page) {
  await press(editor(page), 'Apply settings');
  await expect(editor(page).getByText('Settings applied. No backtest started.')).toBeVisible();
}
export async function run(page: Page) {
  page.once('dialog', dialog => void dialog.accept());
  await runButton(page).click();
}

// The label and value pairs of one inspector.
export const inspected = (page: Page, name: string) => page.getByRole('group', { name, exact: true }).evaluate(node =>
  Object.fromEntries(Array.from(node.querySelectorAll('dl > div'), cell => [cell.querySelector('dt')!.textContent!, cell.querySelector('dd')!.textContent!])));
// Steps from the first row and reads every inspector state in one turn.
export const walk = (scope: Locator, group: string, noun: string) => scope.evaluate((node, [name, item]) => {
  const find = (text: string) => Array.from(node.querySelectorAll('button')).find(b => b.textContent === text)!;
  const back = find(`Previous ${item}`), next = find(`Next ${item}`);
  const read = () => Object.fromEntries(Array.from(node.querySelectorAll(`[aria-label="${name}"] dl > div`), cell =>
    [cell.querySelector('dt')!.textContent!, cell.querySelector('dd')!.textContent!]));
  while (!back.disabled) back.click();
  const rows = [read()];
  while (!next.disabled) { next.click(); rows.push(read()); }
  return rows;
}, [group, noun] as const);
export const rows = (table: Locator) => table.locator('tbody tr').evaluateAll(items => items.map(row => Array.from((row as HTMLTableRowElement).cells, c => c.textContent!)));

// Horizontal centers, in page pixels, of the separate areas of one exact color.
export async function areas(chart: Locator, color: string): Promise<{ x: number; y: number }[]> {
  const canvas = chart.locator('canvas').first(), box = (await canvas.boundingBox())!;
  const found = await canvas.evaluate((node, hex) => {
    const { width, height } = node as HTMLCanvasElement;
    const data = (node as HTMLCanvasElement).getContext('2d')!.getImageData(0, 0, width, height).data;
    const [r, g, b] = [1, 3, 5].map(i => parseInt(hex.slice(i, i + 2), 16));
    const columns = new Map<number, number>();
    for (let i = 0; i < data.length; i += 4) if (data[i] === r && data[i + 1] === g && data[i + 2] === b && data[i + 3] === 255) {
      const x = (i / 4) % width; if (!columns.has(x)) columns.set(x, Math.floor(i / 4 / width));
    }
    const groups: number[][] = [];
    for (const x of [...columns.keys()].sort((p, q) => p - q)) {
      if (groups.length && x - groups.at(-1)!.at(-1)! < 30) groups.at(-1)!.push(x); else groups.push([x]);
    }
    return groups.map(g => { const x = (g[0]! + g.at(-1)!) / 2; return { x: x / width, y: columns.get(g[Math.floor(g.length / 2)]!)! / height }; });
  }, color);
  return found.map(p => ({ x: box.x + p.x * box.width, y: box.y + p.y * box.height }));
}

// Holds the first matching response, optionally changed, until delivered.
export async function hold(page: Page, pattern: RegExp, change?: (body: any) => unknown, reply?: Parameters<Route['fulfill']>[0]) {
  const received = Promise.withResolvers<void>(), released = Promise.withResolvers<void>(), delivered = Promise.withResolvers<void>();
  await page.route(pattern, async route => {
    try {
      let answer = reply;
      if (!answer) {
        const response = await route.fetch();
        answer = change ? { response, json: change(await response.json()) } : { response };
      }
      received.resolve(); await released.promise;
      await route.fulfill(answer).catch(() => undefined);
    } finally { delivered.resolve(); }
  }, { times: 1 });
  return { received: received.promise, deliver: async () => { released.resolve(); await delivered.promise; } };
}
// Lets an ignored late response reach the page before its state is checked.
export const settle = (page: Page) => page.evaluate(() => new Promise<void>(done => requestAnimationFrame(() => setTimeout(done))));
