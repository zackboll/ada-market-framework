// SPDX-License-Identifier: Apache-2.0
import { discard, readJson } from './client.ts';
import { ContractError } from './contracts.ts';
import { runId } from './research-contracts.ts';
import type { Dataset, Query, Settings } from './research-contracts.ts';
import type { PairedClock } from './research-comparison-contracts.ts';
import type { MinuteSettings } from './research-minute-contracts.ts';

export class ResearchRequestError extends Error {}
export class ObsoleteRequest extends Error {}
class Unauthorized extends ResearchRequestError {}
type Channel = 'unlock' | 'status' | 'mutation' | 'result' | 'price' | 'ledger' | 'fill' | 'comparison' | 'paired';
export type Body = Settings | MinuteSettings;
type Endpoint = 'configuration' | 'status' | 'apply' | 'runs' | 'acknowledge' | `result/${Dataset | 'sessions' | 'summary'}`
  | 'result/comparison' | `result/comparison-${PairedClock}`;

export function createResearchClient(onLock: () => void, fetcher: typeof fetch = fetch, timeout = 5_000) {
  let token: string | undefined;
  const active = new Map<Channel, AbortController>();
  function cancel(channel: Channel) {
    const old = active.get(channel);
    active.delete(channel);
    old?.abort();
  }
  function lock() {
    token = undefined;
    for (const channel of active.keys()) cancel(channel);
    onLock();
  }
  async function request<T>(channel: Channel, endpoint: Endpoint, decode: (value: unknown) => T,
    params?: URLSearchParams, body?: Body | { schema_version: 1 | 2; run_id: string }, candidate?: string): Promise<T> {
    cancel(channel);
    const bearer = candidate ?? token;
    if (!bearer) throw new ObsoleteRequest();
    const controller = new AbortController();
    const signal = controller.signal;
    active.set(channel, controller);
    const timer = setTimeout(() => controller.abort(), timeout);
    const current = () => active.get(channel) === controller;
    const check = () => { if (!current()) throw new ObsoleteRequest(); signal.throwIfAborted(); };
    try {
      const response = await fetcher(`/api/v1/research/${endpoint}${params ? '?' + params : ''}`, {
        method: body ? 'POST' : 'GET', mode: 'same-origin', redirect: 'error', credentials: 'omit', cache: 'no-store',
        signal, headers: { Authorization: `Bearer ${bearer}`, ...(body && { 'Content-Type': 'application/json' }) },
        ...(body && { body: JSON.stringify(body) }),
      });
      if (!current() || signal.aborted) { discard(response); check(); }
      if (!response.ok) {
        discard(response);
        if (response.status === 401) {
          lock();
          throw new Unauthorized('A valid dedicated research token is required.');
        }
        throw new ResearchRequestError(response.status === 409 ? 'Run conflict. Refresh status before taking another action.'
          : response.status === 422 ? 'The selection exceeds the release or slot limit of one run. Choose a shorter range or fewer series.'
          : response.status === 400 ? 'Ada rejected the settings or page selection.' : 'Research service unavailable.');
      }
      if (response.status !== (endpoint === 'runs' ? 202 : 200)) throw new ContractError('Unexpected research status code.');
      const raw = await readJson(response, ['result/bars', 'result/equity', 'result/sessions', 'result/comparison-releases', 'result/comparison-sessions'].includes(endpoint) ? 131_072 : 65_536);
      check();
      const data = decode(raw);
      if (candidate !== undefined) token = candidate;
      return data;
    } catch (error) {
      if (error instanceof Unauthorized) throw error;
      if (!current()) throw new ObsoleteRequest();
      if (signal.aborted) throw new ResearchRequestError('Local request timed out. This does not cancel an admitted run.');
      throw error;
    } finally {
      clearTimeout(timer);
      if (current()) active.delete(channel);
    }
  }
  return {
    cancel, lock,
    unlock<T>(key: string, decode: (value: unknown) => T) {
      if (!/^[0-9a-fA-F]{64}(?![\s\S])/.test(key)) throw new ResearchRequestError('Enter exactly 64 hexadecimal characters.');
      return request('unlock', 'configuration', decode, undefined, undefined, key);
    },
    status: <T>(decode: (value: unknown) => T) => request('status', 'status', decode),
    apply: <T>(body: Body, decode: (value: unknown) => T) => request('mutation', 'apply', decode, undefined, body),
    run: <T>(body: Body, idle: string, decode: (value: unknown) => T) =>
      request('mutation', 'runs', decode, new URLSearchParams({ idle }), body),
    acknowledge: <T>(id: string, decode: (value: unknown) => T, version: 1 | 2 = 1) =>
      request('mutation', 'acknowledge', decode, undefined, { schema_version: version, run_id: runId(id) }),
    summary: <T>(id: string, decode: (value: unknown) => T) =>
      request('result', 'result/summary', decode, new URLSearchParams({ run_id: runId(id) })),
    comparison: <T>(id: string, decode: (value: unknown) => T) =>
      request('comparison', 'result/comparison', decode, new URLSearchParams({ run_id: runId(id) })),
    pairs: <T>(clock: PairedClock, id: string, after: number, decode: (value: unknown) => T) =>
      request('paired', `result/comparison-${clock}`, decode, new URLSearchParams({ run_id: runId(id), after: String(after) })),
    page<T>(channel: 'result' | 'price' | 'ledger' | 'fill', kind: Dataset | 'sessions', id: string, q: Query, decode: (value: unknown) => T) {
      const params = new URLSearchParams({ run_id: runId(id), after: String(q.after) });
      if (q.slot) params.set('slot', String(q.slot));
      if (q.disposition) params.set('disposition', q.disposition);
      if (q.detail) params.set('detail', '1');
      return request(channel, `result/${kind}`, decode, params);
    },
  };
}