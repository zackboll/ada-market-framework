// SPDX-License-Identifier: Apache-2.0
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { createHistoricalClient, validToken } from '../../src/api/history-client.ts';
import { decodeHistoricalBars, decodeSeriesIdentity, decodeSeriesPage, decodeSymbolPage, DuplicateChartDay,
  historicalBytes, sameSeries, seriesPageSize, supportsChart, symbolPageSize, utcRange } from '../../src/api/history-contracts.ts';
import { subtractMonths } from '../../src/components/range.ts';

const token = 'aB12'.repeat(16); // Invented.
const series = { provider: 'alpaca', symbol: 'TEST.A', feed: 'sip', adjustment: 'raw',
  timeframe: '1Day', currency: 'USD', asof: '2024-12-31' } as const;
const query = { series, ...utcRange('2024-01-02', '2024-01-05') };
const max = '9999999999.99999999';
const row = { timestamp: '2024-01-02T00:00:00Z', open: max, high: max,
  low: '9999999999.99999997', close: '9999999999.99999998', volume: max };
const barEnvelope = (bars: unknown[], identity: unknown = series) => ({ schema_version: 1, series: identity, bars });
const symbols = (symbols: unknown[] = [], next_after: unknown = null) => ({ schema_version: 1, symbols, next_after });
const variants = (series: unknown[], next_after: unknown = null) => ({ schema_version: 1, series, next_after });

test('symbol pages enforce ASCII order, bounds and exact exclusive continuation', () => {
  const page = Array.from({ length: symbolPageSize }, (_, i) => `A.${String(i).padStart(3, '0')}`);
  assert.deepEqual(decodeSymbolPage(symbols(page, page.at(-1))), symbols(page, page.at(-1)));
  assert.deepEqual(decodeSymbolPage(symbols(), 'Z.A'), symbols());
  for (const bad of [symbols(['A', 'A']), symbols(['B', 'A']), symbols(['1A']), symbols(['A\n']), symbols(['a']),
    symbols(['X'.repeat(33)]), symbols(['B'], 'B'), symbols([], 'A'), symbols(page, page[0]),
    symbols([...page, 'X']), { ...symbols(), schema_version: 2 }, { ...symbols(), unexpected: true }]) {
    assert.throws(() => decodeSymbolPage(bad));
  }
  assert.throws(() => decodeSymbolPage(symbols(['A']), 'A'));
});

test('series pages compare tuples, validate each field, and retain unsupported identities', () => {
  const items = Array.from({ length: seriesPageSize }, (_, i) => ({ ...series, timeframe: `X${String(i).padStart(3, '0')}` }));
  const after = Object.values(items.at(-1)!).join('~');
  assert.equal(decodeSeriesPage(variants(items, after), series.symbol).next_after, after);
  assert.equal(decodeSeriesPage(variants([{ ...series, timeframe: 'X099Longer' }]), series.symbol, after).series.length, 1);
  assert.throws(() => decodeSeriesPage(variants(items), series.symbol, after));
  assert.throws(() => decodeSeriesPage(variants(items, Object.values(series).join('~')), series.symbol));
  assert.throws(() => decodeSeriesPage(variants([...items, series]), series.symbol));
  assert.throws(() => decodeSeriesPage(variants([]), series.symbol, 'invalid'));
  assert.throws(() => decodeSeriesPage(variants([{ ...series, symbol: 'OTHER' }]), series.symbol));
  assert.equal(supportsChart(decodeSeriesIdentity({ ...series, timeframe: '1Min' })), false);
  for (const change of [{ feed: 'synthetic' }, { provider: 'unknown' }, { currency: 'US' }, { adjustment: 'RAW' },
    { timeframe: '1-day' }, { asof: '2023-02-29' }, { extra: '' }]) {
    assert.throws(() => decodeSeriesIdentity({ ...series, ...change }));
  }
  for (const change of [{ provider: 'synthetic', feed: 'synthetic' }, { symbol: 'OTHER' }, { feed: 'iex' },
    { adjustment: 'split' }, { currency: 'CAD' }, { timeframe: '1Min' }, { asof: '2024-02-29' }]) {
    const other = decodeSeriesIdentity({ ...series, ...change });
    assert.equal(sameSeries(series, other), false);
    assert.throws(() => decodeHistoricalBars(barEnvelope([], other), query));
  }
});

test('Gregorian query dates map to inclusive UTC boundaries without a time zone', () => {
  assert.deepEqual(utcRange('0001-01-01', '2000-02-29'), { start: '0001-01-01T00:00:00Z', end: '2000-02-29T23:59:59Z' });
  for (const invalid of ['0000-01-01', '1900-02-29', '2024-06-31', '2024-2-29', '2024-02-29\n', '2024-01-06']) {
    assert.throws(() => utcRange(invalid, '2024-01-05'));
  }
  assert.equal(subtractMonths('2024-02-29', 12), '2023-02-28');
});

test('historical bars retain exact values and reject invalid ordering, shape, envelope and date collisions', () => {
  const last = { ...row, timestamp: query.end, volume: '0.00000000' };
  assert.deepEqual(decodeHistoricalBars(barEnvelope([row, last]), query).bars, [row, last]);
  assert.deepEqual(decodeHistoricalBars(barEnvelope([]), query).bars, []);
  assert.throws(() => decodeHistoricalBars(barEnvelope([row, { ...row, timestamp: '2024-01-02T05:00:00Z' }]), query), DuplicateChartDay);
  for (const bad of [[last, row], [row, row], [{ ...row, timestamp: '2024-01-01T23:59:59Z' }],
    [{ ...row, timestamp: '2024-01-02T00:00:60Z' }], [{ ...row, volume: '-0.00000001' }],
    [{ ...row, volume: 42 }], [{ ...row, volume: '01.00000000' }], [{ ...row, volume: max + '\n' }],
    [{ ...row, high: '9999999999.99999998' }], [{ ...row, low: '0.00000000' }],
    [{ ...row, close: '1.0000000' }], [{ ...row, extra: 'x' }], Array(1001).fill(row)]) {
    assert.throws(() => decodeHistoricalBars(barEnvelope(bad), query));
  }
});

test('only typed historical destinations can carry an exact case-sensitive token', async () => {
  assert.equal(validToken(token), true);
  for (const value of [token + '\n', token.slice(1), 'g'.repeat(64)]) assert.equal(validToken(value), false);
  const urls: string[] = [];
  const client = createHistoricalClient(async (url, init) => {
    const path = String(url);
    urls.push(path);
    assert.equal(init?.redirect, 'error');
    assert.equal(init?.mode, 'same-origin');
    assert.equal(init?.credentials, 'omit');
    assert.equal(init?.cache, 'no-store');
    assert.equal(new Headers(init?.headers).get('Authorization'), `Bearer ${token}`);
    assert.ok(!path.includes(token));
    if (path.startsWith('/api/v1/history/series?')) return Response.json(variants([]));
    if (path.startsWith('/api/v1/history/bars?')) return Response.json(barEnvelope([]));
    return Response.json(symbols());
  });
  assert.deepEqual(await client.symbols(), { kind: 'error', failure: 'unauthorized' });
  assert.equal((await client.unlock(token)).kind, 'success');
  assert.equal((await client.series(series.symbol)).kind, 'success');
  assert.equal((await client.bars(query)).kind, 'success');
  assert.deepEqual(await client.bars({ ...query, series: { ...series, timeframe: '1Min' } }), { kind: 'error', failure: 'unsupported_series' });
  assert.throws(() => client.series('//foreign.invalid'));
  assert.deepEqual(urls.map(url => url.split('?')[0]), ['/api/v1/history/symbols', '/api/v1/history/series', '/api/v1/history/bars']);
  assert.equal(new URLSearchParams(urls[2]?.split('?')[1]).get('limit'), '1000');
  client.lock();
  assert.deepEqual(await client.symbols(), { kind: 'error', failure: 'unauthorized' });
  assert.equal(urls.length, 3);
});

test('sanitized JSON and transport failures are bounded and never retried', async () => {
  let canceled = false;
  const stream = new ReadableStream<Uint8Array>({
    start(controller) { controller.enqueue(new Uint8Array(historicalBytes + 1).fill(32)); },
    cancel() { canceled = true; },
  });
  const json = { headers: { 'Content-Type': 'application/json' } };
  const error = (status: number, code: string) => Response.json({ error: { code, message: 'do not display this' } }, { status });
  for (const [response, failure] of [
    [error(400, 'result_limit'), 'result_limit'], [error(422, 'unsupported_series'), 'unsupported_series'],
    [error(503, 'database_busy'), 'database_busy'], [error(503, 'worker_unavailable'), 'unavailable'],
    [new Response('Service Unavailable\n', { status: 503 }), 'overload'], [new Response('arbitrary', { status: 503 }), 'unavailable'],
    [new Response(null, { status: 503 }), 'unavailable'], [new Response('{', json), 'malformed'],
    [new Response(' '.repeat(4097), { ...json, status: 503 }), 'malformed'], [new Response(stream, json), 'malformed'],
    [new Response(Uint8Array.of(255), json), 'malformed'], [error(401, 'unauthorized'), 'unauthorized'],
  ] as const) {
    let requests = 0;
    const client = createHistoricalClient(async () => { requests++; return response; });
    assert.deepEqual(await client.unlock(token), { kind: 'error', failure });
    assert.equal(requests, 1);
  }
  assert.ok(canceled);
});

test('a current 401 locks; a stale 401 or success cannot affect a newer admission', async () => {
  const late = Promise.withResolvers<Response>();
  let count = 0;
  let previous: AbortSignal | null | undefined;
  const client = createHistoricalClient(async (_url, options) => {
    if (++count === 2) { previous = options?.signal; return late.promise; }
    if (count === 5) return new Response('arbitrary', { status: 401 });
    return Response.json(symbols());
  });
  await client.unlock(token);
  const pending = client.symbols();
  await client.unlock(token);
  assert.ok(previous?.aborted);
  late.resolve(new Response(null, { status: 401 }));
  assert.deepEqual(await pending, { kind: 'obsolete' });
  assert.equal((await client.symbols()).kind, 'success');
  assert.deepEqual(await client.symbols(), { kind: 'error', failure: 'unauthorized' });
  assert.deepEqual(await client.symbols(), { kind: 'error', failure: 'unauthorized' });
  assert.equal(count, 5);
});

test('deadline aborts during streaming and lock invalidates pending successful responses', async () => {
  const timed = createHistoricalClient(async (_url, init) => new Response(new ReadableStream({
    start(controller) { init?.signal?.addEventListener('abort', () => controller.error(init.signal?.reason), { once: true }); },
  }), { headers: { 'Content-Type': 'application/json' } }), 15);
  assert.deepEqual(await timed.unlock(token), { kind: 'error', failure: 'timeout' });
  const late = Promise.withResolvers<Response>();
  const client = createHistoricalClient(async () => late.promise);
  const admission = client.unlock(token);
  client.lock();
  late.resolve(Response.json(symbols(['INVENTED'])));
  assert.deepEqual(await admission, { kind: 'obsolete' });
  assert.deepEqual(await client.symbols(), { kind: 'error', failure: 'unauthorized' });
});