// SPDX-License-Identifier: Apache-2.0
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { decodeAnalysis, studies } from '../../src/api/analysis.ts';
import { createHistoricalClient } from '../../src/api/history-client.ts';
import { utcRange } from '../../src/api/history-contracts.ts';

const series = { provider: 'synthetic', symbol: 'EXAMPLE', feed: 'synthetic', adjustment: 'raw',
  timeframe: '1Day', currency: 'USD', asof: '2024-12-31' } as const;
const query = { series, ...utcRange('2024-01-01', '2024-01-03'), configs: ['s2', 'm1_2_2'], from: '' };
const bars = [1, 2, 3].map(i => ({ timestamp: `2024-01-0${i}T05:00:00Z`, open: '1.00000000', high: '2.00000000',
  low: '1.00000000', close: '2.00000000', volume: '0.00000000' }));
const zero = '0.00000000000000000000E+0000';
const two = '2.00000000000000000000E+0000';
const calculation = { first_timestamp: bars[0]!.timestamp, preceding_observations: 0, observations_processed: 3, full_stored_prefix: true };
const sma = { config: 's2', values: [null, two, two] };
const macd = { config: 'm1_2_2', line: [null, zero, zero], signal: [null, null, zero], histogram: [null, null, zero] };
const response = { schema_version: 1, series, bars, calculation, indicators: [sma, macd] };

test('analysis rejects malformed, mismatched and misaligned snapshots including warm-up readiness', () => {
  assert.deepEqual(decodeAnalysis(response, query).indicators[1]?.outputs[1]?.values, macd.signal);
  for (const invalid of [{ extra: 1 }, { schema_version: 2 }, { series: { ...series, currency: 'CAD' } },
    { bars: bars.toReversed() }, { bars: [bars[0], bars[0], bars[2]] }, { calculation: { ...calculation, extra: 1 } },
    { calculation: { ...calculation, preceding_observations: -1 } }, { calculation: { ...calculation, observations_processed: 2 } },
    { calculation: { ...calculation, first_timestamp: null } }, { calculation: { ...calculation, full_stored_prefix: false } },
    { indicators: [macd, sma] }, { indicators: [sma] }, { indicators: [{ ...sma, config: 's1' }, macd] },
    ...[{ line: [null, null, zero] }, { signal: macd.line }, { signal: [null] }, { histogram: [null, null, null] },
      { extra: 1 }].map(patch => ({ indicators: [sma, { ...macd, ...patch }] }))]) {
    assert.throws(() => decodeAnalysis({ ...response, ...invalid }, query));
  }
  for (const sample of [null, '0', 0, 'NaN', 'Infinity', '1e400', '1.234', two + '\n', two.slice(1),
    two.replace('+0000', '+0309'), two.replace('+0000', '-9999')]) {
    assert.throws(() => decodeAnalysis({ ...response, indicators: [sma, { ...macd, line: [null, sample, zero] }] }, query));
  }
  const tiny = '-1.00000000000000000000E-0400';
  const parsed = decodeAnalysis({ ...response, indicators: [sma, { ...macd, line: [null, tiny, zero] }] }, query);
  assert.equal(parsed.indicators[1]?.outputs[0]?.values[1], tiny);
  assert.ok(Object.is(Number(tiny), -0));
});

test('configuration limits and multi-output schemas', () => {
  const maximum = 's4096-s4095-e4096-e4095-b4096_99.999-r4096-m4095_4096_4096-a4096';
  assert.equal(studies(maximum.split('-')).length, 8);
  for (const code of ['', 'x1', 's0', 'e01', 'a4097', 'r1-r2', 's1-s1', 's1-e1-e2-s2-s3', 'm1_1_1',
    'b1_0', 'b2_2.0', 'b3_1e2', 'b2_100.001', 'b2_0.0001', 'm2_1_1', maximum + '-a1']) {
    assert.throws(() => studies(code.split('-')));
  }
  const bands = { config: 'b2_2', middle: sma.values, upper: sma.values, lower: [null, '-' + two, two], standard_deviation: sma.values };
  const input = { ...query, configs: [bands.config] };
  assert.equal(decodeAnalysis({ ...response, indicators: [bands] }, input).indicators[0]?.outputs.length, 4);
  assert.throws(() => decodeAnalysis({ ...response, indicators: [{ ...bands, upper: [] }] }, input));
  assert.throws(() => decodeAnalysis(response, { ...query, from: '2024-01-02' }));
});

test('superseded analysis 401, Lock and current 401 cannot publish or reuse authorization', async () => {
  const late = Promise.withResolvers<Response>();
  const second = Promise.withResolvers<Response>();
  const replies = [late.promise, Promise.resolve(Response.json(response)), second.promise,
    Promise.resolve(new Response(null, { status: 401 }))];
  const client = createHistoricalClient(async url => {
    if (String(url).includes('/symbols?')) return Response.json({ schema_version: 1, symbols: [], next_after: null });
    assert.match(String(url), /^\/api\/v1\/history\/analysis\?.*indicators=s2-m1_2_2$/);
    return replies.shift()!;
  });
  await client.unlock('ab'.repeat(32));
  const obsolete = client.analysis(query);
  assert.equal((await client.analysis(query)).kind, 'success');
  late.resolve(new Response(null, { status: 401 }));
  assert.equal((await obsolete).kind, 'obsolete');
  const pending = client.analysis(query);
  client.lock();
  second.resolve(Response.json(response));
  assert.equal((await pending).kind, 'obsolete');
  await client.unlock('ab'.repeat(32));
  assert.deepEqual(await client.analysis(query), { kind: 'error', failure: 'unauthorized' });
  assert.deepEqual(await client.symbols(), { kind: 'error', failure: 'unauthorized' });
});