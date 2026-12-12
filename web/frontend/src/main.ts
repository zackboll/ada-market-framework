// SPDX-License-Identifier: Apache-2.0
import { createLoader } from './api/client.ts';
import type { LoadState } from './api/client.ts';
import { bindChartPanel, element } from './components/chart-panel.ts';
import './styles.css';

const lifetime = new AbortController();
const { signal } = lifetime;
const status = element('status', 'p');
const connection = element('connection', 'p');
const metadata = element('metadata', 'p');
const chart = bindChartPanel(signal);

function render(state: LoadState) {
  const previous = status.dataset.state;
  status.dataset.state = state.kind;
  connection.dataset.connected = String(state.connected);
  connection.textContent = state.connected ? 'Local Ada server · connected'
    : state.kind === 'loading' ? 'Checking local Ada server…' : 'Local Ada server · unavailable';
  if (state.kind === 'success' || state.kind === 'empty') {
    const { bars, series } = state.data;
    metadata.textContent = `${series.timeframe} · ${series.currency} · ${series.feed} feed · ${series.adjustment} · not exchange sessions`;
    status.textContent = state.kind === 'empty' ? 'No synthetic observations for this range.'
      : `${bars.length} synthetic observations`;
    chart.setBars(bars);
  } else {
    status.textContent = state.kind === 'error' ? `${state.message} Use Reload local data to retry.`
      : 'Loading synthetic observations…';
    metadata.textContent = 'Invented daily observations · not exchange sessions';
    if (previous === 'loading' && state.kind === 'loading') return;
    chart.setBars([]);
  }
}
const loader = createLoader(render);
element('reload', 'button').addEventListener('click', () => void loader.load(), { signal });
window.addEventListener('pagehide', event => {
  if (event.persisted) return; // The live page can be restored from the back/forward cache.
  loader.cancel();
  lifetime.abort();
  chart.dispose();
}, { signal });
void loader.load();