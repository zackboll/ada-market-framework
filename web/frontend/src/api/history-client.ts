// SPDX-License-Identifier: Apache-2.0
import { discard, mediaType, readJson, readText } from './client.ts';
import { ContractError, record, timestamp } from './contracts.ts';
import { availabilityBytes, decodeAvailability, decodeHistoricalBars, decodeSeriesIdentity, decodeSeriesPage, decodeSymbolPage,
  DuplicateChartDay, historicalBytes, historicalRows, seriesAfter, seriesPageSize,
  supportsChart, symbol, symbolPageSize } from './history-contracts.ts';
import type { HistoricalQuery, SeriesIdentity } from './history-contracts.ts';
import { analysisBytes, decodeAnalysis, validateAnalysis } from './analysis.ts';
import type { AnalysisQuery } from './analysis.ts';
import { capabilityHeader, decodeMinuteAvailability, decodeMinuteBars, minuteCapability, minuteLabel,
  supportsMinutes } from './minute-contracts.ts';
import type { MinuteAnchor } from './minute-contracts.ts';
import { analysisCapabilityHeader, decodeMinuteAnalysis, minuteAnalysisCapability, validateMinuteAnalysis } from './minute-analysis.ts';

export type HistoricalFailure = 'unauthorized' | 'unavailable' | 'timeout' | 'malformed' | 'duplicate_day'
  | 'result_limit' | 'history_limit' | 'numerical_error' | 'unsupported_series' | 'minute_disabled' | 'database_busy' | 'overload';
export type HistoricalResult<T> = { kind: 'success'; data: T }
  | { kind: 'error'; failure: HistoricalFailure } | { kind: 'obsolete' };

class Failure extends Error {
  readonly category: HistoricalFailure;
  constructor(category: HistoricalFailure) { super(category); this.category = category; }
}

const errorBytes = 4_096;
const root = '/api/v1/history/';

export function validToken(token: string): boolean {
  return token.length === 64 && /^[0-9a-fA-F]{64}$/.test(token);
}

async function checkStatus(response: Response) {
  if (response.status === 200) return;
  if (response.status === 401) {
    discard(response);
    throw new Failure('unauthorized');
  }
  if (mediaType(response) !== 'application/json') {
    if (response.status === 503 && mediaType(response) === 'text/plain'
        && await readText(response, errorBytes) === 'Service Unavailable\n') throw new Failure('overload');
    discard(response);
    throw new Failure(response.status >= 500 ? 'unavailable' : 'malformed');
  }
  const data = record(await readJson(response, errorBytes));
  const error = record(data.error);
  if (Object.keys(data).length !== 1 || Object.keys(error).length !== 2
      || typeof error.code !== 'string' || typeof error.message !== 'string') throw new Failure('malformed');
  if (response.status === 400 && error.code === 'result_limit') throw new Failure('result_limit');
  if (response.status === 400 && error.code === 'history_limit') throw new Failure('history_limit');
  if (response.status === 500 && error.code === 'numerical_error') throw new Failure('numerical_error');
  if (response.status === 422 && error.code === 'unsupported_series') throw new Failure('unsupported_series');
  if (response.status === 403 && error.code === 'minute_history_disabled') throw new Failure('minute_disabled');
  if (response.status === 503 && error.code === 'database_busy') throw new Failure('database_busy');
  throw new Failure(response.status >= 500 ? 'unavailable' : 'malformed');
}

// Only these typed operations can attach the token; callers cannot supply a URL.
export function createHistoricalClient(fetcher: typeof fetch = fetch, timeout = 5_000) {
  let token: string | undefined;
  let active: AbortController | undefined;
  // As advertised by the latest authorized symbol page, until a current
  // response says that the server no longer offers it.
  let minuteHistory = false;
  // Advertised separately: a server can offer minute bars without indicators.
  let minuteAnalysis = false;

  function cancel() {
    const prior = active;
    active = undefined;
    prior?.abort();
  }

  function lock() { token = undefined; minuteHistory = minuteAnalysis = false; cancel(); }

  async function request<T>(endpoint: 'symbols' | 'series' | 'bars' | 'availability' | 'analysis'
    | 'minute-bars' | 'minute-availability' | 'minute-analysis', params: URLSearchParams,
    decode: (value: unknown) => T, candidate?: string): Promise<HistoricalResult<T>> {
    cancel();
    const bearer = candidate ?? token;
    if (!bearer) return { kind: 'error', failure: 'unauthorized' };
    const controller = new AbortController();
    const { signal } = controller;
    active = controller;
    const timer = setTimeout(() => controller.abort(), timeout);
    try {
      const response = await fetcher(root + endpoint + '?' + params, {
        signal, redirect: 'error', credentials: 'omit', mode: 'same-origin', cache: 'no-store',
        headers: { Authorization: `Bearer ${bearer}` },
      });
      if (active !== controller || signal.aborted) { discard(response); signal.throwIfAborted(); return { kind: 'obsolete' }; }
      await checkStatus(response);
      const limit = endpoint === 'availability' || endpoint === 'minute-availability' ? availabilityBytes
        : endpoint === 'analysis' || endpoint === 'minute-analysis' ? analysisBytes : historicalBytes;
      const data = decode(await readJson(response, limit));
      if (active !== controller) return { kind: 'obsolete' };
      signal.throwIfAborted();
      if (candidate !== undefined) token = candidate;
      if (endpoint === 'symbols') {
        minuteHistory = response.headers.get(capabilityHeader) === minuteCapability;
        minuteAnalysis = minuteHistory && response.headers.get(analysisCapabilityHeader) === minuteAnalysisCapability;
      }
      return { kind: 'success', data };
    } catch (error) {
      if (active !== controller) return { kind: 'obsolete' };
      const failure = signal.aborted ? 'timeout' : error instanceof Failure ? error.category
        : error instanceof DuplicateChartDay ? 'duplicate_day'
        : error instanceof ContractError ? 'malformed' : 'unavailable';
      if (failure === 'unauthorized') lock();
      if (failure === 'minute_disabled') minuteHistory = minuteAnalysis = false;
      return { kind: 'error', failure };
    } finally {
      clearTimeout(timer);
      if (active === controller) active = undefined;
    }
  }

  function symbols(after?: string, candidate?: string) {
    const params = new URLSearchParams({ limit: String(symbolPageSize) });
    if (after !== undefined) params.set('after', symbol(after));
    return request('symbols', params, value => decodeSymbolPage(value, after), candidate);
  }

  return {
    cancel, lock,
    minuteHistory: () => minuteHistory,
    offersMinuteAnalysis: () => minuteAnalysis,
    unlock(candidate: string) {
      lock();
      if (!validToken(candidate)) throw new ContractError('Expected exactly 64 hexadecimal characters.');
      return symbols(undefined, candidate);
    },
    symbols: (after?: string) => symbols(after),
    series(requestedSymbol: string, after?: string) {
      const params = new URLSearchParams({ symbol: symbol(requestedSymbol), limit: String(seriesPageSize) });
      if (after !== undefined) { seriesAfter(after, requestedSymbol); params.set('after', after); }
      return request('series', params, value => decodeSeriesPage(value, requestedSymbol, after));
    },
    availability(identity: SeriesIdentity) {
      const series = decodeSeriesIdentity(identity);
      if (!supportsChart(series)) return Promise.resolve({ kind: 'error', failure: 'unsupported_series' } as const);
      return request('availability', new URLSearchParams({ ...series }), value => decodeAvailability(value, series));
    },
    analysis({ series: identity, start, end, configs, from }: AnalysisQuery) {
      const series = decodeSeriesIdentity(identity);
      if (!supportsChart(series)) return Promise.resolve({ kind: 'error', failure: 'unsupported_series' } as const);
      const query = { series, start, end, configs: [...configs], from };
      validateAnalysis(query);
      const params = new URLSearchParams({ ...series, start, end, indicators: configs.join('-') });
      if (from) params.set('from', from);
      return request('analysis', params, value => decodeAnalysis(value, query));
    },
    bars({ series: identity, start, end }: HistoricalQuery) {
      const series = decodeSeriesIdentity(identity);
      if (!supportsChart(series)) return Promise.resolve({ kind: 'error', failure: 'unsupported_series' } as const);
      if (timestamp(start) > timestamp(end)) throw new ContractError('Invalid historical range.');
      const params = new URLSearchParams({ ...series, start, end, limit: String(historicalRows) });
      return request('bars', params, value => decodeHistoricalBars(value, { series, start, end }));
    },
    minuteAvailability(identity: SeriesIdentity, anchor?: MinuteAnchor) {
      const series = decodeSeriesIdentity(identity);
      if (!supportsMinutes(series)) return Promise.resolve({ kind: 'error', failure: 'unsupported_series' } as const);
      const params = new URLSearchParams({ ...series });
      if (anchor) {
        if ('before' in anchor) params.set('before', minuteLabel(anchor.before));
        else params.set('after', minuteLabel(anchor.after));
      }
      return request('minute-availability', params, value => decodeMinuteAvailability(value, series, anchor));
    },
    minuteBars({ series: identity, start, end }: HistoricalQuery) {
      const series = decodeSeriesIdentity(identity);
      if (!supportsMinutes(series)) return Promise.resolve({ kind: 'error', failure: 'unsupported_series' } as const);
      if (minuteLabel(start) > minuteLabel(end)) throw new ContractError('Invalid minute range.');
      return request('minute-bars', new URLSearchParams({ ...series, start, end }),
        value => decodeMinuteBars(value, { series, start, end }));
    },
    minuteAnalysis({ series: identity, start, end, configs, from }: AnalysisQuery) {
      const series = decodeSeriesIdentity(identity);
      if (!supportsMinutes(series)) return Promise.resolve({ kind: 'error', failure: 'unsupported_series' } as const);
      const query = { series, start, end, configs: [...configs], from };
      validateMinuteAnalysis(query);
      const params = new URLSearchParams({ ...series, start, end, indicators: configs.join('-') });
      if (from) params.set('from', from);
      return request('minute-analysis', params, value => decodeMinuteAnalysis(value, query));
    },
  };
}