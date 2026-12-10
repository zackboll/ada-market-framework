// SPDX-License-Identifier: Apache-2.0
import { chartDate, daysInMonth } from '../api/contracts.ts';
import type { Bar } from '../api/contracts.ts';

export type RangeMonths = 1 | 3 | 6 | 12;

export function rangeStart(bars: readonly Bar[], months: RangeMonths): number {
  const last = bars.at(-1);
  if (!last) return 0;
  const date = chartDate(last.timestamp);
  const index = Number(date.slice(0, 4)) * 12 + Number(date.slice(5, 7)) - 1 - months;
  const year = Math.floor(index / 12);
  const month = index % 12 + 1;
  const day = Math.min(Number(date.slice(8, 10)), daysInMonth(year, month));
  const start = `${year.toString().padStart(4, '0')}-${month.toString().padStart(2, '0')}-${day.toString().padStart(2, '0')}`;
  const first = bars.findIndex(bar => chartDate(bar.timestamp) >= start);
  return first < 0 ? 0 : first;
}