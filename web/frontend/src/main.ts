// SPDX-License-Identifier: Apache-2.0
import { createLoader } from './api/client.ts';
import type { LoadState } from './api/client.ts';
import type { Bar } from './api/contracts.ts';
import { mountMarketChart } from './charts/market-chart.ts';
import { bindInspector } from './components/inspection.ts';
import { rangeStart } from './components/range.ts';
import './styles.css';

function element<K extends keyof HTMLElementTagNameMap>(id: string, tag: K): HTMLElementTagNameMap[K] {
  const node = document.getElementById(id);
  if (!node || node.localName !== tag) throw new Error(`Missing ${tag}#${id}`);
  return node as HTMLElementTagNameMap[K];
}

const lifetime = new AbortController();
const { signal } = lifetime;
const status = element('status', 'p');
const connection = element('connection', 'p');
const metadata = element('metadata', 'p');
const visible = element('visible', 'p');
const ranges = element('ranges', 'fieldset');
const volume = element('volume-toggle', 'input');
const inspector = bindInspector(element('observation', 'tbody'), element('previous', 'button'),
  element('next', 'button'), element('keyboard-status', 'p'), signal);
const chart = mountMarketChart(element('chart', 'div'), inspector.inspect, (from, to) => {
  visible.textContent = from && to ? `${from} — ${to} UTC` : 'No visible dates';
});
const buttons = Array.from(ranges.querySelectorAll('button'));
let bars: readonly Bar[] = [];

function render(state: LoadState) {
  const previous = status.dataset.state;
  status.dataset.state = state.kind;
  connection.dataset.connected = String(state.connected);
  connection.textContent = state.connected ? 'Local Ada server · connected'
    : state.kind === 'loading' ? 'Checking local Ada server…' : 'Local Ada server · unavailable';
  ranges.disabled = state.kind !== 'success';
  if (state.kind === 'success' || state.kind === 'empty') {
    bars = state.data.bars;
    const { series } = state.data;
    metadata.textContent = `${series.timeframe} · ${series.currency} · ${series.feed} feed · ${series.adjustment} · not exchange sessions`;
    status.textContent = state.kind === 'empty' ? 'No synthetic observations for this range.'
      : `${bars.length} synthetic observations`;
  } else {
    bars = [];
    status.textContent = state.kind === 'error' ? `${state.message} Use Reload local data to retry.`
      : 'Loading synthetic observations…';
    metadata.textContent = 'Invented daily observations · not exchange sessions';
    if (previous === 'loading' && state.kind === 'loading') return;
  }
  chart.setBars(bars);
  inspector.setBars(bars);
  for (const button of buttons) button.setAttribute('aria-pressed', String(bars.length > 0 && button.dataset.months === 'all'));
}

for (const button of buttons) button.addEventListener('click', () => {
  const value = Number(button.dataset.months);
  chart.showRange(value === 1 || value === 3 || value === 6 || value === 12 ? rangeStart(bars, value) : 0);
  for (const option of buttons) option.setAttribute('aria-pressed', String(option === button));
}, { signal });

volume.addEventListener('change', () => chart.setVolume(volume.checked), { signal });
const loader = createLoader(render);
element('reload', 'button').addEventListener('click', () => void loader.load(), { signal });
window.addEventListener('pagehide', event => {
  if (event.persisted) return; // The live page can be restored from the back/forward cache.
  loader.cancel();
  lifetime.abort();
  chart.dispose();
}, { signal });
void loader.load();