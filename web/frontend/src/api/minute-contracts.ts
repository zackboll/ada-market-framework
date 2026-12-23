// SPDX-License-Identifier: Apache-2.0
import { ContractError, decodeBar, timestamp } from './contracts.ts';
import type { Bar } from './contracts.ts';
import { decodeSeriesIdentity, envelope, historicalRows, observationCount, sameSeries, shape } from './history-contracts.ts';
import type { HistoricalQuery, SeriesIdentity, TimestampRange } from './history-contracts.ts';

// Response header on successful symbol pages; the v1 bodies are unchanged.
export const capabilityHeader = 'Market-History-Capabilities';
export const minuteCapability = 'minute-bars-v1';

// Exclusive label to page from. Without one, the latest rows are described.
export type MinuteAnchor = { readonly before: string } | { readonly after: string };

export interface MinuteWindow extends TimestampRange { readonly observation_count: number }
export interface MinuteAvailability {
  readonly schema_version: 1;
  readonly series: SeriesIdentity;
  readonly observation_count: string;
  readonly first_timestamp: string | null;
  readonly last_timestamp: string | null;
  readonly window: MinuteWindow | null;
}
export interface MinuteBars {
  readonly schema_version: 1;
  readonly series: SeriesIdentity;
  readonly interval_seconds: 60;
  readonly bars: readonly Bar[];
}

function requireValid(ok: boolean): asserts ok {
  if (!ok) throw new ContractError('Invalid minute history.');
}

export function supportsMinutes(series: SeriesIdentity): boolean { return series.timeframe === '1Min'; }

export function minuteLabel(value: unknown): string {
  const label = timestamp(value);
  // The last minute of year 9999 has no four-digit interval end.
  requireValid(label.endsWith(':00Z') && label !== '9999-12-31T23:59:00Z');
  return label;
}

// Whole UTC seconds. No Date component is read in the browser's time zone.
export function minuteSeconds(label: string): number { return Date.parse(minuteLabel(label)) / 1000; }

export function intervalEnd(label: string): string {
  return new Date((minuteSeconds(label) + 60) * 1000).toISOString().slice(0, 19) + 'Z';
}

function expectSeries(value: unknown, expected: SeriesIdentity): SeriesIdentity {
  const series = decodeSeriesIdentity(value);
  requireValid(supportsMinutes(series) && sameSeries(series, expected));
  return series;
}

// Whole minutes from one label to a later one.
function minutesBetween(from: string, to: string): number { return (minuteSeconds(to) - minuteSeconds(from)) / 60; }

// Everything compared here comes from one response and hence one snapshot. A
// later bars response has its own and is not held to these counts.
export function decodeMinuteAvailability(value: unknown, expected: SeriesIdentity, anchor?: MinuteAnchor): MinuteAvailability {
  const data = envelope(value, 'series', 'observation_count', 'first_timestamp', 'last_timestamp', 'window');
  const series = expectSeries(data.series, expected);
  const observation_count = observationCount(data.observation_count);
  if (observation_count === '0') {
    requireValid(data.first_timestamp === null && data.last_timestamp === null && data.window === null);
    return { schema_version: 1, series, observation_count, first_timestamp: null, last_timestamp: null, window: null };
  }
  const first_timestamp = minuteLabel(data.first_timestamp);
  const last_timestamp = minuteLabel(data.last_timestamp);
  const stored = BigInt(observation_count);
  // Labels are distinct whole minutes, so an extent bounds its rows.
  requireValid(first_timestamp <= last_timestamp && (first_timestamp === last_timestamp) === (stored === 1n)
    && stored <= BigInt(minutesBetween(first_timestamp, last_timestamp) + 1));
  const extent = { schema_version: 1, series, observation_count, first_timestamp, last_timestamp } as const;
  if (data.window === null) {
    // Only paging past an end of the stored series selects nothing.
    requireValid(anchor !== undefined
      && ('before' in anchor ? first_timestamp >= anchor.before : last_timestamp <= anchor.after));
    return { ...extent, window: null };
  }
  const range = shape(data.window, ['start', 'end', 'observation_count']);
  const start = minuteLabel(range.start);
  const end = minuteLabel(range.end);
  const count = range.observation_count;
  requireValid(typeof count === 'number' && Number.isInteger(count) && count >= 1 && count <= historicalRows
    && start >= first_timestamp && end <= last_timestamp && start <= end
    && (start === end) === (count === 1) && minutesBetween(start, end) + 1 >= count);
  // A window shorter than the limit must reach the end it is paging towards.
  const full = count === historicalRows;
  if (anchor === undefined) requireValid(end === last_timestamp && (full || start === first_timestamp));
  else if ('before' in anchor) requireValid(end < anchor.before && (full || start === first_timestamp));
  else requireValid(start > anchor.after && (full || end === last_timestamp));
  // Minutes that can hold the rows left out on each side. The rows nearest to
  // the anchor are offered, so none is stored between it and the window.
  const earlier = start === first_timestamp ? 0
    : anchor && 'after' in anchor ? minutesBetween(first_timestamp, anchor.after) + 1 : minutesBetween(first_timestamp, start);
  const later = end === last_timestamp ? 0
    : anchor && 'before' in anchor ? minutesBetween(anchor.before, last_timestamp) + 1 : minutesBetween(end, last_timestamp);
  // A side is empty exactly when the window reaches its stored endpoint. Hence
  // a window over the whole extent holds every row, and the latest window
  // holds min(stored, limit) rows.
  const omitted = stored - BigInt(count);
  requireValid(earlier >= 0 && later >= 0 && (start === first_timestamp || earlier > 0) && (end === last_timestamp || later > 0)
    && omitted >= BigInt(Number(earlier > 0) + Number(later > 0)) && omitted <= BigInt(earlier + later));
  return { ...extent, window: { start, end, observation_count: count } };
}

export function decodeMinuteBars(value: unknown, query: HistoricalQuery): MinuteBars {
  const data = envelope(value, 'series', 'interval_seconds', 'bars');
  const series = expectSeries(data.series, query.series);
  const start = minuteLabel(query.start);
  const end = minuteLabel(query.end);
  requireValid(start <= end && data.interval_seconds === 60 && Array.isArray(data.bars) && data.bars.length <= historicalRows);
  let previous = '';
  const bars = Array.from(data.bars as unknown[], row => {
    shape(row, ['timestamp', 'open', 'high', 'low', 'close', 'volume']);
    const bar = decodeBar(row);
    requireValid(minuteLabel(bar.timestamp) > previous && bar.timestamp >= start && bar.timestamp <= end);
    previous = bar.timestamp;
    return bar;
  });
  return { schema_version: 1, series, interval_seconds: 60, bars };
}
