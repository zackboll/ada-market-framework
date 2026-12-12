// SPDX-License-Identifier: Apache-2.0
import { discard, mediaType, readJson } from '../api/client.ts';
import { calendarDate, record } from '../api/contracts.ts';
import { symbol } from '../api/history-contracts.ts';

const labels: Record<string, string> = {
  planning_queued: 'Planning queued', building: 'Calculating coverage offline', review: 'Review synchronization plan',
  batch_queued: 'Batch accepted', rechecking: 'Checking stored labels', fetching: 'Collecting approved window',
  exporting: 'Verifying normalized export', writing: 'Importing atomically', retry_queued: 'Import retry accepted',
  more_batches: 'Batch settled — review next batch', completed: 'Synchronization complete',
  unresolved_gaps: 'Completed with unresolved gaps', operator_stopped: 'Stopped at operation boundary',
  budget_exhausted: 'Execution budget exhausted', service_rejected: 'Service rejected collection — no automatic retry',
  export_required: 'Administrator export authorization required', import_error: 'Import failed — completed run retained',
  outcome_unknown: 'Collection outcome unknown — reconcile before retiring',
  coverage_unknown: 'Coverage unknown — replan after resolving the database issue', planning_failed: 'Offline planning failed',
};
const diagnostics: Record<string, string> = {
  busy: 'Service busy. Wait for the current service job to settle before planning more collection.',
  rate_limited: 'Service rate limit reached. Wait for the administrator policy to allow new work.',
  database_busy: 'Database busy. Release the other transaction before retrying or replanning.',
  invalid_export: 'Export did not match the approved window or integrity checks. Investigate before retrying.',
  observation_conflict: 'Stored values differ from the export. No changes from this dataset were committed.',
  planning_limit: 'The plan exceeds a workload bound. Retire it and choose a smaller scope.',
};
const pageSize = 16;
const validID = (s: string) => /^[A-Za-z0-9_-]{1,64}$/.test(s);
const text = (s: unknown, max = 128): string => { if (typeof s !== 'string' || s.length > max) throw new Error(); return s; };
const nat = (n: unknown, max = Number.MAX_SAFE_INTEGER): number => {
  if (typeof n !== 'number' || !Number.isSafeInteger(n) || n < 0 || n > max) throw new Error(); return n;
};
const flag = (v: unknown): boolean => { if (typeof v !== 'boolean') throw new Error(); return v; };
function list<T>(value: unknown, max: number, decode: (item: unknown) => T): T[] {
  if (!Array.isArray(value) || value.length > max) throw new Error();
  return value.map(decode);
}
function counts(value: unknown) {
  const c = record(value);
  return [nat(c.expected), nat(c.existing), nat(c.missing), nat(c.deferred), nat(c.windows, 1_000),
    c.coverage_percent === null ? '—' : `${nat(c.coverage_percent, 100)}%`];
}
function decodePlan(value: unknown) {
  const p = record(value);
  const id = text(p.submission_id, 64), state = text(p.state);
  if (!validID(id) || !Object.hasOwn(labels, state)) throw new Error();
  return { id, state, operation: nat(p.operation), category: text(p.category), active: flag(p.active),
    stop: flag(p.stop_requested), canImport: flag(p.can_import), snapshot: text(p.snapshot_utc, 20),
    scope: `${list(p.symbols, 10, symbol).join(', ')} · ${calendarDate(p.start)} to ${calendarDate(p.end)} · Asof ${calendarDate(p.asof)}`,
    totals: counts(p.totals), totalWindows: nat(record(p.totals).windows, 1_000),
    bySymbol: list(p.by_symbol, 10, v => [symbol(record(v).symbol), ...counts(v)]),
    first: nat(p.batch_first, 1_000), last: nat(p.batch_last, 1_000), current: nat(p.current_window, 1_001),
    attemptLimit: nat(p.batch_attempt_limit, 640), elapsed: nat(p.elapsed_ms), attempts: nat(p.attempts),
    batchAttempts: nat(p.batch_attempts, 640), added: nat(p.new_bars), completed: nat(p.completed, 1_000),
    skipped: nat(p.skipped, 1_000), remaining: p.remaining_gaps === null ? null : nat(p.remaining_gaps, 40_960) };
}
function decodeStatus(value: unknown) {
  const s = record(value);
  if (s.schema_version !== 1 || s.destination !== 'Development database') throw new Error();
  const c = s.calendar === null ? null : record(s.calendar);
  return { calendar: c && `${text(c.id, 64)} · ${text(c.timezone, 64)} · ${calendarDate(c.from_date)} to ${calendarDate(c.through_date)} · SHA-256 ${text(c.sha256, 64)}`,
    calendarError: flag(s.calendar_error), profile: text(s.profile), destination: s.destination,
    limits: `${nat(s.max_sessions)} calendar sessions, ${nat(s.max_symbols)} symbols, ${nat(s.max_windows)} planned windows; ${nat(s.max_batch_windows)} windows per confirmed batch. Each window: one symbol, ≤${nat(s.max_days)} inclusive days, ≤${nat(s.max_bars)} bars, ≤${nat(s.max_attempts)} provider attempts, ${nat(s.collection_seconds)} s service deadline.`,
    seconds: nat(s.batch_seconds, 3_600), plan: s.plan === null ? null : decodePlan(s.plan) };
}
function decodePage(value: unknown, id: string, offset: number, total: number) {
  const p = record(value);
  if (p.schema_version !== 1 || p.submission_id !== id || p.offset !== offset || p.total !== total) throw new Error();
  return list(p.windows, pageSize, v => {
    const w = record(v);
    return { index: nat(w.index, 1_000), symbol: symbol(w.symbol), start: calendarDate(w.start), end: calendarDate(w.end), expected: nat(w.expected, 3_000) };
  });
}

export function mountSynchronization(anchor: HTMLElement, token: () => string, imported: () => void,
  unauthorized: () => void, lifetime: AbortSignal) {
  const panel = document.createElement('section');
  panel.className = 'history-controls terminal collection-panel';
  panel.setAttribute('aria-labelledby', 'sync-title');
  panel.innerHTML = `
    <h2 id="sync-title">Historical synchronization</h2>
    <p id="sync-calendar" class="control-note"></p>
    <fieldset id="sync-fields" disabled><legend>Offline coverage plan</legend>
      <div class="query-controls">
        <label>Symbols <input id="sync-symbols" maxlength="329" placeholder="Comma-separated symbols" autocomplete="off" spellcheck="false"></label>
        <label>Start <input id="sync-start" type="date"></label><label>End <input id="sync-end" type="date"></label>
        <label>Asof mapping date <input id="sync-asof" type="date"></label>
        <button id="sync-plan" type="button">Build synchronization plan</button>
      </div>
    </fieldset>
    <p id="sync-limits" class="control-note"></p>
    <p id="sync-state" aria-live="polite"></p><p id="sync-scope"></p>
    <table id="sync-coverage" hidden><caption>Coverage at planning time</caption><thead>
      <tr><th scope="col">Symbol</th><th scope="col">Expected</th><th scope="col">Existing</th><th scope="col">Missing</th>
      <th scope="col">Deferred</th><th scope="col">Windows</th><th scope="col">Coverage</th></tr></thead><tbody></tbody></table>
    <p id="sync-progress" class="control-note"></p>
    <div id="sync-review" hidden>
      <p id="sync-batch"></p><ol id="sync-windows"></ol>
      <div class="page-controls">
        <button id="sync-first" type="button">First planned page</button><button id="sync-prev" type="button">Previous windows</button>
        <button id="sync-next" type="button">Next windows</button><button id="sync-batch-page" type="button">Show next batch</button>
      </div>
    </div>
    <div class="page-controls">
      <button id="sync-refresh" type="button">Refresh synchronization</button>
      <button id="sync-execute" type="button" hidden>Confirm collection and import batch</button>
      <button id="sync-stop" type="button" hidden>Stop after current operation</button>
      <button id="sync-retry" type="button" hidden>Retry import only</button>
      <button id="sync-ack" type="button" hidden>Retire plan / edit scope</button>
    </div>
    <p id="sync-notice" role="status"></p>`;
  anchor.after(panel);
  const el = <T extends HTMLElement>(id: string) => panel.querySelector<T>(`#sync-${id}`)!;
  const input = (id: string) => el<HTMLInputElement>(id);
  const button = (id: string) => el<HTMLButtonElement>(id);
  const notice = (message: string) => { el('notice').textContent = message; };
  let status: ReturnType<typeof decodeStatus> | undefined;
  let windows: ReturnType<typeof decodePage> = [], seen = new Set<number>();
  let offset = 0, review = '', refreshed = '', uncertain = false;
  let configured = false, calendarError = false;
  let current: AbortController | undefined, timer: ReturnType<typeof setTimeout> | undefined;
  const editable = ['symbols', 'start', 'end', 'asof'];
  const reviewable = () => ['review', 'more_batches'].includes(status?.plan?.state ?? '');

  function render() {
    const p = status?.plan, reviewing = reviewable();
    el('calendar').textContent = status?.calendar ?? (calendarError ? 'Startup calendar rejected; synchronization unavailable.'
      : configured ? 'Calendar status not loaded.' : token() ? 'No startup calendar configured.'
        : 'Unlock collection to view calendar and synchronization status.');
    el<HTMLFieldSetElement>('fields').disabled = !status?.calendar || !!current || !!p || uncertain;
    el('limits').textContent = status?.calendar ? `${status.destination} · ${status.profile}. ${status.limits}` : '';
    el('state').textContent = p ? labels[p.state] + (p.active && p.stop ? ' · stop requested' : '') +
      (p.active && p.current ? ` · window #${p.current}` : '') +
      (p.category ? ` · ${Object.hasOwn(diagnostics, p.category) ? diagnostics[p.category] : p.category}` : '') : '';
    el('scope').textContent = p ? `${p.scope} · eligibility ${p.snapshot.trim() || 'pending'}` : '';
    const table = el('coverage');
    table.hidden = !p?.bySymbol.length;
    table.querySelector('tbody')!.replaceChildren(...(p?.bySymbol.length ? [['All symbols', ...p.totals], ...p.bySymbol] : []).map(row => {
      const tr = document.createElement('tr');
      tr.replaceChildren(...row.map((value, i) => {
        const cell = document.createElement(i ? 'td' : 'th');
        if (!i) cell.setAttribute('scope', 'row');
        cell.textContent = String(value); return cell;
      })); return tr;
    }));
    el('progress').textContent = p ? `${p.completed} completed · ${p.skipped} skipped · ${p.totalWindows - p.completed - p.skipped} unprocessed windows · ${p.added} new bars · ${p.attempts} known attempts (${p.batchAttempts} in last/current batch) · ${(p.elapsed / 1000).toFixed(1)} s · ${p.remaining ?? 'Unknown'} remaining eligible gaps` : '';
    el('review').hidden = !p?.totalWindows;
    el('batch').textContent = p?.first ? `${reviewing ? 'Next reviewed batch' : 'Confirmed batch'}: windows ${p.first}–${p.last}. Up to ${p.attemptLimit} provider attempts and ${status?.seconds} seconds to admit work. Confirmation authorizes multiple collection requests and normalized imports; administrator export permission remains required. Locking or leaving does not stop the batch.` : '';
    el('windows').replaceChildren(...windows.map(w => {
      const li = document.createElement('li');
      li.textContent = `#${w.index} ${w.symbol} · ${w.start} to ${w.end} · ${w.expected} labels${p && w.index >= p.first && w.index <= p.last ? ' · in batch' : ''}`;
      return li;
    }));
    button('refresh').disabled = !token() || !configured || !!current;
    button('prev').disabled = !!current || offset === 0;
    button('first').disabled = button('prev').disabled;
    button('next').disabled = !!current || !p || offset + pageSize >= p.totalWindows;
    button('batch-page').disabled = !!current || !p?.first;
    button('execute').hidden = !reviewing;
    button('execute').disabled = !!current || uncertain || !p || seen.size !== p.last - p.first + 1;
    button('stop').hidden = !p?.active || p.operation === 0;
    button('stop').disabled = !!current || !!p?.stop || uncertain;
    button('retry').hidden = !p?.canImport || p.active;
    button('retry').disabled = !!current || uncertain;
    button('ack').hidden = !p || p.active;
    button('ack').disabled = !!current || uncertain;
    button('ack').textContent = p?.state === 'outcome_unknown' ? 'Acknowledge reconciled outcome and retire' : 'Retire plan / edit scope';
  }

  async function request(route: string, body?: object, page?: number) {
    if (!token() || current || lifetime.aborted) return;
    clearTimeout(timer);
    const controller = new AbortController(); current = controller;
    const deadline = setTimeout(() => controller.abort(), 5_000);
    const p = status?.plan;
    let poll = false, firstPage: number | undefined;
    render();
    try {
      const response = await fetch(`/api/v1/sync/${route}`, { method: body ? 'POST' : 'GET', cache: 'no-store',
        mode: 'same-origin', credentials: 'omit', redirect: 'error', signal: controller.signal,
        headers: { Authorization: `Bearer ${token()}`, ...(body ? { 'Content-Type': 'application/json' } : {}) },
        ...(body ? { body: JSON.stringify(body) } : {}) });
      if (response.status === 401 && controller === current && !controller.signal.aborted) {
        discard(response); unauthorized(); return;
      }
      if (!response.ok || mediaType(response) !== 'application/json') {
        discard(response); throw new Error(response.status === 409 ? 'State changed or another job is retained.'
          : response.status === 400 ? 'Invalid request or dates outside calendar coverage.' : 'Synchronization request unavailable.');
      }
      const value = await readJson(response, 4_096);
      if (controller !== current || controller.signal.aborted) return;
      if (page !== undefined && p) {
        windows = decodePage(value, p.id, page, p.totalWindows); offset = page;
        for (const w of windows) if (w.index >= p.first && w.index <= p.last) seen.add(w.index);
      } else {
        status = decodeStatus(value); uncertain = false;
        const next = status.plan;
        const key = next ? `${next.id}/${next.operation}/${next.first}/${reviewable()}` : '';
        if (key !== review) {
          review = key; seen = new Set();
          if (p?.id !== next?.id || reviewable()) { windows = []; offset = 0; }
          if (next?.totalWindows && !windows.length) firstPage = Math.floor((Math.max(1, next.first) - 1) / pageSize) * pageSize;
        }
        poll = !!next?.active;
        if (next && !next.active && next.added && `${next.id}/${next.added}` !== refreshed) {
          refreshed = `${next.id}/${next.added}`; imported();
        }
      }
      notice('');
    } catch (error) {
      if (controller !== current) return;
      uncertain ||= !!body;
      notice(`${error instanceof Error ? error.message : 'Request failed.'} Refresh status before deciding what to do. No automatic retry.`);
    } finally {
      clearTimeout(deadline);
      if (controller === current) {
        current = undefined; render();
        if (poll || (page !== undefined && status?.plan?.active)) timer = setTimeout(() => void request('status'), 750);
        else if (firstPage !== undefined) showPage(firstPage);
      }
    }
  }
  function showPage(n: number) {
    const p = status?.plan;
    if (p && n >= 0 && n < p.totalWindows) void request(`windows?id=${p.id}&offset=${n}`, undefined, n);
  }
  const on = (id: string, handler: () => void) => button(id).addEventListener('click', handler, { signal: lifetime });
  on('plan', () => {
    try {
      const symbols = input('symbols').value.split(',').map(s => symbol(s.trim()));
      const [start, end, asof] = ['start', 'end', 'asof'].map(id => calendarDate(input(id).value)) as [string, string, string];
      if (symbols.length > 10 || new Set(symbols).size !== symbols.length || start > end) throw new Error();
      void request('plan', { schema_version: 1, submission_id: crypto.randomUUID(), symbols, start, end, asof });
    } catch { notice('Enter up to ten distinct symbols, inclusive dates and an explicit mapping date.'); }
  });
  on('refresh', () => void request('status'));
  on('first', () => showPage(0)); on('prev', () => showPage(offset - pageSize)); on('next', () => showPage(offset + pageSize));
  on('batch-page', () => showPage(Math.floor(((status?.plan?.first ?? 1) - 1) / pageSize) * pageSize));
  for (const [id, route, next] of [['execute', 'execute', true], ['stop', 'stop', false],
    ['retry', 'retry-import', true], ['ack', 'acknowledge', false]] as const) on(id, () => {
    const p = status?.plan;
      if (p) void request(route, { schema_version: 1, submission_id: p.id, operation: p.operation + Number(next),
        ...(id === 'execute' ? { batch_first: p.first, batch_last: p.last } : {}) });
  });
  function lock() {
    clearTimeout(timer); current?.abort(); current = undefined; status = undefined;
    windows = []; offset = 0; seen.clear(); review = refreshed = ''; uncertain = false;
    configured = calendarError = false;
    for (const id of editable) input(id).value = '';
    notice(''); render();
  }
  lifetime.addEventListener('abort', lock, { once: true });
  lock();
  return { lock, unlock: (enabled: boolean, invalid: boolean) => {
    configured = enabled; calendarError = invalid;
    if (enabled) void request('status'); else render();
  } };
}