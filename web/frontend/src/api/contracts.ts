// SPDX-License-Identifier: Apache-2.0

export const expectedSeries = {
  provider: 'synthetic', symbol: 'SYNTHD', feed: 'synthetic',
  adjustment: 'raw', timeframe: '1Day', currency: 'USD',
} as const;

export interface Bar {
  readonly timestamp: string;
  readonly open: string;
  readonly high: string;
  readonly low: string;
  readonly close: string;
  readonly volume: string;
}

export interface ChartBars {
  readonly schema_version: 1;
  readonly series: typeof expectedSeries;
  readonly bars: readonly Bar[];
}

export const maxRows = 252;
export const maxChartBytes = 65_536;
export const firstLabel = '2024-01-01T00:00:00Z';
export const lastLabel = '2024-12-31T23:59:59Z';

export class ContractError extends Error {}

export function record(value: unknown): Record<string, unknown> {
  if (typeof value !== 'object' || value === null || Array.isArray(value)) {
    throw new ContractError('Expected a JSON object.');
  }
  // JSON parsing provides ordinary own properties only. Disallow an inherited field.
  return { ...value };
}

export function daysInMonth(year: number, month: number): number {
  if (month === 2) return year % 4 === 0 && (year % 100 !== 0 || year % 400 === 0) ? 29 : 28;
  return [4, 6, 9, 11].includes(month) ? 30 : 31;
}

export function calendarDate(value: unknown): string {
  if (typeof value !== 'string' || value.length !== 10 || !/^\d{4}-\d{2}-\d{2}$/.test(value)) {
    throw new ContractError('Invalid Gregorian date.');
  }
  const year = Number(value.slice(0, 4));
  const month = Number(value.slice(5, 7));
  const day = Number(value.slice(8, 10));
  if (year === 0 || month < 1 || month > 12 || day < 1 || day > daysInMonth(year, month)) {
    throw new ContractError('Invalid Gregorian date.');
  }
  return value;
}

export function timestamp(value: unknown): string {
  if (typeof value !== 'string' || !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/.test(value)
      || value.length !== 20) {
    throw new ContractError('Invalid UTC label.');
  }
  if (value.slice(11, 13) > '23' || value.slice(14, 16) > '59' || value.slice(17, 19) > '59') {
    throw new ContractError('Invalid UTC label.');
  }
  calendarDate(value.slice(0, 10));
  return value;
}

// Labels name UTC days directly, not instants to convert to a local session.
export function chartDate(utcLabel: string): string {
  return timestamp(utcLabel).slice(0, 10);
}

export function decimal(value: unknown, positive: boolean): string {
  // Exactly eight places, canonical unsigned integer part, no trailing newline.
  if (typeof value !== 'string' || !/^(?:0|[1-9][0-9]{0,9})\.[0-9]{8}(?![\s\S])/.test(value)
      || (positive && value === '0.00000000')) {
    throw new ContractError('Invalid fixed-point value.');
  }
  return value;
}

export function compareDecimal(left: string, right: string): number {
  // For validated fixed-width fractions, integer width then lexicographic order is exact.
  return left.length - right.length || (left < right ? -1 : left > right ? 1 : 0);
}

export function decodeBar(row: unknown): Bar {
  const raw = record(row);
  const bar = {
    timestamp: timestamp(raw.timestamp),
    open: decimal(raw.open, true), high: decimal(raw.high, true),
    low: decimal(raw.low, true), close: decimal(raw.close, true),
    volume: decimal(raw.volume, false),
  };
  if (compareDecimal(bar.open, bar.low) < 0 || compareDecimal(bar.close, bar.low) < 0
      || compareDecimal(bar.open, bar.high) > 0 || compareDecimal(bar.close, bar.high) > 0) {
    throw new ContractError('Inconsistent OHLC range.');
  }
  return bar;
}

export function decodeChartBars(value: unknown): ChartBars {
  const result = record(value);
  if (result.schema_version !== 1) throw new ContractError('Unsupported chart schema.');
  const series = record(result.series);
  if (!Object.entries(expectedSeries).every(([key, expected]) => series[key] === expected)) {
    throw new ContractError('Unexpected synthetic series metadata.');
  }
  if (!Array.isArray(result.bars) || result.bars.length > maxRows) {
    throw new ContractError('Invalid observation count.');
  }
  let previous = '';
  const bars = Array.from(result.bars, (row: unknown): Bar => {
    const bar = decodeBar(row);
    const day = chartDate(bar.timestamp);
    if (day <= previous || bar.timestamp < firstLabel || bar.timestamp > lastLabel) {
      throw new ContractError('Unordered, duplicate or out-of-range observation.');
    }
    previous = day;
    return bar;
  });
  return { schema_version: 1, series: expectedSeries, bars };
}

export function verifyHealth(value: unknown): void {
  const data = record(value);
  if (data.status !== 'ok' || data.service !== 'ada-market-framework' || data.api_version !== 1) {
    throw new ContractError('Unsupported health response.');
  }
}