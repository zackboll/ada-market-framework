// SPDX-License-Identifier: Apache-2.0
import { calendarDate, ContractError, decodeBar, record, timestamp } from './contracts.ts';
import type { Bar } from './contracts.ts';

export interface SeriesIdentity {
  readonly provider: 'alpaca' | 'synthetic';
  readonly symbol: string;
  readonly feed: 'sip' | 'iex' | 'synthetic';
  readonly adjustment: 'raw' | 'split' | 'dividend' | 'all';
  readonly timeframe: string;
  readonly currency: string;
  readonly asof: string;
}

interface Page {
  readonly schema_version: 1;
  readonly next_after: string | null;
}
export interface SymbolPage extends Page { readonly symbols: readonly string[] }
export interface SeriesPage extends Page { readonly series: readonly SeriesIdentity[] }
export interface HistoricalBars {
  readonly schema_version: 1;
  readonly series: SeriesIdentity;
  readonly bars: readonly Bar[];
}
export interface HistoricalQuery {
  readonly series: SeriesIdentity;
  readonly start: string;
  readonly end: string;
}
export type TimestampRange = Pick<HistoricalQuery, 'start' | 'end'>;
export interface HistoricalAvailability {
  readonly schema_version: 1;
  readonly series: SeriesIdentity;
  readonly observation_count: string; // Canonical signed-64-bit nonnegative decimal; never a Number.
  readonly first_timestamp: string | null;
  readonly last_timestamp: string | null;
  readonly suggested_range: TimestampRange | null;
}

export const symbolPageSize = 100;
export const seriesPageSize = 100;
export const historicalRows = 1_000;
export const historicalBytes = 256 * 1024;
export const availabilityBytes = 4_096;
const maxObservationCount = 9_223_372_036_854_775_807n;
const fields = ['provider', 'symbol', 'feed', 'adjustment', 'timeframe', 'currency', 'asof'] as const;

export function shape(value: unknown, keys: readonly string[]) {
  const data = record(value);
  if (Object.keys(data).length !== keys.length || !keys.every(key => Object.hasOwn(data, key))) {
    throw new ContractError('Unexpected historical response fields.');
  }
  return data;
}

export function envelope(value: unknown, ...keys: string[]) {
  const data = shape(value, ['schema_version', ...keys]);
  if (data.schema_version !== 1) throw new ContractError('Unsupported historical schema.');
  return data;
}

function list(value: unknown, limit: number): unknown[] {
  if (!Array.isArray(value) || value.length > limit) throw new ContractError('Invalid historical array size.');
  return value;
}

export function symbol(value: unknown): string {
  if (typeof value !== 'string' || !/^[A-Z][A-Z0-9.-]{0,31}(?![\s\S])/.test(value)) {
    throw new ContractError('Invalid historical symbol.');
  }
  return value;
}

export function decodeSeriesIdentity(value: unknown): SeriesIdentity {
  const data = shape(value, fields);
  const { provider, feed, adjustment, timeframe, currency } = data;
  if (!((provider === 'alpaca' && (feed === 'sip' || feed === 'iex'))
    || (provider === 'synthetic' && feed === 'synthetic'))
    || (adjustment !== 'raw' && adjustment !== 'split' && adjustment !== 'dividend' && adjustment !== 'all')
    || typeof timeframe !== 'string' || !/^[A-Za-z0-9]{1,16}(?![\s\S])/.test(timeframe)
    || typeof currency !== 'string' || !/^[A-Z]{3}(?![\s\S])/.test(currency)) {
    throw new ContractError('Invalid historical series identity.');
  }
  return { provider, symbol: symbol(data.symbol), feed, adjustment, timeframe, currency, asof: calendarDate(data.asof) };
}

function compare<T extends string>(a: T, b: T): number { return a < b ? -1 : a > b ? 1 : 0; }

function compareSeries(a: SeriesIdentity, b: SeriesIdentity): number {
  // SQLite orders field tuples, not the serialized cursor (e.g. 1Min < 1Minute).
  for (const field of fields) {
    const order = compare(a[field], b[field]);
    if (order) return order;
  }
  return 0;
}

export function sameSeries(a: SeriesIdentity, b: SeriesIdentity): boolean { return compareSeries(a, b) === 0; }
export function supportsChart(series: SeriesIdentity): boolean { return series.timeframe === '1Day'; }

function orderedPage<T>(items: readonly T[], previous: T | undefined, compareKeys: (a: T, b: T) => number,
  cursor: unknown, encode: (item: T) => string, limit: number): string | null {
  for (const item of items) {
    if (previous !== undefined && compareKeys(item, previous) <= 0) {
      throw new ContractError('Historical page did not advance in key order.');
    }
    previous = item;
  }
  const last = items.at(-1);
  if (cursor !== null && (last === undefined || items.length !== limit || cursor !== encode(last))) {
    throw new ContractError('Invalid historical continuation cursor.');
  }
  return cursor as string | null;
}

export function decodeSymbolPage(value: unknown, after?: string): SymbolPage {
  const data = envelope(value, 'symbols', 'next_after');
  const symbols = Array.from(list(data.symbols, symbolPageSize), symbol);
  const next_after = orderedPage(symbols, after === undefined ? undefined : symbol(after), compare,
    data.next_after, item => item, symbolPageSize);
  return { schema_version: 1, symbols, next_after };
}

export function seriesAfter(value: string, requestedSymbol: string): SeriesIdentity {
  const parts = value.split('~');
  if (parts.length !== fields.length) throw new ContractError('Invalid series cursor.');
  const key = decodeSeriesIdentity(Object.fromEntries(fields.map((field, i) => [field, parts[i]])));
  if (key.symbol !== requestedSymbol) throw new ContractError('Unexpected historical symbol.');
  return key;
}

export function decodeSeriesPage(value: unknown, requestedSymbol: string, after?: string): SeriesPage {
  const expected = symbol(requestedSymbol);
  const data = envelope(value, 'series', 'next_after');
  const series = Array.from(list(data.series, seriesPageSize), decodeSeriesIdentity);
  if (series.some(item => item.symbol !== expected)) throw new ContractError('Unexpected historical symbol.');
  const next_after = orderedPage(series, after === undefined ? undefined : seriesAfter(after, requestedSymbol), compareSeries,
    data.next_after, item => fields.map(field => item[field]).join('~'), seriesPageSize);
  return { schema_version: 1, series, next_after };
}

export function utcRange(startDate: string, endDate: string): TimestampRange {
  const start = calendarDate(startDate) + 'T00:00:00Z';
  const end = calendarDate(endDate) + 'T23:59:59Z';
  if (start > end) throw new ContractError('Start date must not follow End date.');
  return { start, end };
}

export function observationCount(value: unknown): string {
  if (typeof value !== 'string' || !/^(0|[1-9][0-9]{0,18})(?![\s\S])/.test(value)
      || BigInt(value) > maxObservationCount) throw new ContractError('Invalid observation count.');
  return value;
}

export function decodeAvailability(value: unknown, expected: SeriesIdentity): HistoricalAvailability {
  const data = envelope(value, 'series', 'observation_count', 'first_timestamp', 'last_timestamp', 'suggested_range');
  const series = decodeSeriesIdentity(data.series);
  if (!supportsChart(series) || !sameSeries(series, expected)) throw new ContractError('Unexpected historical series.');
  const observation_count = observationCount(data.observation_count);
  if (observation_count === '0') {
    if (data.first_timestamp !== null || data.last_timestamp !== null || data.suggested_range !== null) {
      throw new ContractError('Empty series must have null extent and range.');
    }
    return { schema_version: 1, series, observation_count, first_timestamp: null, last_timestamp: null, suggested_range: null };
  }
  const first_timestamp = timestamp(data.first_timestamp);
  const last_timestamp = timestamp(data.last_timestamp);
  if (first_timestamp > last_timestamp || (first_timestamp === last_timestamp) !== (observation_count === '1')) {
    throw new ContractError('Inconsistent stored extent.');
  }
  const fits = BigInt(observation_count) <= BigInt(historicalRows);
  const firstDay = first_timestamp.slice(0, 10);
  const lastDay = last_timestamp.slice(0, 10);
  let suggested_range: TimestampRange | null = null;
  if (data.suggested_range !== null) {
    const range = shape(data.suggested_range, ['start', 'end']);
    const start = timestamp(range.start);
    const end = timestamp(range.end);
    const startDay = start.slice(0, 10);
    const calendar = utcRange(startDay, lastDay);
    if (start !== calendar.start || end !== calendar.end || (fits ? startDay !== firstDay : startDay <= firstDay)) {
      throw new ContractError('Invalid suggested range.');
    }
    suggested_range = { start, end };
  } else if (fits) {
    throw new ContractError('Missing range for a series within the limit.');
  }
  return { schema_version: 1, series, observation_count, first_timestamp, last_timestamp, suggested_range };
}

export class DuplicateChartDay extends ContractError {}

export function decodeHistoricalBars(value: unknown, query: HistoricalQuery): HistoricalBars {
  const data = envelope(value, 'series', 'bars');
  const series = decodeSeriesIdentity(data.series);
  if (!supportsChart(series) || !sameSeries(series, query.series)) throw new ContractError('Unexpected historical series.');
  const start = timestamp(query.start);
  const end = timestamp(query.end);
  if (start > end) throw new ContractError('Invalid historical range.');
  let previous = '';
  const bars = Array.from(list(data.bars, historicalRows), row => {
    shape(row, ['timestamp', 'open', 'high', 'low', 'close', 'volume']);
    const bar = decodeBar(row);
    if (bar.timestamp <= previous || bar.timestamp < start || bar.timestamp > end) {
      throw new ContractError('Unordered, duplicate or out-of-range observation.');
    }
    if (bar.timestamp.slice(0, 10) === previous.slice(0, 10)) throw new DuplicateChartDay('Duplicate UTC chart day.');
    previous = bar.timestamp;
    return bar;
  });
  return { schema_version: 1, series, bars };
}