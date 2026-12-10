// SPDX-License-Identifier: Apache-2.0
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { createLoader } from '../../src/api/client.ts';
import type { LoadState } from '../../src/api/client.ts';
import { expectedSeries, maxChartBytes } from '../../src/api/contracts.ts';

const health = () => Response.json({ status: 'ok', service: 'ada-market-framework', api_version: 1 });
const empty = () => Response.json({ schema_version: 1, series: expectedSeries, bars: [] });

test('uses the bounded local endpoints and publishes loading, connected, then empty', async () => {
  const states: LoadState[] = [];
  const fetcher: typeof fetch = async (input, options) => {
    assert.equal(options?.redirect, 'error');
    assert.equal(options?.credentials, 'omit');
    assert.ok(options?.signal);
    if (input === '/api/v1/health') return health();
    assert.match(String(input), /^\/api\/v1\/demo\/chart-bars\?symbol=SYNTHD&start=.+&end=.+$/);
    return empty();
  };
  await createLoader(state => states.push(state), fetcher).load();
  assert.deepEqual(states.map(({ kind, connected }) => [kind, connected]),
    [['loading', false], ['loading', true], ['empty', true]]);
});

test('rejects failed, malformed, non-JSON and oversized responses', async () => {
  for (const [response, message] of [
    [new Response(null, { status: 503 }), /HTTP 503/],
    [new Response('{', { headers: { 'Content-Type': 'application/json' } }), /Invalid JSON/],
    [new Response('{}'), /Expected a JSON/],
    [new Response(' '.repeat(maxChartBytes + 1), { headers: { 'Content-Type': 'application/json' } }), /byte limit/],
    [Response.json({ schema_version: 2 }), /Unsupported chart schema/],
  ] as const) {
    const states: LoadState[] = [];
    await createLoader(s => states.push(s), async url => url === '/api/v1/health' ? health() : response).load();
    const last = states.at(-1);
    assert.ok(last?.kind === 'error' && last.connected);
    assert.match(last.message, message);
  }
  const states: LoadState[] = [];
  await createLoader(s => states.push(s), async () => { throw new TypeError('SECRET'); }).load();
  assert.deepEqual(states.at(-1), { kind: 'error', connected: false, message: 'Could not reach the local Ada server.' });
});

test('a late response that ignores abort cannot overwrite a newer request', async () => {
  let latestSignal: AbortSignal | null | undefined;
  let chartRequests = 0;
  const seen = Promise.withResolvers<void>();
  const old = Promise.withResolvers<Response>();
  const states: LoadState[] = [];
  const loader = createLoader(state => states.push(state), async (url, init) => {
    if (url === '/api/v1/health') return health();
    if (++chartRequests === 1) {
      latestSignal = init?.signal;
      seen.resolve();
      return old.promise;
    }
    return empty();
  });
  const first = loader.load();
  await seen.promise;
  await loader.load();
  assert.ok(latestSignal?.aborted);
  assert.equal(states.at(-1)?.kind, 'empty');
  const count = states.length;
  old.resolve(Response.json({ schema_version: 32 }));
  await first;
  assert.equal(states.length, count);
});

test('times out and reports a sanitized error', async () => {
  const states: LoadState[] = [];
  await createLoader(s => states.push(s), async (_url, init) => new Promise((_resolve, reject) => {
    init?.signal?.addEventListener('abort', () => reject(init.signal?.reason), { once: true });
  }), 15).load();
  assert.deepEqual(states.at(-1), { kind: 'error', connected: false, message: 'Local API request timed out.' });
});