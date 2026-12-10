// SPDX-License-Identifier: Apache-2.0
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { chartDate, ContractError, decodeChartBars, expectedSeries, maxRows } from '../../src/api/contracts.ts';
import { chartNumber } from '../../src/charts/chart-values.ts';
import { rangeStart } from '../../src/components/range.ts';

const boundary = '9999999999.99999999';
const row = { timestamp: '2024-01-02T05:00:00Z', open: '0.00000001', high: boundary,
  low: '0.00000001', close: '126.12345678', volume: boundary };
const data = (bars: unknown[] = [row]) => ({ schema_version: 1, series: { ...expectedSeries }, bars });

test('decodes metadata, exact boundaries and empty data without mutating the payload', () => {
  assert.deepEqual(decodeChartBars(data()), data());
  assert.deepEqual(decodeChartBars(data([])).bars, []);
  const payload = data([Object.freeze({ ...row, volume: '0.00000000' })]);
  assert.equal(decodeChartBars(payload).bars[0]?.volume, '0.00000000');
});

test('rejects wrong schemas, metadata and absent/duplicate/sparse/unordered observations', () => {
  for (const input of [null, [], {}, { ...data(), schema_version: 2 }, { ...data(), schema_version: '1' },
    { ...data(), bars: undefined }, { ...data(), series: {} }, data([undefined]), data(Array(1)),
    data([row, row]), data([row, { ...row, timestamp: '2024-01-02T06:00:00Z' }]),
    data([{ ...row, timestamp: '2024-02-02T05:00:00Z' }, row]), data(Array(maxRows + 1).fill(row))]) {
    assert.throws(() => decodeChartBars(input), ContractError);
  }
  for (const key of Object.keys(expectedSeries)) {
    assert.throws(() => decodeChartBars({ ...data(), series: { ...expectedSeries, [key]: 'unexpected' } }), ContractError);
  }
  for (const key of Object.keys(row)) {
    assert.throws(() => decodeChartBars(data([{ ...row, [key]: undefined }])), ContractError);
  }
});

test('checks Gregorian syntax, inclusive requested span and UTC date mapping', () => {
  for (const label of ['0000-01-02T05:00:00Z', '2023-02-29T05:00:00Z', '2024-02-30T05:00:00Z',
    '2024-13-02T05:00:00Z', '2024-00-02T05:00:00Z', '2024-07-00T05:00:00Z', '2024-01-32T05:00:00Z',
    '2024-01-02T24:00:00Z', '2024-01-02T05:60:00Z', '2024-01-02T05:00:60Z', '2024-01-02T05:00:00Z\n',
    '2024-01-02T05:00:00+00:00', '2024-01-02T05:00:00.000Z', '2025-01-01T00:00:00Z']) {
    assert.throws(() => decodeChartBars(data([{ ...row, timestamp: label }])), ContractError, label);
  }
  assert.equal(chartDate('2024-02-29T05:00:00Z'), '2024-02-29');
  assert.equal(chartDate('2024-07-03T04:00:00Z'), '2024-07-03');
  assert.equal(chartDate('2024-07-03T00:00:00Z'), '2024-07-03');
});

test('checks decimals and OHLC at exact precision, even when doubles compare equal', () => {
  for (const volume of [1, null, '01.00000000', '-0.00000000', '1e-8', '1.0000000', '1.000000000',
    '1.00000000\n', '1.00000000 ', 'Infinity', '10000000000.00000000']) {
    assert.throws(() => decodeChartBars(data([{ ...row, volume }])), ContractError);
  }
  for (const override of [{ low: '0.00000000' }, { low: '0.00000002' }, { close: '0.00000000' },
    { high: '9999999999.99999998', close: boundary }, { high: '99.00000000' }]) {
    assert.throws(() => decodeChartBars(data([{ ...row, ...override }])), ContractError);
  }
  assert.equal(chartNumber('0.00000001', true), 1e-8);
  assert.equal(chartNumber(boundary, false), 1e10);
  assert.notEqual(chartNumber(boundary, false).toFixed(8), boundary);
  assert.equal(chartNumber(boundary, false), chartNumber('9999999999.99999998', false));
  assert.throws(() => chartNumber('Infinity', false), ContractError);
  assert.throws(() => chartNumber('10000000000.00000000', false), ContractError);
  assert.equal(decodeChartBars(data()).bars[0]?.volume, boundary);
});

test('calendar months clamp month end, include the cutoff and fall back to all available', () => {
  const bars = ['2024-01-31', '2024-02-28', '2024-02-29', '2024-03-01', '2024-03-31']
    .map(day => ({ ...row, timestamp: `${day}T04:00:00Z` }));
  assert.equal(rangeStart(bars, 1), 2);
  assert.equal(rangeStart(bars, 3), 0);
  assert.equal(rangeStart(bars, 6), 0);
  assert.equal(rangeStart(bars, 12), 0);
  assert.equal(rangeStart([], 1), 0);
  assert.equal(rangeStart([row], 1), 0);
});