// SPDX-License-Identifier: Apache-2.0
import type { Bar } from '../api/contracts.ts';
import type { Indicator } from '../api/analysis.ts';
import { mountMarketChart, studyColors } from '../charts/market-chart.ts';
import { bindInspector } from './inspection.ts';
import { describeMinute } from './minutes.ts';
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
    const recent = Number(button.dataset.rows);
    if (recent) chart.showRange(Math.max(0, bars.length - recent));
    else chart.showRange(value === 1 || value === 3 || value === 6 || value === 12 ? rangeStart(bars, value) : 0);
    for (const option of buttons) option.setAttribute('aria-pressed', String(option === button));
  }, { signal });
  volume.addEventListener('change', () => chart.setVolume(volume.checked), { signal });

  return {
    setBars(rows: readonly Bar[], identity = '', indicators: readonly Indicator[] = [], hidden = new Set<string>(), minute = false) {
      bars = rows;
      inspector.setBars(bars, identity, indicators, minute ? index => describeMinute(rows, index) : undefined);
      chart.setBars(bars, indicators, hidden, minute);
      const legend = document.getElementById('legend');
      legend?.replaceChildren(...indicators.map(study => {
        const label = document.createElement('label');
        const toggle = document.createElement('input');
        toggle.type = 'checkbox';
        toggle.checked = !hidden.has(study.code);
        toggle.onchange = () => {
          if (toggle.checked) hidden.delete(study.code); else hidden.add(study.code);
          chart.showStudy(study.code, toggle.checked);
        };
        label.append(toggle, ` ${study.label}`);
        const colors = studyColors(study, indicators);
        label.style.color = colors[0]!;
        if (colors.length > 1) colors.forEach((color, index) => {
          const part = document.createElement('span');
          part.style.color = color;
          part.textContent = ` · ${study.outputs[index]!.name}`;
          label.append(part);
        });
        return label;
      }));
      ranges.disabled = bars.length === 0;
      for (const button of buttons) {
        if (button.dataset.rows) button.hidden = !minute;
        else if (button.dataset.months !== 'all') button.hidden = minute;
      }
      for (const button of buttons) button.setAttribute('aria-pressed', String(bars.length > 0 && button.dataset.months === 'all'));
    },
    dispose: chart.dispose,
  };
}