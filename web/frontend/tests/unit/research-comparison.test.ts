// SPDX-License-Identifier: Apache-2.0
import assert from 'node:assert/strict';
import test from 'node:test';
import type { Time } from 'lightweight-charts';
import { decodeBenchmark } from '../../src/api/research-comparison-contracts.ts';
import { decodeStatus } from '../../src/api/research-contracts.ts';
import { decodeMinuteConfiguration, decodeMinuteSettings } from '../../src/api/research-minute-contracts.ts';
import { gapped, lonely } from '../../src/charts/research-comparison-chart.ts';
import { bpsPercent } from '../../src/components/research-benchmark.ts';
import { brief, elapsed } from '../../src/components/research-comparison.ts';
import { configuration, settings } from '../research-minute-sample.ts';

const shares = (series: unknown, quantity: unknown) => ({ mode: 'fixed_shares', series, shares: quantity });
const capital = (series: unknown, allocation_bps: unknown) => ({ mode: 'allocated_capital', series, allocation_bps });

test('a benchmark is one of three exact forms for a selected series', () => {
  const decode = (value: unknown) => decodeBenchmark(value, [1, 3], '10.00000000');
  for (const valid of [{ mode: 'cash' }, shares(3, '0.00000000'), shares(1, '10.00000000'), capital(1, 0), capital(3, 10_000)]) assert.deepEqual(decode(valid), valid);
  for (const bad of [null, [], {}, { mode: 'none' }, { mode: 'cash', series: 1 }, shares(2, '1.00000000'), shares('1', '1.00000000'), shares(1, '10.00000001'), shares(1, '1'), shares(1, 1),
    shares(1, '-1.00000000'), { ...shares(1, '1.00000000'), allocation_bps: 1 }, capital(1, 10_001), capital(1, -1), capital(1, 1.5), capital(1, '1'), capital(1, NaN)]) assert.throws(() => decode(bad), JSON.stringify(bad));
});

test('settings without a benchmark are unchanged, and the startup document cannot name one', () => {
  assert.equal('benchmark' in decodeMinuteSettings(settings, 1), false);
  assert.deepEqual(decodeMinuteSettings({ ...settings, benchmark: { mode: 'cash' } }, 1).benchmark, { mode: 'cash' });
  assert.throws(() => decodeMinuteSettings({ ...settings, benchmark: undefined }, 1));
  assert.throws(() => decodeMinuteConfiguration({ ...configuration, settings: { ...settings, benchmark: { mode: 'cash' } } }));
});

test('only minute status knows the comparison', () => {
  const instance = '1'.repeat(32), base = { schema_version: 2, instance, revision: '1', run_id: `${instance}-1`, run_sha256: null, diagnostic: null, elapsed_ms: null };
  const times = { capturing: 1, simulating: 1, hashing: 1, projecting: 1 }, more = { benchmark_admission: 0, benchmark_simulation: 1, benchmark_analysis: 1, benchmark_identity: 1 };
  assert.equal(decodeStatus({ ...base, state: 'comparing' }, instance, 2).state, 'comparing');
  assert.equal(decodeStatus({ ...base, state: 'failed', diagnostic: 'benchmark_failed' }, instance, 2).failure, 'benchmark_failed');
  assert.throws(() => decodeStatus({ ...base, schema_version: 1, state: 'comparing' }, instance));
  assert.throws(() => decodeStatus({ ...base, schema_version: 1, state: 'failed', diagnostic: 'benchmark_failed' }, instance));
  const done = { ...base, state: 'completed', run_sha256: 'a'.repeat(64) };
  for (const elapsed_ms of [times, { ...times, ...more }]) decodeStatus({ ...done, elapsed_ms }, instance, 2);
  assert.throws(() => decodeStatus({ ...done, elapsed_ms: { ...times, benchmark_simulation: 1 } }, instance, 2));
  assert.throws(() => decodeStatus({ ...done, schema_version: 1, elapsed_ms: { ...times, ...more } }, instance));
});

test('an undefined value leaves a hole that no line crosses', () => {
  const items = [1, 2, null, 3, null, null, 4, 5].map((value, i) => ({ time: i as Time, value }));
  assert.deepEqual(gapped(items), [{ time: 0, value: 1 }, { time: 1, value: 2, color: 'transparent' }, { time: 2 }, { time: 3, value: 3, color: 'transparent' }, { time: 4 }, { time: 5 },
    { time: 6, value: 4 }, { time: 7, value: 5 }]);
  assert.deepEqual(items.map((_, i) => lonely(items, i)), [false, false, false, true, false, false, false, false]);
  assert.equal(lonely([{ value: 1 }], 0), true);
});

test('rounded text keeps signs, small values and absence', () => {
  assert.equal(brief(null), 'Unavailable');
  assert.equal(brief('1.41843971631205674E-01', 2, '%'), '14.1844%');
  assert.equal(brief('-1.00000000000000000E-20', 2, '%'), '-1.000e-18%');
  assert.equal(brief('0.00000000000000000E+00', 2, '%'), '0.0000%');
  assert.equal(brief('1.00000000000000000E-4000'), '1.00000000000000000E-4000');
  assert.deepEqual([0, 1, 3333, 10_000].map(bpsPercent), ['0.00%', '0.01%', '33.33%', '100.00%']);
  assert.equal(elapsed('2024-01-03T00:04:00Z', '2025-01-01T14:31:00Z'), '364 d 14 h 27 min');
  assert.equal(elapsed('1969-12-31T23:59:59Z', '1970-01-01T00:00:00Z'), '1 s');
});
