// SPDX-License-Identifier: Apache-2.0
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