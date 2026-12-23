// SPDX-License-Identifier: Apache-2.0
import type { Bar } from '../api/contracts.ts';
import { ContractError } from '../api/contracts.ts';
import type { TimestampRange } from '../api/history-contracts.ts';
import { intervalEnd, minuteLabel, minuteSeconds } from '../api/minute-contracts.ts';

// datetime-local values carry no zone. They are read as UTC text, never
// through a Date in the browser's time zone.
export function minuteFromInput(value: string): string {
  if (!/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/.test(value)) throw new ContractError('Expected a whole UTC minute.');
  return minuteLabel(value + ':00Z');
}

export function minuteRange(start: string, end: string): TimestampRange {
  const first = minuteFromInput(start);
  const last = minuteFromInput(end);
  if (first > last) throw new ContractError('Start must not follow End.');
  return { start: first, end: last };
}

export function minuteInput(label: string): string { return minuteLabel(label).slice(0, 16); }

export interface TimeJump { readonly after: string; readonly before: string; readonly missing: number }

// Adjacent stored rows more than one minute apart. This states only that the
// labels between them are not stored, not why.
export function timeJumps(bars: readonly Bar[]): TimeJump[] {
  const result: TimeJump[] = [];
  for (let i = 1; i < bars.length; i++) {
    const after = bars[i - 1]!.timestamp;
    const before = bars[i]!.timestamp;
    const missing = (minuteSeconds(before) - minuteSeconds(after)) / 60 - 1;
    if (missing > 0) result.push({ after, before, missing });
  }
  return result;
}

const labels = (count: number) => `${count} minute label${count === 1 ? '' : 's'} not stored`;
const listed = 5;

export function describeJumps(jumps: readonly TimeJump[]): string {
  if (!jumps.length) return 'No time jumps between loaded observations.';
  const shown = jumps.slice(0, listed).map(jump => `${jump.after} → ${jump.before} (${labels(jump.missing)})`);
  const rest = jumps.length - shown.length;
  return `${jumps.length} time jump${jumps.length === 1 ? '' : 's'}, each drawn as one empty slot: ${shown.join('; ')}`
    + (rest ? `; and ${rest} more, shown in the inspector.` : '.');
}

export function describeMinute(bars: readonly Bar[], index: number): string {
  const bar = bars[index];
  if (!bar) return '';
  const jump = (other: Bar | undefined, text: string) => {
    if (!other) return '';
    const missing = Math.abs(minuteSeconds(bar.timestamp) - minuteSeconds(other.timestamp)) / 60 - 1;
    return missing > 0 ? ` Time jump ${text} ${other.timestamp}: ${labels(missing)}.` : '';
  };
  return `Observation ${index + 1} of ${bars.length}. Interval start (label) ${bar.timestamp}, included;`
    + ` interval end ${intervalEnd(bar.timestamp)}, excluded. Publication time is not stored.`
    + jump(bars[index - 1], 'from') + jump(bars[index + 1], 'to');
}
