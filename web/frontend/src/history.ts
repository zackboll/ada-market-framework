// SPDX-License-Identifier: Apache-2.0
import { createHistoricalClient, validToken } from './api/history-client.ts';
import type { HistoricalFailure, HistoricalResult } from './api/history-client.ts';
import { sameSeries, supportsChart, utcRange } from './api/history-contracts.ts';
import type { HistoricalAvailability, SeriesIdentity, SeriesPage, SymbolPage, TimestampRange } from './api/history-contracts.ts';
import { intervalEnd, supportsMinutes } from './api/minute-contracts.ts';
import type { MinuteAnchor, MinuteAvailability } from './api/minute-contracts.ts';
import { describeJumps, minuteInput, minuteRange, timeJumps } from './components/minutes.ts';
import { bindChartPanel, element } from './components/chart-panel.ts';
import { bindStudyPanel } from './components/study-panel.ts';
import type { Analysis } from './api/analysis.ts';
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
const minuteQuery = element('minute-query', 'fieldset');
const minuteStart = element('minute-start', 'input');
const minuteEnd = element('minute-end', 'input');
const minuteLoad = element('minute-load', 'button');
const minutePrevious = element('minute-previous', 'button');
const minuteNext = element('minute-next', 'button');
const minuteLatest = element('minute-latest', 'button');
const jumps = element('jumps', 'p');
const retryAvailability = element('retry-availability', 'button');
const presets = (['month', 'year', 'bounded', 'all'] as const).map(preset =>
  [preset, element(`preset-${preset}`, 'button')] as const);
const status = element('status', 'p');
const connection = element('connection', 'p');
const title = element('symbol', 'h2');
const metadata = element('metadata', 'p');
const stored = element('availability', 'p');
const extent = element('extent', 'p');
const calculation = element('calculation', 'p');
const studies = bindStudyPanel(error => {
  if (query.disabled) return;
  beginHistoryAction();
  if (!availability) retryAvailability.hidden = false;
  clearObservations();
  announce(error ?? 'Edit the indicator list, then choose Apply indicators. Load uses the last applied settings.', error ? 'error' : 'idle');
}, () => {
  if (load.disabled) {
    beginHistoryAction();
    if (!availability) retryAvailability.hidden = false;
    announce('Settings applied. Choose query dates and load historical data.');
  }
  else void loadBars();
}, signal);

const lockedMessage = 'Locked. Enter the local history token to continue.';
const diagnostics: Record<HistoricalFailure, string> = {
  unauthorized: 'Unauthorized. Enter the local history token to unlock again.',
  unavailable: 'Local history service unavailable. Try the action again when the server is ready.',
  timeout: 'Local history request timed out. Try the action again if needed.',
  malformed: 'Malformed or unsupported historical API response.',
  duplicate_day: 'Cannot chart multiple observations on the same UTC day. No observations were discarded or combined.',
  result_limit: 'More than 1,000 observations match. Narrow the database query range and load again.',
  history_limit: 'Calculation exceeds 16,384 observations. Select a later Calculate from date and apply indicators.',
  numerical_error: 'Indicator calculation failed. No partial results were loaded.',
  unsupported_series: 'Unsupported timeframe. Select a 1Day series to chart observations.',
  minute_disabled: 'One-minute history is not enabled by the operator of this server. No minute data is shown.'
    + ' Daily series remain available. If it is enabled again, choose First symbol page.',
  database_busy: 'The database is busy. Try the action again when the database is available.',
  overload: 'The local history worker queue is full. Try the action again later.',
};

let authorized = false;
let admitting = false;
let generation = 0;
let catalogOwner: { id: number; scope: 'catalog' | 'series' } | undefined;
let symbolPage: SymbolPage | undefined;
let seriesPage: SeriesPage | undefined;
let symbolPageNumber = 0;
let seriesPageNumber = 0;
let selected: SeriesIdentity | undefined;
let availability: HistoricalAvailability | undefined;
let manualRange = false;
let minuteStored: MinuteAvailability | undefined;
// Range of the window on display; preceding and following windows continue
// from it. It changes only together with the query inputs, chart, inspector
// and extent, when a replacement has loaded or the window is discarded. While
// a replacement loads, repeated clicks neither skip a window nor disable the
// focused button, and a failed or superseded one leaves nothing to undo.
let minuteApplied: TimestampRange | undefined;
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
  calculation.textContent = '';
  extent.textContent = '';
  jumps.textContent = '';
}

function chartsMinutes(item: SeriesIdentity) { return client.minuteHistory() && supportsMinutes(item); }

const unsupportedNote = ' (unsupported timeframe)';

function selectSeries(item?: SeriesIdentity) {
  selected = item;
  availability = undefined;
  manualRange = false;
  startDate.value = endDate.value = minuteStart.value = minuteEnd.value = '';
  minuteStored = minuteApplied = undefined;
  stored.textContent = '';
  retryAvailability.hidden = true;
  updateQueryControls();
  clearObservations();
  query.disabled = !item || !supportsChart(item);
  minuteQuery.disabled = minuteQuery.hidden = !item || !chartsMinutes(item);
  query.hidden = !minuteQuery.hidden;
  title.textContent = item?.symbol ?? 'No series selected';
  metadata.textContent = item ? description(item) : authorized ? 'Select a complete stored series.' : 'Unlock to discover stored series.';
}

function clearSeries() {
  seriesPage = undefined;
  seriesPageNumber = 0;
  resetOptions(series, 'Select a series');
  selectSeries();
  element('series-page', 'span').textContent = '';
}

function locked(failure?: HistoricalFailure) {
  studies.reset();
  collection?.lock();
  client.lock();
  authorized = admitting = false;
  tokenInput.value = '';
  symbolPage = undefined;
  symbolPageNumber = 0;
  resetOptions(symbols, 'Select a symbol');
  element('symbols-page', 'span').textContent = '';
  clearSeries();
  beginHistoryAction();
  authorization();
  announce(failure ? diagnostics[failure] : lockedMessage, failure ? 'error' : 'idle');
}

// The server stopped offering minute history, and the client has dropped the
// capability. The token, catalog pages and daily series stay usable; only a new
// symbol page can offer minutes again.
function withdrawMinutes() {
  const focused = minuteQuery.contains(document.activeElement);
  for (const option of series.options) {
    const item = option.value === '' ? undefined : seriesPage?.series[Number(option.value)];
    if (item && supportsMinutes(item)) option.text += unsupportedNote;
  }
  selectSeries(selected);
  beginHistoryAction();
  if (focused) series.focus(); // Its control is hidden now.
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
    if (result.failure === 'minute_disabled') withdrawMinutes();
    announce(diagnostics[result.failure] + (minuteApplied ? ' The last loaded window is still shown.' : ''), 'error');
  }
}

function publishSymbols(page: SymbolPage, next: boolean, retained = '') {
  symbolPage = page;
  symbolPageNumber = next ? symbolPageNumber + 1 : 1;
  resetOptions(symbols, 'Select a symbol');
  for (const name of page.symbols) symbols.add(new Option(name, name));
  if (retained && !page.symbols.includes(retained)) symbols.add(new Option(`${retained} (retained selection)`, retained));
  symbols.value = retained;
  element('symbols-page', 'span').textContent = `Page ${symbolPageNumber} · ${page.symbols.length} symbols`;
  announce(page.symbols.length ? 'Select a symbol to discover its stored series.'
    : next ? 'No further symbols on this page.' : 'No symbols: the database contains no stored observations.');
}

function renderCatalogControls() {
  const symbolsBusy = !authorized || catalogOwner?.scope === 'catalog';
  const seriesBusy = !authorized || catalogOwner !== undefined;
  symbols.disabled = symbolsFirst.disabled = symbolsBusy;
  symbolsNext.disabled = symbolsBusy || !symbolPage?.next_after;
  series.disabled = seriesBusy || !seriesPage?.series.length;
  seriesFirst.disabled = seriesBusy || !symbols.value;
  seriesNext.disabled = seriesBusy || !seriesPage?.next_after;
}

// Freshness and control ownership share an ID but have distinct lifetimes.
// A new action immediately relinquishes the old owner, even without a fetch.
function beginHistoryAction(scope?: 'catalog' | 'series') {
  const id = ++generation;
  client.cancel();
  catalogOwner = scope ? { id, scope } : undefined;
  renderCatalogControls();
  return id;
}

function endCatalogAction(id: number) {
  if (catalogOwner?.id !== id) return;
  catalogOwner = undefined;
  renderCatalogControls();
}

async function loadSymbols(next: boolean) {
  if (!authorized) return;
  const after = next ? symbolPage?.next_after : undefined;
  if (next && !after) return;
  symbols.value = '';
  clearSeries();
  const id = beginHistoryAction('catalog');
  announce('Loading symbols…', 'loading');
  try {
    const page = complete(id, await client.symbols(after ?? undefined));
    if (page) { authorization(); publishSymbols(page, next); }
  } finally { endCatalogAction(id); }
}

function description(item: SeriesIdentity) {
  return `${item.provider} | ${item.symbol} | ${item.feed} | ${item.adjustment} | ${item.timeframe} | ${item.currency} | Asof ${item.asof}`;
}

function publishSeries(page: SeriesPage, next: boolean, retained?: SeriesIdentity) {
  const retainedIndex = retained ? page.series.findIndex(item => sameSeries(item, retained)) : -1;
  const extra = retained !== undefined && retainedIndex < 0;
  const choices = extra ? [...page.series, retained] : page.series;
  seriesPage = { ...page, series: choices };
  seriesPageNumber = next ? seriesPageNumber + 1 : 1;
  resetOptions(series, 'Select a series');
  choices.forEach((item, index) => series.add(new Option(description(item)
    + (supportsChart(item) || chartsMinutes(item) ? '' : unsupportedNote)
    + (extra && index === page.series.length ? ' (retained selection)' : ''), String(index))));
  if (retained) series.value = String(extra ? page.series.length : retainedIndex);
  element('series-page', 'span').textContent = `Page ${seriesPageNumber} · ${page.series.length} series`;
  announce(page.series.length ? 'Select a complete stored series.' : 'No stored series returned on this page.');
}

async function loadSeries(next: boolean) {
  const name = symbols.value;
  if (!authorized || !name) return;
  const after = next ? seriesPage?.next_after : undefined;
  if (next && !after) return;
  series.value = '';
  selectSeries();
  const id = beginHistoryAction('series');
  announce('Loading series…', 'loading');
  try {
    const page = complete(id, await client.series(name, after ?? undefined));
    if (page) { authorization(); publishSeries(page, next); }
  } finally { endCatalogAction(id); }
}

async function refreshAfterImport() {
  if (!authorized) return;
  const id = beginHistoryAction('catalog');
  const name = symbols.value;
  const key = selected;
  announce('Refreshing stored catalogs after import…', 'loading');
  try {
    const names = complete(id, await client.symbols());
    if (!names) return;
    if (name) {
      const page = complete(id, await client.series(name));
      if (!page) return;
      // Do not publish a partial refresh or replace the selected full identity.
      publishSymbols(names, false, name);
      publishSeries(page, false, key);
    } else {
      publishSymbols(names, false);
    }
    authorization();
  } finally { endCatalogAction(id); }
  if (key) await loadAvailability(true);
}

function updateQueryControls() {
  load.disabled = !startDate.value || !endDate.value || availability?.observation_count === '0';
  for (const [preset, control] of presets) control.disabled = !availability || !queryDates(availability, preset);
  minuteLoad.disabled = !minuteStart.value || !minuteEnd.value || minuteStored?.observation_count === '0';
  minutePrevious.disabled = minuteNext.disabled = !minuteApplied;
  minuteLatest.disabled = !minuteStored || minuteStored.observation_count === '0';
}

function populateDates(preset: QueryPreset) {
  const dates = availability && queryDates(availability, preset);
  if (!dates) return false;
  startDate.value = dates.start;
  endDate.value = dates.end;
  updateQueryControls();
  return true;
}

async function loadAvailability(afterImport = false) {
  if (!authorized || !selected || !supportsChart(selected)) return;
  const id = beginHistoryAction();
  if (!afterImport || !manualRange) clearObservations();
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
  const id = beginHistoryAction();
  clearObservations();
  let range;
  try { range = utcRange(startDate.value, endDate.value); }
  catch {
    announce('Enter valid Start and End dates, with Start not after End.', 'error');
    return;
  }
  announce('Loading historical observations…', 'loading');
  const settings = studies.settings();
  if (settings.from > range.start.slice(0, 10)) {
    announce('Calculate from must not follow the database Start date. Edit and apply indicators.', 'error');
    return;
  }
  const request = { series: selected, ...range };
  const analysis: Analysis | undefined = settings.configs.length
    ? complete(id, await client.analysis({ ...request, ...settings })) : undefined;
  const data = settings.configs.length ? analysis : complete(id, await client.bars(request));
  if (!data) return;
  authorization();
  if (analysis) {
    const { full, first, preceding, processed } = analysis.calculation;
    calculation.textContent = `Calculation: ${full ? 'full stored prefix' : 'explicit start ' + settings.from} · first ${first ?? 'none'} · ${preceding} preceding · ${processed} processed`;
  }
  const first = data.bars[0];
  const last = data.bars.at(-1);
  if (!first || !last) {
    announce('No observations in the selected range. Other dates may contain observations.');
    return;
  }
  chart.setBars(data.bars, description(data.series), analysis?.indicators, studies.hidden);
  extent.textContent = `Loaded UTC extent: ${first.timestamp} — ${last.timestamp}`;
  announce(`${data.bars.length} historical observations loaded`, 'success');
}

// Describes the series and finds the window next to an anchor or the latest
// one, then loads it. Without a target, a range edited by hand takes precedence
// over the latest window.
async function loadMinuteWindow(target?: MinuteAnchor | 'latest') {
  if (!authorized || !selected || !chartsMinutes(selected)) return;
  const anchor = target === 'latest' ? undefined : target;
  const id = beginHistoryAction();
  retryAvailability.hidden = true;
  announce(anchor ? 'Finding the adjacent window…' : 'Checking stored availability…', 'loading');
  const info = complete(id, await client.minuteAvailability(selected, anchor));
  if (generation !== id) return;
  if (!info) { retryAvailability.hidden = minuteStored !== undefined; return; }
  authorization();
  minuteStored = info;
  stored.textContent = `Stored availability: ${info.observation_count} observations`
    + (info.first_timestamp ? ` · ${info.first_timestamp} — ${info.last_timestamp}` : '.');
  updateQueryControls();
  if (info.observation_count === '0') {
    if (minuteApplied) minuteStart.value = minuteEnd.value = '';
    minuteApplied = undefined;
    updateQueryControls();
    clearObservations();
    announce('This series contains no stored observations.');
  } else if (!info.window) {
    announce(`No stored observations ${anchor && 'before' in anchor ? 'precede' : 'follow'} the current window.`);
  } else if (manualRange && !target) {
    announce('Stored availability loaded. Load minute data to apply your query range.');
  } else {
    await loadMinuteBars(info.window);
  }
}

// Loads a found window, or the range in the query inputs.
async function loadMinuteBars(found?: TimestampRange) {
  if (!authorized || !selected || !chartsMinutes(selected) || (!found && minuteLoad.disabled)) return;
  const id = beginHistoryAction();
  let range: TimestampRange;
  try { range = found ?? minuteRange(minuteStart.value, minuteEnd.value); }
  catch {
    announce('Enter valid whole UTC minutes, with the first label not after the last.', 'error');
    return;
  }
  announce('Loading one-minute observations…', 'loading');
  const data = complete(id, await client.minuteBars({ series: selected, ...range }));
  if (!data) return;
  authorization();
  // From here to the end the window is replaced as a whole, without waiting.
  if (found) manualRange = false;
  minuteApplied = { start: range.start, end: range.end };
  minuteStart.value = minuteInput(range.start);
  minuteEnd.value = minuteInput(range.end);
  updateQueryControls();
  clearObservations();
  const first = data.bars[0];
  const last = data.bars.at(-1);
  const requested = `Requested UTC labels: ${range.start} — ${range.end} (inclusive)`;
  if (!first || !last) {
    extent.textContent = `${requested} · Loaded: none`;
    announce('No observations in the selected range. Other ranges may contain observations.');
    return;
  }
  chart.setBars(data.bars, description(data.series), [], undefined, true);
  extent.textContent = `${requested} · Loaded UTC labels: ${first.timestamp} — ${last.timestamp}`
    + ` · last interval ends ${intervalEnd(last.timestamp)}`;
  jumps.textContent = describeJumps(timeJumps(data.bars));
  announce(`${data.bars.length} one-minute observations loaded`, 'success');
}

element('unlock-form', 'form').addEventListener('submit', async event => {
  event.preventDefault();
  if (authorized || admitting) return;
  if (!validToken(tokenInput.value)) {
    announce('Enter exactly 64 hexadecimal characters. Case matters.', 'error');
    return;
  }
  const id = beginHistoryAction();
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
  renderCatalogControls();
  lock.focus();
}, { signal });

lock.addEventListener('click', () => { locked(); tokenInput.focus(); }, { signal });
symbolsFirst.addEventListener('click', () => void loadSymbols(false), { signal });
symbolsNext.addEventListener('click', () => void loadSymbols(true), { signal });
seriesFirst.addEventListener('click', () => void loadSeries(false), { signal });
seriesNext.addEventListener('click', () => void loadSeries(true), { signal });
symbols.addEventListener('change', () => {
  clearSeries();
  if (symbols.value) void loadSeries(false);
  else {
    beginHistoryAction();
    announce('Select a symbol to discover its stored series.');
  }
}, { signal });
series.addEventListener('change', () => {
  selectSeries(series.value === '' ? undefined : seriesPage?.series[Number(series.value)]);
  if (selected && supportsChart(selected)) void loadAvailability();
  else if (selected && chartsMinutes(selected)) void loadMinuteWindow();
  else {
    beginHistoryAction();
    announce(selected ? diagnostics.unsupported_series : 'Select a complete stored series.', selected ? 'error' : 'idle');
  }
}, { signal });
function rangeEdited() {
  if (query.disabled) return;
  beginHistoryAction();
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
for (const input of [minuteStart, minuteEnd]) input.addEventListener('input', () => {
  if (minuteQuery.disabled) return;
  beginHistoryAction();
  manualRange = true;
  minuteApplied = undefined;
  if (!minuteStored) retryAvailability.hidden = false;
  updateQueryControls();
  clearObservations();
  announce('Query range changed. Load minute data to apply it.');
}, { signal });
minuteLoad.addEventListener('click', () => void loadMinuteBars(), { signal });
minutePrevious.addEventListener('click', () => { if (minuteApplied) void loadMinuteWindow({ before: minuteApplied.start }); }, { signal });
minuteNext.addEventListener('click', () => { if (minuteApplied) void loadMinuteWindow({ after: minuteApplied.end }); }, { signal });
minuteLatest.addEventListener('click', () => void loadMinuteWindow('latest'), { signal });
retryAvailability.addEventListener('click', () => {
  if (selected && supportsMinutes(selected)) void loadMinuteWindow();
  else void loadAvailability();
}, { signal });
load.addEventListener('click', () => void loadBars(), { signal });
window.addEventListener('pagehide', event => {
  locked();
  if (!event.persisted) { lifetime.abort(); chart.dispose(); }
}, { signal });
window.addEventListener('pageshow', event => { if (event.persisted) locked(); }, { signal });
locked();