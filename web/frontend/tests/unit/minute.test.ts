// SPDX-License-Identifier: Apache-2.0
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { createHistoricalClient } from '../../src/api/history-client.ts';
import { capabilityHeader, decodeMinuteAvailability, decodeMinuteBars, intervalEnd, minuteCapability, minuteLabel,
  minuteSeconds } from '../../src/api/minute-contracts.ts';
import { describeJumps, describeMinute, minuteInput, minuteRange, timeJumps } from '../../src/components/minutes.ts';

const token = 'aB12'.repeat(16); // Invented.
const series = { provider: 'alpaca', symbol: 'TEST.A', feed: 'sip', adjustment: 'raw',
  timeframe: '1Min', currency: 'USD', asof: '2024-12-31' } as const;
const daily = { ...series, timeframe: '1Day' } as const;
const query = { series, start: '2024-01-02T23:58:00Z', end: '2024-01-03T00:05:00Z' };
const row = { timestamp: '2024-01-02T23:58:00Z', open: '1.00000000', high: '3.00000000', low: '0.00000001',
  close: '1.00000001', volume: '9999999999.99999999' };
const at = (timestamp: string) => ({ ...row, timestamp });
const reply = (bars: unknown[], change: object = {}) => ({ schema_version: 1, series, interval_seconds: 60, bars, ...change });
const empty = { schema_version: 1 as const, series, observation_count: '0', first_timestamp: null, last_timestamp: null, window: null };
const first = '2024-01-02T14:30:00Z';
const last = '2024-01-02T14:39:00Z';
const stored = { ...empty, observation_count: '9', first_timestamp: first, last_timestamp: last,
  window: { start: first, end: last, observation_count: 9 } };

test('minute labels are canonical whole UTC minutes with a representable end, in any time zone', () => {
  const zone = process.env.TZ;
  try {
    for (const TZ of ['America/New_York', 'Asia/Kolkata', 'Pacific/Auckland']) {
      process.env.TZ = TZ;
      // The first label is inside the hour New York skips on this date.
      assert.equal(minuteSeconds('2024-03-10T02:30:00Z'), 1_710_037_800);
      assert.equal(intervalEnd('2024-02-28T23:59:00Z'), '2024-02-29T00:00:00Z');
      assert.equal(intervalEnd('0001-01-01T00:00:00Z'), '0001-01-01T00:01:00Z');
      assert.deepEqual(minuteRange('2024-03-10T02:30', '2024-03-10T02:31'),
        { start: '2024-03-10T02:30:00Z', end: '2024-03-10T02:31:00Z' });
      assert.equal(minuteInput('2024-03-10T02:30:00Z'), '2024-03-10T02:30');
    }
  } finally { if (zone === undefined) delete process.env.TZ; else process.env.TZ = zone; }
  for (const bad of ['2024-01-02T14:30:01Z', '2024-01-02T14:30:60Z', '2024-01-02T14:30Z', '2024-01-02T14:30:00+00:00',
    '2024-02-30T14:30:00Z', '2024-01-02T14:30:00Z\n', '9999-12-31T23:59:00Z', 0, null]) assert.throws(() => minuteLabel(bad));
  for (const [start, end] of [['', '2024-01-02T14:30'], ['2024-01-02T14:30:01', '2024-01-02T14:31'],
    ['2024-01-02T14:31', '2024-01-02T14:30'], ['2024-01-02', '2024-01-02'], ['2024-02-30T00:00', '2024-03-01T00:00']]) {
    assert.throws(() => minuteRange(start!, end!));
  }
});

test('minute bars keep exact values across midnight and reject every contract violation', () => {
  const bars = [row, at('2024-01-02T23:59:00Z'), at('2024-01-03T00:00:00Z'), { ...at('2024-01-03T00:05:00Z'), close: '1.00000002' }];
  assert.deepEqual(decodeMinuteBars(reply(bars), query), reply(bars));
  assert.deepEqual(decodeMinuteBars(reply([]), query).bars, []);
  for (const bad of [[bars[1], bars[0]], [row, row], [at('2024-01-02T23:57:00Z')], [at('2024-01-03T00:06:00Z')],
    [at('2024-01-02T23:58:01Z')], [{ ...row, close: '1.0000001' }], [{ ...row, close: 1 }], [{ ...row, high: '1.00000000' }],
    [{ ...row, extra: 1 }]]) assert.throws(() => decodeMinuteBars(reply(bad), query));
  for (const change of [{ interval_seconds: 86400 }, { interval_seconds: '60' }, { schema_version: 2 }, { extra: 1 }, { bars: {} },
    { series: daily }, { series: { ...series, asof: '2024-12-30' } }]) assert.throws(() => decodeMinuteBars(reply(bars, change), query));
  assert.throws(() => decodeMinuteBars(reply([], { series: daily }), { ...query, series: daily }));

  const start = minuteSeconds('2024-01-02T00:00:00Z');
  const many = Array.from({ length: 1001 }, (_, i) => at(new Date((start + i * 60) * 1000).toISOString().slice(0, 19) + 'Z'));
  const wide = { series, start: many[0]!.timestamp, end: many.at(-1)!.timestamp };
  assert.equal(decodeMinuteBars(reply(many.slice(0, 1000)), wide).bars.length, 1000);
  assert.throws(() => decodeMinuteBars(reply(many), wide));
});

test('minute availability ties its window to the stored extent, the limit and the paging anchor', () => {
  assert.deepEqual(decodeMinuteAvailability(empty, series), empty);
  assert.deepEqual(decodeMinuteAvailability(stored, series), stored);
  const window = (start: string, end: string, observation_count: number) => ({ ...stored, window: { start, end, observation_count } });
  const middle = '2024-01-02T14:34:00Z';
  const before = window(first, '2024-01-02T14:33:00Z', 4);
  const after = window('2024-01-02T14:35:00Z', last, 5);
  assert.deepEqual(decodeMinuteAvailability(before, series, { before: middle }), before);
  assert.deepEqual(decodeMinuteAvailability(after, series, { after: middle }), after);
  const none = { ...stored, window: null };
  assert.equal(decodeMinuteAvailability(none, series, { before: first }).window, null);
  assert.equal(decodeMinuteAvailability(none, series, { after: last }).window, null);
  assert.throws(() => decodeMinuteAvailability(none, series));
  assert.throws(() => decodeMinuteAvailability(none, series, { before: middle }));
  assert.throws(() => decodeMinuteAvailability(none, series, { after: middle }));
  assert.throws(() => decodeMinuteAvailability(before, series, { after: middle }));
  assert.throws(() => decodeMinuteAvailability(after, series, { before: middle }));
  assert.throws(() => decodeMinuteAvailability(before, series));
  for (const bad of [window(first, last, 0), window(first, last, 1), window(first, last, 10), window(first, last, 1001),
    window(first, first, 2), window(last, first, 9), window(middle, last, 6), window(middle, last, 7),
    window('2024-01-02T14:29:00Z', last, 9), window(first, '2024-01-02T14:40:00Z', 9), window('2024-01-02T14:30:01Z', last, 9),
    { ...stored, window: { start: first, end: last, observation_count: '9' } }, { ...stored, observation_count: 9 },
    { ...stored, observation_count: '1' }, { ...stored, last_timestamp: first }, { ...stored, series: daily },
    { ...stored, suggested_range: null }, { ...empty, window: stored.window }, { ...empty, first_timestamp: first }]) {
    assert.throws(() => decodeMinuteAvailability(bad, series));
  }
  // A crowded UTC date: 1,001 rows, of which the last 1,000 are offered.
  const crowded = { ...empty, observation_count: '1001', first_timestamp: '2024-01-02T00:00:00Z', last_timestamp: '2024-01-02T16:40:00Z',
    window: { start: '2024-01-02T00:01:00Z', end: '2024-01-02T16:40:00Z', observation_count: 1000 } };
  assert.deepEqual(decodeMinuteAvailability(crowded, series), crowded);
});

test('time jumps state missing labels without a reason and never add rows', () => {
  const bars = [first, '2024-01-02T14:31:00Z', '2024-01-02T14:33:00Z', '2024-01-05T14:33:00Z'].map(at);
  assert.deepEqual(timeJumps(bars), [{ after: bars[1]!.timestamp, before: bars[2]!.timestamp, missing: 1 },
    { after: bars[2]!.timestamp, before: bars[3]!.timestamp, missing: 4319 }]);
  assert.equal(bars.length, 4);
  assert.match(describeJumps(timeJumps(bars)), /^2 time jumps, .*14:31:00Z → .*14:33:00Z \(1 minute label not stored\)/);
  assert.doesNotMatch(describeJumps(timeJumps(bars)), /clos|holiday|session/i);
  assert.equal(describeJumps([]), 'No time jumps between loaded observations.');
  assert.match(describeJumps(Array(7).fill(timeJumps(bars)[0])), /; and 2 more/);
  assert.match(describeMinute(bars, 2), /^Observation 3 of 4\. .*interval end 2024-01-02T14:34:00Z, excluded\. Publication time is not stored\./);
  assert.match(describeMinute(bars, 2), /Time jump from 2024-01-02T14:31:00Z: 1 minute label not stored\. Time jump to 2024-01-05/);
  assert.doesNotMatch(describeMinute(bars, 0), /jump/);
  assert.equal(describeMinute(bars, 4), '');
});

test('the capability follows the latest authorized symbol page and minute requests stay typed', async () => {
  const urls: URL[] = [];
  let advertised: string | null = minuteCapability;
  let status = 200;
  const client = createHistoricalClient(async url => {
    const parsed = new URL(String(url), 'http://invented.invalid');
    urls.push(parsed);
    if (status !== 200) return Response.json({ error: { code: 'minute_history_disabled', message: 'x' } }, { status });
    if (parsed.pathname.endsWith('minute-bars')) return Response.json(reply([]));
    if (parsed.pathname.endsWith('minute-availability')) return Response.json(empty);
    return Response.json({ schema_version: 1, symbols: [], next_after: null },
      { headers: advertised === null ? {} : { [capabilityHeader]: advertised } });
  });
  assert.equal(client.minuteHistory(), false);
  await client.unlock(token);
  assert.equal(client.minuteHistory(), true);
  assert.equal((await client.minuteBars(query)).kind, 'success');
  assert.equal((await client.minuteAvailability(series)).kind, 'success');
  await client.minuteAvailability(series, { before: first });
  await client.minuteAvailability(series, { after: last });
  assert.deepEqual(urls.slice(1).map(url => url.pathname), ['/api/v1/history/minute-bars',
    ...Array(3).fill('/api/v1/history/minute-availability')]);
  assert.deepEqual(urls.slice(1).map(url => Object.fromEntries(url.searchParams)), [{ ...series, start: query.start, end: query.end },
    { ...series }, { ...series, before: first }, { ...series, after: last }]);
  const count = urls.length;
  assert.deepEqual(await client.minuteAvailability(daily), { kind: 'error', failure: 'unsupported_series' });
  assert.deepEqual(await client.minuteBars({ ...query, series: daily }), { kind: 'error', failure: 'unsupported_series' });
  assert.throws(() => client.minuteBars({ ...query, start: '2024-01-02T23:58:01Z' }));
  assert.throws(() => client.minuteBars({ ...query, start: query.end, end: query.start }));
  assert.throws(() => client.minuteAvailability(series, { before: 'x' }));
  assert.equal(urls.length, count);
  status = 403;
  assert.deepEqual(await client.minuteBars(query), { kind: 'error', failure: 'minute_disabled' });
  status = 200;
  for (advertised of [null, 'minute-bars-v2', '']) {
    await client.symbols();
    assert.equal(client.minuteHistory(), false);
  }
  advertised = minuteCapability;
  await client.symbols();
  assert.equal(client.minuteHistory(), true);
  client.lock();
  assert.equal(client.minuteHistory(), false);
});
