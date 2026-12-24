// SPDX-License-Identifier: Apache-2.0
import { decodeSamples, studies } from './analysis.ts';
import type { AnalysisQuery, Samples } from './analysis.ts';
import { ContractError } from './contracts.ts';
import { envelope } from './history-contracts.ts';
import { decodeMinuteBars, minuteLabel, minuteSeconds } from './minute-contracts.ts';
import type { MinuteBars } from './minute-contracts.ts';

// A header of its own: clients of the first capability compare that header's
// whole value, so nothing can be added to it.
export const analysisCapabilityHeader = 'Market-History-Analysis-Capabilities';
export const minuteAnalysisCapability = 'minute-analysis-v1';

export interface MinuteAnalysis extends MinuteBars, Samples {}

// Unlike the daily query, `from` is an exact minute label.
export function validateMinuteAnalysis(query: AnalysisQuery) {
  const start = minuteLabel(query.start);
  if (start > minuteLabel(query.end) || (query.from !== '' && minuteLabel(query.from) > start)) {
    throw new ContractError('Invalid minute analysis range.');
  }
  return studies(query.configs);
}

export function decodeMinuteAnalysis(value: unknown, query: AnalysisQuery): MinuteAnalysis {
  const expected = validateMinuteAnalysis(query);
  const { indicators, calculation, ...base } = envelope(value, 'series', 'interval_seconds', 'bars', 'indicators', 'calculation');
  const data = decodeMinuteBars(base, query);
  const samples = decodeSamples(indicators, calculation, data.bars, expected, query.start, query.from, minuteLabel);
  const { first, preceding } = samples.calculation;
  // Every preceding row needs a minute of its own before the displayed range.
  if (first && preceding > (minuteSeconds(query.start) - minuteSeconds(first)) / 60) {
    throw new ContractError('Inconsistent warm-up count.');
  }
  return { ...data, ...samples };
}
