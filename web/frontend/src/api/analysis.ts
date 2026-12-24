// SPDX-License-Identifier: Apache-2.0
import { calendarDate, ContractError, timestamp } from './contracts.ts';
import { decodeHistoricalBars, envelope, shape } from './history-contracts.ts';
import type { Bar } from './contracts.ts';
import type { HistoricalBars, HistoricalQuery } from './history-contracts.ts';

export const analysisBytes = 1_048_576;
export const defaults = { s: '20', e: '50', b: '20_2', r: '14', m: '12_26_9', a: '14' };
const names = { s: 'SMA', e: 'EMA', b: 'Bollinger', r: 'RSI', m: 'MACD', a: 'ATR' };
export type Kind = keyof typeof names;
export type Study = { code: string; kind: Kind; label: string; parameters: string[] };
// Calculation lower bound: a date for daily and a minute label for one-minute
// series. Empty means the full stored prefix.
export interface StudySettings { readonly configs: readonly string[]; readonly from: string }
export interface AnalysisQuery extends HistoricalQuery, StudySettings {}
export type Output = { name: string; values: readonly (string | null)[] };
export interface Indicator extends Study { outputs: readonly Output[] }
export interface Calculation { first: string | null; preceding: number; processed: number; full: boolean }
export interface Samples { indicators: readonly Indicator[]; calculation: Calculation }
export interface Analysis extends HistoricalBars, Samples {}

function requireValid(ok: boolean): asserts ok {
  if (!ok) throw new ContractError('Invalid historical analysis.');
}

export function studies(configs: readonly string[]): Study[] {
  requireValid(configs.length >= 1 && configs.length <= 8 && configs.join('-').length <= 64);
  const seen = new Set<string>();
  let averages = 0;
  return configs.map(code => {
    const kind = code[0] as Kind;
    requireValid(Object.hasOwn(names, kind));
    const parameters = code.slice(1).split('_');
    const average = kind === 's' || kind === 'e';
    const key = average ? code : kind;
    requireValid(!seen.has(key) && (!average || ++averages <= 4));
    seen.add(key);
    requireValid(parameters.length === (kind === 'm' ? 3 : kind === 'b' ? 2 : 1));
    parameters.forEach((text, i) => {
      if (kind === 'b' && i === 1) {
        requireValid(/^(?:0|[1-9]\d{0,2})(?:\.\d{0,2}[1-9])?$/.test(text) && Number(text) > 0 && Number(text) <= 100);
      } else requireValid(/^[1-9]\d{0,3}$/.test(text) && Number(text) <= 4096);
    });
    requireValid(kind !== 'm' || Number(parameters[0]) < Number(parameters[1]));
    return { code, kind, parameters, label: `${names[kind]} (${parameters.join(', ')})` };
  });
}

export function validateAnalysis(query: AnalysisQuery) {
  requireValid(timestamp(query.start) <= timestamp(query.end));
  if (query.from !== '') requireValid(calendarDate(query.from) <= query.start.slice(0, 10));
  return studies(query.configs);
}

function derived(value: unknown): string {
  requireValid(typeof value === 'string' && /^-?\d\.\d{20}E[+-]\d{4}$/.test(value));
  const exponent = Number(value.slice(-5));
  requireValid(exponent >= -4951 && exponent <= 12 && Number.isFinite(Number(value)));
  if (/^-?0/.test(value)) requireValid(/^-?0\.0{20}E\+0000$/.test(value));
  requireValid(!value.endsWith('E-0000'));
  return value;
}

// Domain checks on text that `derived` has accepted: its leading digit is zero
// only for zero itself. Number would round 100.0…07 to 100 and underflow a tiny
// negative value to -0, which is a permitted zero.
const negative = (text: string) => /^-[1-9]/.test(text);
function aboveHundred(text: string) {
  const exponent = Number(text.slice(-5));
  return !text.startsWith('-') && (exponent > 2 || (exponent === 2 && !/^1\.0{20}E/.test(text)));
}

export function decodeAnalysis(value: unknown, query: AnalysisQuery): Analysis {
  const expected = validateAnalysis(query);
  const { indicators, calculation, ...base } = envelope(value, 'series', 'bars', 'indicators', 'calculation');
  const data = decodeHistoricalBars(base, query);
  return { ...data, ...decodeSamples(indicators, calculation, data.bars, expected, query.start,
    query.from && query.from + 'T00:00:00Z', timestamp) };
}

// The part shared by daily and one-minute analysis. The caller has checked the
// bars; `lower` is the calculation start as a full label, or empty, and `label`
// applies the timeframe's own timestamp rule.
export function decodeSamples(indicators: unknown, calculation: unknown, bars: readonly Bar[], expected: readonly Study[],
  start: string, lower: string, label: (value: unknown) => string): Samples {
  const meta = shape(calculation, ['first_timestamp', 'preceding_observations', 'observations_processed', 'full_stored_prefix']);
  const { preceding_observations: preceding, observations_processed: processed } = meta;
  const full = lower === '';
  requireValid(meta.full_stored_prefix === full && typeof preceding === 'number' && Number.isInteger(preceding)
    && preceding >= 0 && processed === preceding + bars.length && processed <= 16384);
  const first = meta.first_timestamp === null ? null : label(meta.first_timestamp);
  requireValid((first === null) === (processed === 0));
  if (first) requireValid(first >= lower && (preceding ? first < start : first === bars[0]?.timestamp));
  requireValid(Array.isArray(indicators) && indicators.length === expected.length);
  const results = expected.map((study, index) => {
    const { kind, parameters } = study;
    const fields = kind === 'b' ? ['middle', 'upper', 'lower', 'standard_deviation']
      : kind === 'm' ? ['line', 'signal', 'histogram'] : ['values'];
    const item = shape(indicators[index], ['config', ...fields]);
    requireValid(item.config === study.code);
    const outputs = fields.map(name => {
      const column = item[name];
      requireValid(Array.isArray(column) && column.length === bars.length);
      // Validate presence, never recompute or fill a sample.
      const ready = kind === 'm' ? Number(parameters[1]) + (name === 'line' ? 0 : Number(parameters[2]) - 1)
        : Number(parameters[0]) + (kind === 'r' ? 1 : 0);
      const values = Array.from(column, (sample: unknown, j) => {
        if (preceding + j + 1 < ready) { requireValid(sample === null); return null; }
        const text = derived(sample);
        if (kind === 'r' || kind === 'a' || name === 'standard_deviation') requireValid(!negative(text));
        if (kind === 'r') requireValid(!aboveHundred(text));
        return text;
      });
      return { name, values };
    });
    return { ...study, outputs };
  });
  return { indicators: results, calculation: { first, preceding, processed, full } };
}