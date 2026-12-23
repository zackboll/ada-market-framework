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

test('minute availability counts agree with each other and with the minutes that can hold them', () => {
  const minuteAt = (index: number) => new Date(Date.UTC(2024, 0, 2) + index * 60_000).toISOString().slice(0, 19) + 'Z';
  // Stored count and extent, then the offered window, as minute indexes.
  const info = (count: number | string, from: number, to: number, window: [number, number, number] | null) => ({ ...empty,
    observation_count: String(count), first_timestamp: minuteAt(from), last_timestamp: minuteAt(to),
    window: window && { start: minuteAt(window[0]), end: minuteAt(window[1]), observation_count: window[2] } });
  const accept = (value: ReturnType<typeof info>, anchor?: { before: string } | { after: string }) =>
    assert.deepEqual(decodeMinuteAvailability(value, series, anchor), value);
  const reject = (value: ReturnType<typeof info>, anchor?: { before: string } | { after: string }) =>
    assert.throws(() => decodeMinuteAvailability(value, series, anchor), /Invalid minute history/);

  // The latest window holds exactly min(stored, 1000) rows.
  accept(info(1, 0, 0, [0, 0, 1]));
  accept(info(9, 0, 9, [0, 9, 9]));
  accept(info(999, 0, 999, [0, 999, 999]));
  accept(info(1000, 0, 999, [0, 999, 1000]));
  accept(info(1000, 0, 500_000, [0, 500_000, 1000]));
  accept(info(1001, 0, 1000, [1, 1000, 1000]));
  accept(info('5000', 0, 9000, [4000, 9000, 1000]));
  reject(info(9, 0, 9, [0, 9, 2]));
  reject(info(9, 0, 9, [0, 9, 8]));
  reject(info(1000, 0, 1500, [0, 1500, 999]));
  reject(info(1001, 0, 1500, [1, 1500, 999]));
  // A window over the whole extent holds every row, with or without an anchor.
  reject(info(1001, 0, 1500, [0, 1500, 1000]));
  const beyond = { before: minuteAt(5000) };
  accept(info(9, 0, 9, [0, 9, 9]), beyond);
  reject(info(9, 0, 9, [0, 9, 2]), beyond);
  reject(info(1001, 0, 1500, [0, 1500, 1000]), beyond);
  // A window without a stored endpoint leaves out at least that row.
  accept(info(9, 0, 20, [0, 10, 8]), { before: minuteAt(11) });
  reject(info(9, 0, 20, [0, 10, 9]), { before: minuteAt(11) });
  accept(info(9, 0, 20, [10, 20, 8]), { after: minuteAt(9) });
  reject(info(9, 0, 20, [10, 20, 9]), { after: minuteAt(9) });
  accept(info(1002, 0, 1500, [1, 1400, 1000]), { before: minuteAt(1401) });
  reject(info(1001, 0, 1500, [1, 1400, 1000]), { before: minuteAt(1401) });
  // The rows left out need a minute each outside the window.
  accept(info(6, 0, 9, [0, 4, 2]), { before: minuteAt(5) });
  accept(info(7, 0, 9, [0, 4, 2]), { before: minuteAt(5) });
  reject(info(8, 0, 9, [0, 4, 2]), { before: minuteAt(5) });
  reject(info(8, 0, 9, [5, 9, 2]), { after: minuteAt(4) });
  // Past the end it pages from, a window must reach the nearest stored row.
  reject(info(9, 0, 20, [0, 10, 8]), { before: minuteAt(21) });
  accept(info(9, 0, 20, [0, 10, 8]), { before: minuteAt(20) });
  reject(info(9, 5, 20, [10, 20, 8]), { after: minuteAt(4) });
  accept(info(9, 5, 20, [10, 20, 8]), { after: minuteAt(5) });
  // The stored rows need a minute each, also when no window is offered.
  accept(info(10, 0, 9, null), { before: minuteAt(0) });
  reject(info(11, 0, 9, null), { before: minuteAt(0) });
  reject(info(11, 0, 9, null), { after: minuteAt(9) });
  reject(info(3, 0, 1, [0, 1, 2]));
  // Stored counts beyond 2^53 are compared exactly, never rounded.
  reject(info('9223372036854775807', 0, 1000, [1, 1000, 1000]));
  reject(info('9007199254740993', 0, 1000, null), { before: minuteAt(0) });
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

test('only a current minute_history_disabled withdraws the capability, and only a symbol page restores it', async () => {
  const disabled = () => Response.json({ error: { code: 'minute_history_disabled', message: 'x' } }, { status: 403 });
  const dailyEmpty = { schema_version: 1, series: daily, observation_count: '0', first_timestamp: null, last_timestamp: null,
    suggested_range: null };
  let minuteReply: () => Response | Promise<Response> = disabled;
  const client = createHistoricalClient(async url => {
    const { pathname } = new URL(String(url), 'http://invented.invalid');
    if (pathname.includes('/minute-')) return minuteReply();
    if (pathname.endsWith('/availability')) return Response.json(dailyEmpty);
    return Response.json({ schema_version: 1, symbols: [], next_after: null }, { headers: { [capabilityHeader]: minuteCapability } });
  });
  await client.unlock(token);
  for (const send of [() => client.minuteBars(query), () => client.minuteAvailability(series),
    () => client.minuteAvailability(series, { before: first })]) {
    minuteReply = disabled;
    assert.equal(client.minuteHistory(), true);
    assert.deepEqual(await send(), { kind: 'error', failure: 'minute_disabled' });
    assert.equal(client.minuteHistory(), false);
    // The token still opens daily history, which does not restore minutes.
    assert.equal((await client.availability(daily)).kind, 'success');
    assert.equal(client.minuteHistory(), false);
    assert.equal((await client.symbols()).kind, 'success');
    assert.equal(client.minuteHistory(), true);

    // Superseded before the response arrives, whatever its successor is.
    const late = Promise.withResolvers<Response>();
    minuteReply = () => late.promise;
    const superseded = send();
    assert.equal((await client.availability(daily)).kind, 'success');
    late.resolve(disabled());
    assert.deepEqual(await superseded, { kind: 'obsolete' });
    assert.equal(client.minuteHistory(), true);
  }
  // Other failures say nothing about the capability.
  for (const [code, status] of [['database_busy', 503], ['database_failure', 500], ['forbidden', 403]] as const) {
    minuteReply = () => Response.json({ error: { code, message: 'x' } }, { status });
    assert.equal((await client.minuteBars(query)).kind, 'error');
    assert.equal(client.minuteHistory(), true);
  }
});
