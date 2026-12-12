// SPDX-License-Identifier: Apache-2.0
import { ContractError, decodeChartBars, expectedSeries, firstLabel, lastLabel, maxChartBytes, verifyHealth } from './contracts.ts';
import type { ChartBars } from './contracts.ts';

const chartUrl = '/api/v1/demo/chart-bars?' + new URLSearchParams({
  symbol: expectedSeries.symbol, start: firstLabel, end: lastLabel,
});

class ServiceError extends Error {}

async function fetchJson(fetcher: typeof fetch, url: string, limit: number, signal: AbortSignal): Promise<unknown> {
  const response = await fetcher(url, { signal, redirect: 'error', credentials: 'omit' });
  if (!response.ok) throw new ServiceError(`Local API returned HTTP ${response.status}.`);
  return readJson(response, limit);
}

export function mediaType(response: Response): string | undefined {
  return response.headers.get('content-type')?.split(';')[0];
}

export function discard(response: Response) { void response.body?.cancel().catch(() => undefined); }

export async function readJson(response: Response, limit: number): Promise<unknown> {
  if (mediaType(response) !== 'application/json') {
    discard(response);
    throw new ContractError('Expected a JSON response.');
  }
  const text = await readText(response, limit);
  try { return JSON.parse(text) as unknown; }
  catch { throw new ContractError('Invalid JSON response.'); }
}

export async function readText(response: Response, limit: number): Promise<string> {
  if (!response.body) throw new ContractError('Expected a response body.');
  const reader = response.body.getReader();
  const decoder = new TextDecoder('utf-8', { fatal: true });
  let text = '';
  let bytes = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      bytes += value.byteLength;
      if (bytes > limit) throw new ContractError('Local response exceeds its byte limit.');
      text += decoder.decode(value, { stream: true });
    }
    return text + decoder.decode();
  } catch (error) {
    void reader.cancel().catch(() => undefined);
    if (error instanceof TypeError) {
      throw new ContractError('Invalid response encoding or stream.');
    }
    throw error;
  } finally {
    reader.releaseLock();
  }
}

export type LoadState =
  | { kind: 'loading'; connected: boolean }
  | { kind: 'success' | 'empty'; connected: true; data: ChartBars }
  | { kind: 'error'; connected: boolean; message: string };

export function createLoader(publish: (state: LoadState) => void, fetcher: typeof fetch = fetch, timeout = 5_000) {
  let active: AbortController | undefined;

  function cancel() {
    const previous = active;
    active = undefined;
    previous?.abort();
  }

  async function load(): Promise<void> {
    cancel();
    const controller = new AbortController();
    const signal = controller.signal;
    active = controller;
    let connected = false;
    const timer = setTimeout(() => controller.abort(), timeout);
    try {
      publish({ kind: 'loading', connected });
      verifyHealth(await fetchJson(fetcher, '/api/v1/health', 4_096, signal));
      if (active !== controller) return;
      signal.throwIfAborted();
      connected = true;
      publish({ kind: 'loading', connected });
      const data = decodeChartBars(await fetchJson(fetcher, chartUrl, maxChartBytes, signal));
      if (active !== controller) return;
      signal.throwIfAborted();
      publish({ kind: data.bars.length ? 'success' : 'empty', connected, data });
    } catch (error) {
      if (active !== controller) return;
      const message = signal.aborted ? 'Local API request timed out.'
        : error instanceof ContractError ? `Local API response rejected: ${error.message}`
        : error instanceof ServiceError ? error.message : 'Could not reach the local Ada server.';
      publish({ kind: 'error', connected, message });
    } finally {
      clearTimeout(timer);
      if (active === controller) active = undefined;
    }
  }

  return { load, cancel };
}