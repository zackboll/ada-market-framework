// SPDX-License-Identifier: Apache-2.0
import assert from 'node:assert/strict';
import test from 'node:test';
import { createResearchClient, ObsoleteRequest, ResearchRequestError } from '../../src/api/research-client.ts';
import { chartCoordinate, decodePage, decodeSettings, decodeStatus, money, percent, ratio, runId,
  type Summary } from '../../src/api/research-contracts.ts';

const instance = '1'.repeat(32), id = `${instance}-1`, hash = 'f'.repeat(64), token = 'b'.repeat(64);
const key = { provider: 'synthetic', symbol: 'INVENTED', feed: 'synthetic', adjustment: 'raw', timeframe: '1Day', currency: 'USD', asof: '2000-01-01' };
const settings = { schema_version: 1, series: [1], replay_start: '2000-01-03', evaluation_start: '2000-01-04',
  replay_end: '2000-01-05', missing_policy: 'allow-missing', starting_capital: '2.00000000', maximum_target_quantity: '1.00000000',
  fixed_commission: '0.00000000', commission_bps: 0, slippage_bps: 0, periods_per_year: 252,
  strategy: { type: 'cash', parameters: {} } };

test('exact monetary and share grammar; extended ratios do not go through binary64 for percentage display', () => {
  assert.equal(money('9'.repeat(29) + '.99999999'), '9'.repeat(29) + '.99999999');
  for (const value of [1, '1', '.00000000', '00.00000000', '1.00000000\n', '-0.00000000', '9'.repeat(30) + '.00000000']) {
    assert.throws(() => money(value));
  }
  assert.equal(percent(null), 'Unavailable');
  assert.equal(percent('-1.5E-02'), '-1.5%');
  assert.equal(percent('7.1234567E+1700'), '7.1234567e1702%');
  assert.throws(() => chartCoordinate('7.1234567E+1700'));
  assert.throws(() => chartCoordinate('7.1234567E-1700'));
  assert.equal(chartCoordinate('0.000E+00'), 0);
  for (const value of ['NaN', 'Infinity', '1', '1.0E+99999', '1.0E-01\n', null]) assert.throws(() => ratio(value));
  assert.equal(decodeSettings(settings, 1).starting_capital, '2.00000000');
  assert.throws(() => decodeSettings({ ...settings, starting_capital: 2 }, 1));
  assert.throws(() => decodeSettings({ ...settings, series: [1, 1] }, 2));
  assert.throws(() => decodeSettings({ ...settings, database: '/fake' }, 1));
});

test('results are not fungible across runs, series or cursor boundaries', () => {
  const summary = { who: { id, hash }, sessions: 3, warmup: 1, positions: [{ key }], rule: settings.strategy,
    effective: settings, events: 0 } as unknown as Summary;
  const bar = { timestamp: '2000-01-04T05:00:00Z', open: '1.00000000', high: '1.00000000', low: '1.00000000',
    close: '1.00000000', volume: '0.00000000' };
  const row = { index: 2, bar, warmup: false, available_at: '2000-01-04T21:00:00Z', fast: null, slow: null, fill: null };
  const data = { schema_version: 1, run_id: id, run_sha256: hash, after: 0, extent: 3, slot: 1, series: key,
    disposition: null, rows: [row], next_after: null };
  const q = { after: 0, slot: 1 };
  assert.equal(decodePage(data, 'bars', summary, q).rows.length, 1);
  for (const changed of [{ run_id: `${instance}-2` }, { run_sha256: '0'.repeat(64) }, { after: 1 }, { extent: 2 },
    { series: { ...key, asof: '2000-01-02' } }, { next_after: 2 }, { rows: [row, row] }, { rows: [{ ...row, warmup: true }] },
    { rows: [{ ...row, fill: [1, 'buy'] }] }]) assert.throws(() => decodePage({ ...data, ...changed }, 'bars', summary, q));
  assert.equal(runId(id), id);
  assert.throws(() => runId(`${instance}-9223372036854775808`));
  assert.throws(() => runId(`${instance}-01`));
  const status = { schema_version: 1, instance, revision: '1', run_id: id, state: 'completed', run_sha256: hash, diagnostic: null,
    elapsed_ms: { capturing: 2, simulating: 1, hashing: 0, projecting: 0 } };
  assert.equal(decodeStatus(status, instance).hash, hash);
  assert.throws(() => decodeStatus({ ...status, state: 'failed' }, instance));
  assert.throws(() => decodeStatus(status, '0'.repeat(32)));
});

test('a superseded 401 cannot clear a newer session; a current 401 wipes all authorization', async () => {
  const responses: ((r: Response) => void)[] = [];
  const requests: string[] = [];
  let locks = 0;
  const json = () => Response.json({});
  const client = createResearchClient(() => locks++, (url, options) => {
    assert.equal(options?.credentials, 'omit'); assert.equal(options?.redirect, 'error');
    assert.match(String(url), /^\/api\/v1\/research\//);
    assert.ok(!String(url).includes(token)); requests.push(String(url));
    return new Promise(resolve => responses.push(resolve));
  });
  const first = client.unlock(token, v => v);
  responses.shift()!(json()); await first;
  const obsolete = client.status(v => v);
  client.lock();
  const second = client.unlock(token, v => v);
  responses.pop()!(json()); await second;
  responses.shift()!(new Response(null, { status: 401 }));
  await assert.rejects(obsolete, ObsoleteRequest);
  assert.equal(locks, 1);
  const status = client.status(v => v);
  responses.shift()!(new Response(null, { status: 401 }));
  await assert.rejects(status, ResearchRequestError);
  assert.equal(locks, 2);
  await assert.rejects(client.status(v => v), ObsoleteRequest);
  assert.equal(requests.length, 4);
});

test('a timed-out admission never retries or changes the authorized session', async () => {
  let posts = 0;
  const client = createResearchClient(() => assert.fail('unexpected lock'), (_url, init) => {
    if (init?.method !== 'POST') return Promise.resolve(Response.json({}));
    posts++;
    return new Promise((_, reject) => init.signal?.addEventListener('abort', () => reject(init.signal?.reason)));
  }, 10);
  await client.unlock(token, v => v);
  await assert.rejects(client.run(decodeSettings(settings, 1), `${instance}-0`, v => v), /timed out/);
  await client.status(v => v);
  assert.equal(posts, 1);
});