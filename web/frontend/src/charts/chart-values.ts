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
// Seconds appear only when they are not zero: a bar label never has any, but an
// availability can, because its lag is any number of whole seconds.
export function minuteText(time: Time): string {
  return typeof time === 'number' ? new Date(time * 1000).toISOString().slice(0, 19).replace('T', ' ').replace(/:00$/, '') : '';
}

// One empty slot after each minute that the next row does not follow directly.
// Zero is the Unix epoch, a time like any other.
export function emptySlots(times: readonly number[]): number[] {
  return times.slice(1).flatMap((next, i) => next - times[i]! > 60 ? [times[i]! + 60] : []);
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
