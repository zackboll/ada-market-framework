// SPDX-License-Identifier: Apache-2.0
import { TickMarkType } from 'lightweight-charts';
import type { Time } from 'lightweight-charts';
import { decimal } from '../api/contracts.ts';

// Approximate display only. In particular, the valid greatest decimal rounds
// up to 1e10. Do not compare or recover authoritative values from this double.
export function chartNumber(exact: string, positive: boolean): number {
  const number = Number(decimal(exact, positive));
  if (!Number.isFinite(number) || number > 1e10 || number < (positive ? 1e-8 : 0)) {
    throw new RangeError('Value is not chartable.');
  }
  return number;
}

// All parts come from the UTC ISO text. The library's default tick formatter
// goes through a local Date, which shifts labels in a skipped DST hour.
export function minuteText(time: Time): string {
  return typeof time === 'number' ? new Date(time * 1000).toISOString().slice(0, 16).replace('T', ' ') : '';
}

export function minuteTick(time: Time, type: TickMarkType): string {
  const text = minuteText(time);
  switch (type) {
    case TickMarkType.Year: return text.slice(0, 4);
    case TickMarkType.Month: return text.slice(0, 7);
    case TickMarkType.DayOfMonth: return text.slice(5, 10);
    default: return text.slice(11);
  }
}
