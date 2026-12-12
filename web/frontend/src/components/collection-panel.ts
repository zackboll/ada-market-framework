// SPDX-License-Identifier: Apache-2.0
import { discard, mediaType, readJson } from '../api/client.ts';
import { calendarDate, record } from '../api/contracts.ts';
import { validToken } from '../api/history-client.ts';
import { symbol } from '../api/history-contracts.ts';
import { mountSynchronization } from './synchronization-panel.ts';

const phases = {
  accepted: 'Accepted', collecting: 'Collecting', collection_completed: 'Collection completed · ready to import if authorized',
  collection_failed: 'Collection failed', collection_outcome_unknown: 'Collection outcome unknown — reconcile before acknowledging',
  import_accepted: 'Import accepted', importing: 'Importing', import_completed: 'Import completed', import_failed: 'Import failed',
  awaiting_export_authorization: 'Awaiting separate administrator export authorization',
} as const;
type Phase = keyof typeof phases;
type Job = { id: string; state: Phase; category: string; elapsed: number; requested: number; received: number;
  missing: number; observations: number; attempts: number; newBars: number; repeat: boolean };
type Snapshot = { job: Job | null; service: string; policy: string; checking: boolean; syncConfigured: boolean; calendarError: boolean };
type Submission = { schema_version: 1; submission_id: string; symbols: string[]; start: string; end: string; asof: string };
const active = (job: Job | null | undefined) => !!job &&
  ['accepted', 'collecting', 'import_accepted', 'importing'].includes(job.state);
const profile = 'Alpaca · US stocks and ETFs · 1Day · SIP · Raw · USD · ascending';
const limits = 'At most 10 symbols, 366 inclusive days, 3,000 observations, 10 provider attempts per collection and per rolling minute, and 120 seconds. Administrator limits may be tighter.';
const target = 'Development database';

function count(value: unknown, max: number): number {
  if (typeof value !== 'number' || !Number.isSafeInteger(value) || value < 0 || value > max) throw new Error();
  return value;
}

function decode(value: unknown): Snapshot {
  const data = record(value);
  if (data.schema_version !== 1 || data.destination !== target || typeof data.checking_service !== 'boolean'
    || typeof data.synchronization_configured !== 'boolean' || typeof data.calendar_error !== 'boolean'
    || typeof data.service !== 'string' || !['unchecked', 'available', 'busy', 'unavailable'].includes(data.service)
    || typeof data.export_policy !== 'string' || !['unchecked', 'enabled', 'disabled'].includes(data.export_policy)) throw new Error();
  const snapshot = { job: null, service: data.service, policy: data.export_policy, checking: data.checking_service,
    syncConfigured: data.synchronization_configured, calendarError: data.calendar_error };
  if (data.job === null) return snapshot;
  const job = record(data.job);
  if (typeof job.submission_id !== 'string' || !/^[A-Za-z0-9_-]{1,64}$/.test(job.submission_id)
    || typeof job.state !== 'string' || !Object.hasOwn(phases, job.state) || typeof job.already_imported !== 'boolean'
    || typeof job.category !== 'string' || !/^[a-z_]{0,48}$/.test(job.category)) throw new Error();
  return { ...snapshot, job: { id: job.submission_id, state: job.state as Phase, category: job.category,
    elapsed: count(job.elapsed_ms, Number.MAX_SAFE_INTEGER), requested: count(job.requested_symbols, 10),
    received: count(job.received_symbols, 10), missing: count(job.missing_symbols, 10),
    observations: count(job.observations, 3_000), attempts: count(job.http_attempts, 10),
    newBars: count(job.new_bars, 3_000), repeat: job.already_imported } };
}

class Rejected extends Error {
  constructor(readonly status: number) { super(); }
}

export function mountCollection(imported: () => void, lifetime: AbortSignal) {
  const panel = document.createElement('section');
  panel.className = 'history-controls terminal collection-panel';
  panel.setAttribute('aria-labelledby', 'collection-title');
  // Static template only; operation data is always written with textContent.
  panel.innerHTML = `
    <h2 id="collection-title">Historical collection and import</h2>
    <div class="auth-controls">
      <form id="collection-unlock-form" class="auth-controls" autocomplete="off">
        <label for="collection-token">Separate collection token</label>
        <input id="collection-token" type="password" maxlength="64" autocomplete="off" spellcheck="false" required>
        <button id="collection-unlock">Unlock collection</button>
      </form>
      <button id="collection-lock" type="button">Lock collection</button>
    </div>
    <p class="control-note">Locking, leaving, or closing the browser does not cancel an admitted job.</p>
    <fieldset id="collection-controls" disabled>
      <legend>Explicit collection request · ${target}</legend>
      <div class="query-controls">
        <label>Symbols <input id="collection-symbols" type="text" maxlength="329" placeholder="Comma-separated symbols" autocomplete="off" spellcheck="false"></label>
        <label>Start <input id="collection-start" type="date" autocomplete="off"></label>
        <label>End <input id="collection-end" type="date" autocomplete="off"></label>
        <label>Asof mapping date <input id="collection-asof" type="date" autocomplete="off"></label>
        <button id="collection-review" type="button">Review collection</button>
      </div>
      <p class="control-note">Inclusive UTC label dates. Asof sets symbol mapping, not retrieval time or point-in-time availability.</p>
      <p class="control-note">${profile}. ${limits}</p>
      <div id="collection-confirmation" hidden>
        <p id="collection-summary"></p>
        <button id="collection-confirm" type="button">Confirm collection</button>
        <button id="collection-cancel" type="button">Cancel review</button>
      </div>
      <div class="page-controls">
        <button id="collection-refresh" type="button">Refresh job</button>
        <button id="collection-probe" type="button">Check service and export policy</button>
        <button id="collection-import" type="button">Import completed run</button>
        <button id="collection-ack" type="button">Acknowledge and retire job</button>
      </div>
    </fieldset>
    <p id="collection-service" class="control-note"></p>
    <p id="collection-job" aria-live="polite"></p>
    <p id="collection-stats" class="control-note"></p>
    <p id="collection-notice" role="status"></p>`;
  document.querySelector('main > .terminal')?.after(panel);
  const el = <T extends HTMLElement>(id: string) => panel.querySelector<T>(`#collection-${id}`)!;
  const input = (id: string) => el<HTMLInputElement>(id);
  const button = (id: string) => el<HTMLButtonElement>(id);
  const fields = ['symbols', 'start', 'end', 'asof'].map(input);
  let token = '', pending: Submission | undefined, snapshot: Snapshot | undefined;
  let controller: AbortController | undefined, timer: ReturnType<typeof setTimeout> | undefined;
  let refreshed = '';
  let submissionUnconfirmed = false;
  const sync = mountSynchronization(panel, () => token, imported, () => lock('Collection authorization rejected.'), lifetime);
  const notice = (message: string) => { el('notice').textContent = message; };
  const cancelReview = () => {
    pending = undefined;
    el('confirmation').hidden = true;
    el('summary').textContent = '';
  };

  function render() {
    const job = snapshot?.job;
    const busy = !!controller || !!snapshot?.checking;
    el<HTMLFieldSetElement>('controls').disabled = !token || !snapshot;
    button('unlock').disabled = input('token').disabled = !!token || !!controller;
    button('lock').disabled = !token && !controller;
    button('review').disabled = busy || !!job || submissionUnconfirmed;
    button('confirm').disabled = busy || !!job || submissionUnconfirmed;
    button('refresh').disabled = !!controller;
    button('probe').disabled = busy || active(job);
    button('import').disabled = busy || !job || !['collection_completed', 'awaiting_export_authorization', 'import_failed'].includes(job.state);
    button('ack').disabled = busy || !job || active(job);
    el('service').textContent = snapshot ? `Service: ${snapshot.checking ? 'checking…' : snapshot.service} · Export policy (last checked): ${snapshot.policy}` : '';
    el('job').textContent = job ? phases[job.state] + (job.category ? ` (${job.category})` : '') : snapshot ? 'No retained job.' : '';
    button('ack').textContent = job?.state === 'collection_outcome_unknown'
      ? 'Acknowledge reconciled unknown outcome' : 'Acknowledge and retire job';
    const verified = job && (job.observations > 0 || job.missing > 0);
    el('stats').textContent = job ? `Elapsed ${(job.elapsed / 1_000).toFixed(1)} s · Requested ${job.requested} · Received ${verified ? job.received : '—'} · Missing ${verified ? job.missing : '—'} · Observations ${verified ? job.observations : '—'} · Provider attempts ${verified ? job.attempts : '—'}`
      + (job.state === 'import_completed' ? ` · ${job.repeat ? 'Already imported' : 'Imported'} · ${job.newBars} new bars` : '') : '';
  }

  function lock(message = 'Collection locked. Historical viewing has separate authorization.') {
    clearTimeout(timer);
    controller?.abort(); controller = undefined;
    token = ''; snapshot = undefined; refreshed = '';
    sync.lock();
    submissionUnconfirmed = false;
    for (const field of [input('token'), ...fields]) field.value = '';
    cancelReview();
    notice(message);
    render();
  }

  type Post = 'jobs' | 'import' | 'acknowledge' | 'check-service';
  async function request(route: 'status' | 'job' | Post, body?: object, candidate?: string) {
    if (controller || !(candidate || token)) return;
    clearTimeout(timer);
    const current = new AbortController();
    controller = current;
    const deadline = setTimeout(() => current.abort(), 5_000);
    let poll = false;
    render();
    try {
      const response = await fetch(`/api/v1/collection/${route}`, { method: body ? 'POST' : 'GET',
        signal: current.signal, cache: 'no-store', credentials: 'omit', mode: 'same-origin', redirect: 'error',
        headers: { Authorization: `Bearer ${candidate ?? token}`, ...(body ? { 'Content-Type': 'application/json' } : {}) },
        ...(body ? { body: JSON.stringify(body) } : {}) });
      if (!response.ok || mediaType(response) !== 'application/json') { discard(response); throw new Rejected(response.status); }
      const next = decode(await readJson(response, 4_096));
      if (controller !== current || current.signal.aborted) return;
      if (candidate) { token = candidate; sync.unlock(next.syncConfigured, next.calendarError); }
      snapshot = next;
      submissionUnconfirmed = false;
      notice('');
      poll = next.checking || active(next.job);
      if (next.job?.state === 'import_completed' && refreshed !== next.job.id) {
        refreshed = next.job.id;
        imported();
      }
    } catch (error) {
      if (controller !== current) return;
      if (error instanceof Rejected && error.status === 401) lock('Collection authorization rejected.');
      else notice(body ? 'Action not confirmed. Refresh the job before deciding what to do. No automatic retry.'
        : 'Collection status unavailable. Unlock or refresh explicitly.');
    } finally {
      clearTimeout(deadline);
      if (controller === current) {
        controller = undefined;
        render();
        if (poll) timer = setTimeout(() => void request('job'), 750);
      }
    }
  }

  const options = { signal: lifetime };
  el('unlock-form').addEventListener('submit', event => {
    event.preventDefault();
    const candidate = input('token').value;
    input('token').value = '';
    if (!validToken(candidate)) notice('Enter exactly 64 hexadecimal characters.');
    else if (!token) void request('status', undefined, candidate);
  }, options);
  button('lock').addEventListener('click', () => lock(), options);
  button('refresh').addEventListener('click', () => void request('job'), options);
  button('probe').addEventListener('click', () => void request('check-service', { schema_version: 1 }), options);
  button('review').addEventListener('click', () => {
    if (!token || !snapshot || snapshot.job || controller) return;
    try {
      const [names, first, last, mapping] = fields.map(field => field.value);
      const symbols = names!.split(',').map(name => symbol(name.trim()));
      const [start, end, asof] = [first, last, mapping].map(calendarDate) as [string, string, string];
      if (symbols.length > 10 || new Set(symbols).size !== symbols.length || start > end
        || Date.parse(end) - Date.parse(start) >= 366 * 86_400_000
        || [start, end, asof].some(date => date < '1901-01-01' || date > '2399-12-31')) throw new Error();
      pending = { schema_version: 1, submission_id: crypto.randomUUID(), symbols, start, end, asof };
      el('summary').textContent = `${symbols.join(', ')} · ${start} through ${end} inclusive · As of ${asof} · ${profile} · ${target}. ${limits}`;
      el('confirmation').hidden = false;
      notice('');
    } catch { cancelReview(); notice('Enter 1–10 distinct valid symbols, an inclusive range of at most 366 days, and an explicit mapping date (1901–2399).'); }
  }, options);
  for (const field of fields) field.addEventListener('input', cancelReview, options);
  button('cancel').addEventListener('click', cancelReview, options);
  button('confirm').addEventListener('click', () => {
    if (!pending || controller || !token || !snapshot || snapshot.job) return;
    const item = pending;
    cancelReview();
    // Block another confirmation until a status read shows whether this was admitted.
    submissionUnconfirmed = true;
    void request('jobs', item);
  }, options);
  for (const [id, action] of [['import', 'import'], ['ack', 'acknowledge']] as const) {
    button(id).addEventListener('click', () => {
      const job = snapshot?.job;
      if (job) void request(action, { schema_version: 1, submission_id: job.id });
    }, options);
  }
  lock();
  return { lock: () => lock() };
}