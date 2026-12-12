// SPDX-License-Identifier: Apache-2.0
import { createHistoricalClient, validToken } from './api/history-client.ts';
import type { HistoricalFailure, HistoricalResult } from './api/history-client.ts';
import { sameSeries, supportsChart, utcRange } from './api/history-contracts.ts';
import type { HistoricalAvailability, SeriesIdentity, SeriesPage, SymbolPage } from './api/history-contracts.ts';
import { bindChartPanel, element } from './components/chart-panel.ts';
import { mountCollection } from './components/collection-panel.ts';
import { queryDates } from './components/query-range.ts';
import type { QueryPreset } from './components/query-range.ts';
import './styles.css';

const lifetime = new AbortController();
const { signal } = lifetime;
const client = createHistoricalClient();
const chart = bindChartPanel(signal);
const tokenInput = element('token', 'input');
const unlock = element('unlock', 'button');
const lock = element('lock', 'button');
const catalog = element('catalog', 'fieldset');
const query = element('query', 'fieldset');
const symbols = element('symbols', 'select');
const series = element('series', 'select');
const symbolsFirst = element('symbols-first', 'button');
const symbolsNext = element('symbols-next', 'button');
const seriesFirst = element('series-first', 'button');
const seriesNext = element('series-next', 'button');
const startDate = element('start', 'input');
const endDate = element('end', 'input');
const load = element('load', 'button');
const retryAvailability = element('retry-availability', 'button');
const presets = (['month', 'year', 'bounded', 'all'] as const).map(preset =>
  [preset, element(`preset-${preset}`, 'button')] as const);
const status = element('status', 'p');
const connection = element('connection', 'p');
const title = element('symbol', 'h2');
const metadata = element('metadata', 'p');
const stored = element('availability', 'p');
const extent = element('extent', 'p');

const lockedMessage = 'Locked. Enter the local history token to continue.';
const diagnostics: Record<HistoricalFailure, string> = {
  unauthorized: 'Unauthorized. Enter the local history token to unlock again.',
  unavailable: 'Local history service unavailable. Try the action again when the server is ready.',
  timeout: 'Local history request timed out. Try the action again if needed.',
  malformed: 'Malformed or unsupported historical API response.',
  duplicate_day: 'Cannot chart multiple observations on the same UTC day. No observations were discarded or combined.',
  result_limit: 'More than 1,000 observations match. Narrow the database query range and load again.',
  unsupported_series: 'Unsupported timeframe. Select a 1Day series to chart observations.',
  database_busy: 'The database is busy. Try the action again when the database is available.',
  overload: 'The local history worker queue is full. Try the action again later.',
};

let authorized = false;
let admitting = false;
let generation = 0;
let symbolPage: SymbolPage | undefined;
let seriesPage: SeriesPage | undefined;
let symbolPageNumber = 0;
let seriesPageNumber = 0;
let selected: SeriesIdentity | undefined;
let availability: HistoricalAvailability | undefined;
let manualRange = false;
const collection = import.meta.env.MODE === 'collection' ? mountCollection(() => void refreshAfterImport(), signal) : undefined;

function announce(text: string, kind: 'loading' | 'error' | 'success' | 'idle' = 'idle') {
  status.dataset.state = kind;
  status.textContent = text;
}

function authorization() {
  catalog.disabled = !authorized;
  lock.disabled = !authorized && !admitting;
  unlock.disabled = tokenInput.disabled = authorized || admitting;
  connection.dataset.connected = String(authorized);
  connection.textContent = authorized ? 'Local history API · unlocked'
    : admitting ? 'Local history API · authorizing' : 'Local history API · locked';
}

function resetOptions(control: HTMLSelectElement, placeholder: string) {
  control.replaceChildren(new Option(placeholder, '', true, true));
}

function clearObservations() {
  chart.setBars([]);
  extent.textContent = '';
}

function selectSeries(item?: SeriesIdentity) {
  selected = item;
  availability = undefined;
  manualRange = false;
  startDate.value = endDate.value = '';
  stored.textContent = '';
  retryAvailability.hidden = true;
  updateQueryControls();
  clearObservations();
  query.disabled = !item || !supportsChart(item);
  title.textContent = item?.symbol ?? 'No series selected';
  metadata.textContent = item ? description(item) : authorized ? 'Select a complete stored series.' : 'Unlock to discover stored series.';
}

function clearSeries() {
  seriesPage = undefined;
  seriesPageNumber = 0;
  resetOptions(series, 'Select a series');
  selectSeries();
  series.disabled = seriesFirst.disabled = seriesNext.disabled = true;
  element('series-page', 'span').textContent = '';
}

function locked(failure?: HistoricalFailure) {
  collection?.lock();
  ++generation;
  client.lock();
  authorized = admitting = false;
  tokenInput.value = '';
  symbolPage = undefined;
  symbolPageNumber = 0;
  resetOptions(symbols, 'Select a symbol');
  symbolsNext.disabled = true;
  element('symbols-page', 'span').textContent = '';
  clearSeries();
  authorization();
  announce(failure ? diagnostics[failure] : lockedMessage, failure ? 'error' : 'idle');
}

function complete<T>(id: number, result: HistoricalResult<T>): T | undefined {
  if (generation !== id || result.kind === 'obsolete') return;
  if (result.kind === 'success') return result.data;
  if (result.failure === 'unauthorized' || admitting) locked(result.failure);
  else {
    if (result.failure === 'unavailable' || result.failure === 'timeout') {
      connection.dataset.connected = 'false';
      connection.textContent = 'Local history API · unlocked · connection issue';
    }
    announce(diagnostics[result.failure], 'error');
  }
}

function publishSymbols(page: SymbolPage, next: boolean) {
  symbolPage = page;
  symbolPageNumber = next ? symbolPageNumber + 1 : 1;
  resetOptions(symbols, 'Select a symbol');
  for (const name of page.symbols) symbols.add(new Option(name, name));
  element('symbols-page', 'span').textContent = `Page ${symbolPageNumber} · ${page.symbols.length} symbols`;
  announce(page.symbols.length ? 'Select a symbol to discover its stored series.'
    : next ? 'No further symbols on this page.' : 'No symbols: the database contains no stored observations.');
}

function symbolButtons(loading: boolean) {
  symbols.disabled = symbolsFirst.disabled = loading;
  symbolsNext.disabled = loading || !symbolPage?.next_after;
}

async function loadSymbols(next: boolean) {
  if (!authorized) return;
  const after = next ? symbolPage?.next_after : undefined;
  if (next && !after) return;
  const id = ++generation;
  symbols.value = '';
  clearSeries();
  symbolButtons(true);
  announce('Loading symbols…', 'loading');
  const page = complete(id, await client.symbols(after ?? undefined));
  if (generation !== id) return;
  if (page) { authorization(); publishSymbols(page, next); }
  symbolButtons(false);
}

function description(item: SeriesIdentity) {
  return `${item.provider} | ${item.symbol} | ${item.feed} | ${item.adjustment} | ${item.timeframe} | ${item.currency} | Asof ${item.asof}`;
}

function seriesButtons(loading: boolean) {
  series.disabled = loading || !seriesPage?.series.length;
  seriesFirst.disabled = loading || !symbols.value;
  seriesNext.disabled = loading || !seriesPage?.next_after;
}

async function loadSeries(next: boolean) {
  const name = symbols.value;
  if (!authorized || !name) return;
  const after = next ? seriesPage?.next_after : undefined;
  if (next && !after) return;
  const id = ++generation;
  series.value = '';
  selectSeries();
  seriesButtons(true);
  announce('Loading series…', 'loading');
  const page = complete(id, await client.series(name, after ?? undefined));
  if (generation !== id) return;
  if (page) {
    authorization();
    seriesPage = page;
    seriesPageNumber = next ? seriesPageNumber + 1 : 1;
    resetOptions(series, 'Select a series');
    page.series.forEach((item, index) => series.add(new Option(description(item)
      + (supportsChart(item) ? '' : ' (unsupported timeframe)'), String(index))));
    element('series-page', 'span').textContent = `Page ${seriesPageNumber} · ${page.series.length} series`;
    announce(page.series.length ? 'Select a complete stored series.' : 'No stored series returned on this page.');
  }
  seriesButtons(false);
}

async function refreshAfterImport() {
  if (!authorized) return;
  const id = ++generation;
  const name = symbols.value;
  const key = selected;
  symbolButtons(true);
  seriesButtons(true);
  const names = complete(id, await client.symbols());
  if (generation !== id) return;
  if (!names) { symbolButtons(false); seriesButtons(false); return; }
  publishSymbols(names, false);
  if (name) {
    // A retained selection can be beyond the refreshed first page.
    if (!names.symbols.includes(name)) symbols.add(new Option(`${name} (selected)`, name));
    symbols.value = name;
    const page = complete(id, await client.series(name));
    if (generation !== id) return;
    if (page) {
      const choices = [...page.series];
      if (key && !choices.some(item => sameSeries(item, key))) choices.push(key);
      seriesPage = { ...page, series: choices };
      seriesPageNumber = 1;
      resetOptions(series, 'Select a series');
      choices.forEach((item, index) => series.add(new Option(description(item)
        + (supportsChart(item) ? '' : ' (unsupported timeframe)'), String(index))));
      element('series-page', 'span').textContent = `Page 1 · ${page.series.length} series`;
      if (key) series.value = String(choices.findIndex(item => sameSeries(item, key)));
    }
  }
  symbolButtons(false);
  seriesButtons(false);
  if (key) { manualRange = false; await loadAvailability(); }
}

function updateQueryControls() {
  load.disabled = !startDate.value || !endDate.value || availability?.observation_count === '0';
  for (const [preset, control] of presets) control.disabled = !availability || !queryDates(availability, preset);
}

function populateDates(preset: QueryPreset) {
  const dates = availability && queryDates(availability, preset);
  if (!dates) return false;
  startDate.value = dates.start;
  endDate.value = dates.end;
  updateQueryControls();
  return true;
}

async function loadAvailability() {
  if (!authorized || !selected || !supportsChart(selected)) return;
  const id = ++generation;
  clearObservations();
  retryAvailability.hidden = true;
  announce('Checking stored availability…', 'loading');
  const info = complete(id, await client.availability(selected));
  if (generation !== id) return;
  if (!info) { retryAvailability.hidden = false; return; }
  authorization();
  availability = info;
  updateQueryControls();
  if (info.observation_count === '0') {
    stored.textContent = 'Stored availability: 0 observations.';
    announce('This series contains no stored observations.');
    return;
  }
  stored.textContent = `Stored availability: ${info.observation_count} observations · ${info.first_timestamp} — ${info.last_timestamp}`;
  if (!info.suggested_range) {
    announce('No bounded range of whole UTC dates ending on the latest stored day fits the limit. Choose dates manually.');
  } else if (!manualRange && populateDates('bounded')) {
    await loadBars();
  } else {
    announce('Stored availability loaded. Load historical data to apply your query dates.');
  }
}

async function loadBars() {
  if (!authorized || !selected || !supportsChart(selected) || load.disabled) return;
  const id = ++generation;
  client.cancel();
  clearObservations();
  let range;
  try { range = utcRange(startDate.value, endDate.value); }
  catch {
    announce('Enter valid Start and End dates, with Start not after End.', 'error');
    return;
  }
  announce('Loading historical observations…', 'loading');
  const data = complete(id, await client.bars({ series: selected, ...range }));
  if (!data) return;
  authorization();
  const first = data.bars[0];
  const last = data.bars.at(-1);
  if (!first || !last) {
    announce('No observations in the selected range. Other dates may contain observations.');
    return;
  }
  chart.setBars(data.bars);
  extent.textContent = `Loaded UTC extent: ${first.timestamp} — ${last.timestamp}`;
  announce(`${data.bars.length} historical observations loaded`, 'success');
}

element('unlock-form', 'form').addEventListener('submit', async event => {
  event.preventDefault();
  if (authorized || admitting) return;
  if (!validToken(tokenInput.value)) {
    announce('Enter exactly 64 hexadecimal characters. Case matters.', 'error');
    return;
  }
  const id = ++generation;
  admitting = true;
  authorization();
  announce('Authorizing and loading symbols…', 'loading');
  const pending = client.unlock(tokenInput.value);
  tokenInput.value = '';
  const page = complete(id, await pending);
  if (!page) return;
  admitting = false;
  authorized = true;
  authorization();
  publishSymbols(page, false);
  symbolButtons(false);
  lock.focus();
}, { signal });

lock.addEventListener('click', () => { locked(); tokenInput.focus(); }, { signal });
symbolsFirst.addEventListener('click', () => void loadSymbols(false), { signal });
symbolsNext.addEventListener('click', () => void loadSymbols(true), { signal });
seriesFirst.addEventListener('click', () => void loadSeries(false), { signal });
seriesNext.addEventListener('click', () => void loadSeries(true), { signal });
symbols.addEventListener('change', () => {
  ++generation;
  client.cancel();
  clearSeries();
  if (symbols.value) void loadSeries(false);
  else announce('Select a symbol to discover its stored series.');
}, { signal });
series.addEventListener('change', () => {
  ++generation;
  client.cancel();
  selectSeries(series.value === '' ? undefined : seriesPage?.series[Number(series.value)]);
  if (!selected) announce('Select a complete stored series.');
  else if (!supportsChart(selected)) announce(diagnostics.unsupported_series, 'error');
  else void loadAvailability();
}, { signal });
function rangeEdited() {
  if (query.disabled) return;
  ++generation;
  client.cancel();
  manualRange = true;
  if (!availability) retryAvailability.hidden = false;
  updateQueryControls();
  clearObservations();
  announce('Query range changed. Load historical data to apply it.');
}
for (const date of [startDate, endDate]) date.addEventListener('input', rangeEdited, { signal });
for (const [preset, control] of presets) control.addEventListener('click', () => {
  if (populateDates(preset)) rangeEdited();
}, { signal });
retryAvailability.addEventListener('click', () => void loadAvailability(), { signal });
load.addEventListener('click', () => void loadBars(), { signal });
window.addEventListener('pagehide', event => {
  locked();
  if (!event.persisted) { lifetime.abort(); chart.dispose(); }
}, { signal });
window.addEventListener('pageshow', event => { if (event.persisted) locked(); }, { signal });
locked();