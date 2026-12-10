// SPDX-License-Identifier: Apache-2.0
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdtemp, rm } from 'node:fs/promises';
import { createServer } from 'node:net';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { setTimeout as delay } from 'node:timers/promises';
import { expect, test as base } from '@playwright/test';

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