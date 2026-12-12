// SPDX-License-Identifier: Apache-2.0
import { historicalRows } from '../api/history-contracts.ts';
import type { HistoricalAvailability } from '../api/history-contracts.ts';
import { subtractMonths } from './range.ts';

export type QueryPreset = 'month' | 'year' | 'bounded' | 'all';

export function queryDates(info: HistoricalAvailability, preset: QueryPreset): { start: string; end: string } | null {
  if (!info.first_timestamp || !info.last_timestamp) return null;
  const first = info.first_timestamp.slice(0, 10);
  const end = info.last_timestamp.slice(0, 10);
  switch (preset) {
    case 'bounded': return info.suggested_range && {
      start: info.suggested_range.start.slice(0, 10), end: info.suggested_range.end.slice(0, 10),
    };
    case 'all': return BigInt(info.observation_count) <= BigInt(historicalRows) ? { start: first, end } : null;
    case 'month': case 'year': {
      const before = subtractMonths(end, preset === 'month' ? 1 : 12);
      return { start: before < first ? first : before, end };
    }
  }
}