// SPDX-License-Identifier: Apache-2.0
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { createHistoricalClient } from '../../src/api/history-client.ts';
import { analysisCapabilityHeader, decodeMinuteAnalysis, minuteAnalysisCapability } from '../../src/api/minute-analysis.ts';
import { capabilityHeader, minuteCapability } from '../../src/api/minute-contracts.ts';

const token = 'aB12'.repeat(16); // Invented.
const series = { provider: 'synthetic', symbol: 'EXAMPLE', feed: 'synthetic', adjustment: 'raw',
  timeframe: '1Min', currency: 'USD', asof: '2024-12-31' } as const;
const daily = { ...series, timeframe: '1Day' } as const;
const label = (minute: number) => new Date(Date.UTC(2024, 0, 2, 23, 58 + minute)).toISOString().slice(0, 19) + 'Z';
const query = { series, start: label(0), end: label(5), configs: ['s2', 'm1_2_2'], from: '' };
// Minute 1 is not stored.
const bars = [0, 2, 3].map(i => ({ timestamp: label(i), open: '1.00000000', high: '2.00000000', low: '1.00000000',
  close: '2.00000000', volume: '0.00000000' }));
const zero = '0.00000000000000000000E+0000';
const two = '2.00000000000000000000E+0000';
const calculation = { first_timestamp: label(0), preceding_observations: 0, observations_processed: 3, full_stored_prefix: true };
const sma = { config: 's2', values: [null, two, two] };
const macd = { config: 'm1_2_2', line: [null, zero, zero], signal: [null, null, zero], histogram: [null, null, zero] };
const response = { schema_version: 1, series, interval_seconds: 60, calculation, bars, indicators: [sma, macd] };

test('minute analysis keeps exact bars and server strings and rejects every inconsistent reply', () => {
  const data = decodeMinuteAnalysis(response, query);
  assert.deepEqual(data.bars, bars);
  assert.equal(data.interval_seconds, 60);
  assert.deepEqual(data.indicators.map(item => item.outputs.map(output => output.values)),
    [[sma.values], [macd.line, macd.signal, macd.histogram]]);
  assert.deepEqual(data.calculation, { first: label(0), preceding: 0, processed: 3, full: true });
  const { interval_seconds: _, ...untimed } = response;
  assert.throws(() => decodeMinuteAnalysis(untimed, query));
  const seconds = '2024-01-02T23:58:01Z';
  for (const change of [{ extra: 1 }, { schema_version: 2 }, { interval_seconds: 86400 }, { interval_seconds: '60' }, { series: daily },
    { series: { ...series, asof: '2024-12-30' } }, { bars: bars.toReversed() }, { bars: [bars[0], bars[0], bars[2]] },
    { bars: [{ ...bars[0], timestamp: seconds }, bars[1], bars[2]] }, { bars: [{ ...bars[0], timestamp: label(-1) }, bars[1], bars[2]] },
    { bars: [bars[0], bars[1], { ...bars[2], timestamp: label(6) }] }, { bars: bars.slice(1) },
    ...[{ extra: 1 }, { preceding_observations: -1 }, { preceding_observations: 0.5 }, { preceding_observations: '0' },
      { observations_processed: 2 }, { observations_processed: 4 }, { first_timestamp: null }, { first_timestamp: seconds },
      { first_timestamp: label(1) }, { full_stored_prefix: false }].map(patch => ({ calculation: { ...calculation, ...patch } })),
    { indicators: [macd, sma] }, { indicators: [sma] }, { indicators: [sma, macd, sma] }, { indicators: [{ ...sma, config: 's3' }, macd] },
    ...[{ line: [null, null, zero] }, { signal: macd.line }, { signal: [null, zero] }, { histogram: [null, null, null] }, { extra: 1 },
      { line: [null, '0', zero] }, { line: [null, two.replace('+0000', '+9999'), zero] }, { line: [null, 0, zero] }]
      .map(patch => ({ indicators: [sma, { ...macd, ...patch }] }))]) {
    assert.throws(() => decodeMinuteAnalysis({ ...response, ...change }, query), JSON.stringify(change));
  }
});

test('minute calculation bounds are exact labels, and warm-up rows need minutes of their own', () => {
  const from = label(-3);
  const warm = (first: string, preceding: number, change: object = {}) => ({ ...response, indicators: [{ config: 's2', values: [two, two, two] }],
    calculation: { first_timestamp: first, preceding_observations: preceding, observations_processed: preceding + 3, full_stored_prefix: false, ...change } });
  const seeded = { ...query, configs: ['s2'], from };
  assert.equal(decodeMinuteAnalysis(warm(from, 3), seeded).calculation.preceding, 3);
  assert.equal(decodeMinuteAnalysis(warm(label(-2), 1), seeded).calculation.first, label(-2));
  for (const bad of [warm(from, 4), warm(label(-1), 2), warm(label(-4), 3), warm(label(0), 1), warm(from, 3, { full_stored_prefix: true })]) {
    assert.throws(() => decodeMinuteAnalysis(bad, seeded));
  }
  // A date, a label with seconds and one after the display start are no bounds.
  for (const bad of ['2024-01-02', '2024-01-02T23:55:01Z', label(1), '9999-12-31T23:59:00Z']) {
    assert.throws(() => decodeMinuteAnalysis(warm(from, 3), { ...seeded, from: bad }));
  }
  const none = { ...response, bars: [], indicators: [{ config: 's2', values: [] }],
    calculation: { first_timestamp: null, preceding_observations: 0, observations_processed: 0, full_stored_prefix: true } };
  assert.equal(decodeMinuteAnalysis(none, { ...query, configs: ['s2'] }).calculation.first, null);
  // Warm-up exists although the displayed range is empty.
  const vacant = { ...none, calculation: { ...none.calculation, first_timestamp: label(-9), preceding_observations: 5, observations_processed: 5 } };
  assert.equal(decodeMinuteAnalysis(vacant, { ...query, configs: ['s2'] }).calculation.processed, 5);
});

test('the client sends one typed request and offers minute analysis only where it is advertised', async () => {
  const urls: URL[] = [];
  let headers: Record<string, string> = { [capabilityHeader]: minuteCapability };
  let minuteReply = () => Response.json(response);
  const client = createHistoricalClient(async url => {
    const parsed = new URL(String(url), 'http://invented.invalid');
    if (parsed.pathname.endsWith('/minute-analysis')) { urls.push(parsed); return minuteReply(); }
    return Response.json({ schema_version: 1, symbols: [], next_after: null }, { headers });
  });
  await client.unlock(token);
  // A server that offers bars only stays usable for them.
  assert.deepEqual([client.minuteHistory(), client.offersMinuteAnalysis()], [true, false]);
  for (const [offer, expected] of [[{ [capabilityHeader]: minuteCapability, [analysisCapabilityHeader]: minuteAnalysisCapability }, [true, true]],
    [{ [analysisCapabilityHeader]: minuteAnalysisCapability }, [false, false]],
    [{ [capabilityHeader]: minuteCapability, [analysisCapabilityHeader]: 'minute-analysis-v2' }, [true, false]]] as const) {
    headers = { ...offer };
    await client.symbols();
    assert.deepEqual([client.minuteHistory(), client.offersMinuteAnalysis()], expected);
  }
  headers = { [capabilityHeader]: minuteCapability, [analysisCapabilityHeader]: minuteAnalysisCapability };
  await client.symbols();
  assert.equal((await client.minuteAnalysis(query)).kind, 'success');
  minuteReply = () => Response.json({ ...response, calculation: { ...calculation, full_stored_prefix: false } });
  assert.equal((await client.minuteAnalysis({ ...query, from: label(-3) })).kind, 'success');
  const sent = { ...series, start: query.start, end: query.end, indicators: 's2-m1_2_2' };
  assert.deepEqual(urls.map(url => Object.fromEntries(url.searchParams)), [sent, { ...sent, from: label(-3) }]);

  assert.deepEqual(await client.minuteAnalysis({ ...query, series: daily }), { kind: 'error', failure: 'unsupported_series' });
  assert.deepEqual(await client.analysis({ ...query }), { kind: 'error', failure: 'unsupported_series' });
  assert.throws(() => client.minuteAnalysis({ ...query, from: '2024-01-02' }));
  assert.throws(() => client.minuteAnalysis({ ...query, configs: [] }));
  assert.throws(() => client.minuteAnalysis({ ...query, start: label(6) }));
  assert.equal(urls.length, 2);

  // The widest request the browser encodes, as measured against the server.
  const wide = { provider: 'synthetic', symbol: 'Z'.repeat(32), feed: 'synthetic', adjustment: 'dividend', timeframe: '1Min',
    currency: 'ZZZ', asof: '2024-12-31' } as const;
  await client.minuteAnalysis({ series: wide, start: '2024-01-11T16:24:00Z', end: '2024-01-12T09:03:00Z', from: '2024-01-01T00:00:00Z',
    configs: 's4096-s4095-e4096-e4095-b4096_99.999-r4096-m4095_4096_4096-a4096'.split('-') });
  assert.equal((urls[2]!.pathname + urls[2]!.search).length, 335);

  for (const [code, status, failure] of [['history_limit', 400, 'history_limit'], ['result_limit', 400, 'result_limit'],
    ['numerical_error', 500, 'numerical_error'], ['database_busy', 503, 'database_busy'], ['database_failure', 500, 'unavailable'],
    ['invalid_query', 400, 'malformed']] as const) {
    minuteReply = () => Response.json({ error: { code, message: 'x' } }, { status });
    assert.deepEqual(await client.minuteAnalysis(query), { kind: 'error', failure });
    assert.equal(client.offersMinuteAnalysis(), true);
  }
  minuteReply = () => new Response(' '.repeat(1_048_577), { headers: { 'Content-Type': 'application/json' } });
  assert.deepEqual(await client.minuteAnalysis(query), { kind: 'error', failure: 'malformed' });
  minuteReply = () => Response.json({ error: { code: 'minute_history_disabled', message: 'x' } }, { status: 403 });
  assert.deepEqual(await client.minuteAnalysis(query), { kind: 'error', failure: 'minute_disabled' });
  assert.deepEqual([client.minuteHistory(), client.offersMinuteAnalysis()], [false, false]);
  await client.symbols();
  assert.equal(client.offersMinuteAnalysis(), true);
  client.lock();
  assert.equal(client.offersMinuteAnalysis(), false);
});

test('minute samples outside their domain are rejected from the text, without rounding or underflow', () => {
  const accepts = (config: string, output: string, sample: string) => {
    const names = config.startsWith('b') ? ['middle', 'upper', 'lower', 'standard_deviation']
      : config.startsWith('m') ? ['line', 'signal', 'histogram'] : ['values'];
    const item = { config, ...Object.fromEntries(names.map(name => [name, [null, name === output ? sample : zero, zero]])) };
    const reply = { ...response, indicators: [config.startsWith('m') ? { ...item, signal: [null, null, output === 'signal' ? sample : zero],
      histogram: [null, null, output === 'histogram' ? sample : zero] } : item] };
    try { decodeMinuteAnalysis(reply, { ...query, configs: [config] }); return true; } catch { return false; }
  };
  const digits = (lead: string, exponent: string) => `${lead}.00000000000000000000E${exponent}`;
  const underflow = digits('-1', '-0400');
  const hundred = digits('1', '+0002');
  const above = hundred.replace('0E', '7E');
  assert.deepEqual([Number(underflow), Number(above)], [-0, 100]); // What Number makes of them.
  const nonnegative = [['r1', 'values'], ['a2', 'values'], ['b2_2', 'standard_deviation']] as const;
  for (const [config, output] of nonnegative) {
    for (const bad of [underflow, digits('-1', '-4951'), digits('-1', '-0324'), digits('-1', '+0000')]) assert.equal(accepts(config, output, bad), false, config + bad);
    for (const good of [zero, '-' + zero, digits('1', '-0400'), digits('1', '-4951'), digits('9', '+0001'), hundred]) assert.equal(accepts(config, output, good), true, config + good);
  }
  for (const bad of [above, hundred.replace('0E', '1E'), digits('2', '+0002'), digits('1', '+0003'), digits('1', '+0012')]) {
    assert.equal(accepts('r1', 'values', bad), false, bad);
    assert.equal(accepts('a2', 'values', bad), true, bad); // Only RSI has an upper bound.
  }
  assert.equal(accepts('r1', 'values', '9.99999999999999999999E+0001'), true);
  for (const [config, output] of [['m1_2_2', 'line'], ['m1_2_2', 'signal'], ['m1_2_2', 'histogram'], ['b2_2', 'lower']] as const) {
    for (const good of [underflow, digits('-1', '+0003'), '-' + zero]) assert.equal(accepts(config, output, good), true, output + good);
  }
  for (const bad of [digits('1', '-4952'), digits('1', '+0013'), digits('0', '-0400'), digits('1', '-0000')]) assert.equal(accepts('a2', 'values', bad), false, bad);
});
