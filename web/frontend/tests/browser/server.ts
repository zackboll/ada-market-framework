// SPDX-License-Identifier: Apache-2.0
import { execFileSync, spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdtemp, readFile, readdir, rm, writeFile } from 'node:fs/promises';
import { createServer } from 'node:net';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { setTimeout as delay } from 'node:timers/promises';
import { expect, test as base } from '@playwright/test';
import type { Bar } from '../../src/api/contracts.ts';
import type { HistoricalQuery } from '../../src/api/history-contracts.ts';

const binary = fileURLToPath(new URL('../../../../build/bin/market-terminal', import.meta.url));

async function listen(port: number): Promise<number> {
  const reservation = createServer().listen(port, '127.0.0.1');
  await once(reservation, 'listening');
  const address = reservation.address();
  if (!address || typeof address === 'string') throw new Error('Expected a loopback socket');
  await new Promise<void>((resolve, reject) => reservation.close(error => error ? reject(error) : resolve()));
  return address.port;
}

export const test = base.extend<object, { terminalOrigin: string }>({
  terminalOrigin: [async ({}, use) => {
    const port = await listen(0);
    const origin = `http://127.0.0.1:${port}`;
    const cwd = await mkdtemp(join(tmpdir(), 'market-terminal-'));
    const server = spawn(binary, ['--port', String(port)], { cwd, env: { LANG: 'C', TZ: 'UTC', HOME: cwd } });
    let log = '';
    for (const stream of [server.stdout, server.stderr]) stream.on('data', (data: Buffer) => {
      log = (log + data.toString()).slice(-4096);
    });
    let launchError: Error | undefined;
    server.on('error', error => { launchError = error; });
    const closed = new Promise<number | null>(resolve => server.once('close', resolve));
    try {
      let ready = false;
      for (let i = 0; i < 100; i++) {
        if (launchError || server.exitCode !== null) break;
        const health = await fetch(`${origin}/api/v1/health`, { signal: AbortSignal.timeout(250) }).catch(() => undefined);
        if (health?.ok) { await health.text(); ready = true; break; }
        await delay(50);
      }
      if (!ready) throw new Error(`Ada terminal did not start: ${launchError?.message ?? log}`);
      await use(origin);
    } finally {
      server.kill('SIGTERM');
      // This timer is canceled on normal shutdown; don't hold up exit.
      const timer = setTimeout(() => server.kill('SIGKILL'), 6_000);
      try {
        expect(await closed, log).toBe(0);
        expect(log).toContain('market-server: stopped');
        expect(await listen(port)).toBe(port);
      } finally {
        clearTimeout(timer);
        await rm(cwd, { recursive: true, force: true });
      }
    }
  }, { scope: 'worker', timeout: 15_000 }],
});

const historical = fileURLToPath(new URL('../../../../build/bin/market-history-terminal', import.meta.url));
const fixture = fileURLToPath(new URL('./history-fixture.py', import.meta.url));
export const inventedToken = 'a0123456789BCDEF'.repeat(4);

export async function withHistory<T>(seed: 'seed' | 'empty' | 'minute' | 'minute-studies', use: (server: {
  origin: string; oracle: (query: HistoricalQuery) => readonly Bar[];
  indicatorOracle: () => (number | null)[][];
  // Compares columns of server strings with the Decimal reference; throws on a difference.
  checkSamples: (query: HistoricalQuery & { configs: string; from: string }, columns: (string | null)[][]) => void;
  busy: (action: () => Promise<void>) => Promise<void>; stop: () => Promise<void>;
  restart: (minuteHistory: boolean) => Promise<void>;
}) => Promise<T>): Promise<T> {
  const port = await listen(0);
  const origin = `http://127.0.0.1:${port}`;
  const cwd = await mkdtemp(join(tmpdir(), 'market-history-terminal-invented-'));
  const db = join(cwd, 'invented.sqlite3');
  const tokenFile = join(cwd, 'invented-token');
  const env = { LANG: 'C', TZ: 'America/New_York', HOME: cwd };
  try {
    execFileSync('/usr/bin/python3', ['-B', fixture, seed, db], { cwd, env, timeout: 5_000 });
    await writeFile(tokenFile, inventedToken + '\n', { mode: 0o600 });
    const before = await readFile(db);
    // One server process at a time, always on the same port and database.
    function launch(minuteHistory: boolean) {
      const server = spawn(historical, ['--db', db, '--token-file', tokenFile, '--port', String(port),
        ...(minuteHistory ? ['--minute-history'] : [])], { cwd, env: { ...env, PATH: '/nonexistent' } });
      let log = '';
      for (const stream of [server.stdout, server.stderr]) stream.on('data', (data: Buffer) => { log += data.toString(); });
      const closed = once(server, 'close');
      let stopping: Promise<void> | undefined;
      const stop = () => stopping ??= (async () => {
        server.kill('SIGTERM');
        const timer = setTimeout(() => server.kill('SIGKILL'), 6_000);
        try {
          expect((await closed)[0]).toBe(0);
          expect(log === 'market-history-terminal: ready\nmarket-history-terminal: stopped\n').toBe(true);
          expect(await listen(port)).toBe(port);
        } finally { clearTimeout(timer); }
      })();
      const ready = async () => {
        for (let i = 0; i < 100 && server.exitCode === null; i++) {
          const response = await fetch(`${origin}/api/v1/health`, { signal: AbortSignal.timeout(250) }).catch(() => undefined);
          if (response?.ok) { await response.text(); return true; }
          await delay(50);
        }
        return false;
      };
      return { stop, ready };
    }
    let current = launch(seed.startsWith('minute'));
    const stop = () => current.stop();
    try {
      expect(await current.ready()).toBe(true);
      return await use({ origin, stop,
        restart: async minuteHistory => {
          await stop();
          current = launch(minuteHistory);
          expect(await current.ready()).toBe(true);
        },
        indicatorOracle: () => JSON.parse(execFileSync('/usr/bin/python3', ['-B', fixture, 'indicators', db],
          { cwd, env, timeout: 5_000, encoding: 'utf8' })) as (number | null)[][],
        checkSamples: (query, columns) => {
          execFileSync('/usr/bin/python3', ['-B', fixture, 'check', db, JSON.stringify(query)],
            { cwd, env, timeout: 5_000, input: JSON.stringify(columns), encoding: 'utf8' });
        },
        oracle: query => JSON.parse(execFileSync('/usr/bin/python3', ['-B', fixture, 'oracle', db, JSON.stringify(query)],
          { cwd, env, timeout: 5_000, encoding: 'utf8' })) as Bar[],
        busy: async action => {
          const holder = spawn('/usr/bin/python3', ['-B', fixture, 'busy', db], { cwd, env });
          const released = once(holder, 'close');
          const timer = setTimeout(() => holder.kill('SIGKILL'), 8_000);
          try {
            const [chunk] = await Promise.race([once(holder.stdout, 'data'), released]);
            expect(String(chunk)).toBe('locked\n');
            await action();
          } finally {
            holder.stdin.end();
            try { expect((await released)[0]).toBe(0); } finally { clearTimeout(timer); }
          }
        },
      });
    } finally {
      await stop();
      expect((await readFile(db)).equals(before)).toBe(true);
      expect((await readdir(cwd)).sort()).toEqual(['invented-token', 'invented.sqlite3']);
    }
  } finally { await rm(cwd, { recursive: true, force: true }); }
}