// SPDX-License-Identifier: Apache-2.0
import type { Bar } from '../api/contracts.ts';
import { mountMarketChart } from '../charts/market-chart.ts';
import { bindInspector } from './inspection.ts';
import { rangeStart } from './range.ts';

export function element<K extends keyof HTMLElementTagNameMap>(id: string, tag: K): HTMLElementTagNameMap[K] {
  const node = document.getElementById(id);
  if (!node || node.localName !== tag) throw new Error(`Missing ${tag}#${id}`);
  return node as HTMLElementTagNameMap[K];
}

export function bindChartPanel(signal: AbortSignal) {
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

  for (const button of buttons) button.addEventListener('click', () => {
    const value = Number(button.dataset.months);
    chart.showRange(value === 1 || value === 3 || value === 6 || value === 12 ? rangeStart(bars, value) : 0);
    for (const option of buttons) option.setAttribute('aria-pressed', String(option === button));
  }, { signal });
  volume.addEventListener('change', () => chart.setVolume(volume.checked), { signal });

  return {
    setBars(rows: readonly Bar[]) {
      bars = rows;
      chart.setBars(bars);
      inspector.setBars(bars);
      ranges.disabled = bars.length === 0;
      for (const button of buttons) button.setAttribute('aria-pressed', String(bars.length > 0 && button.dataset.months === 'all'));
    },
    dispose: chart.dispose,
  };
}