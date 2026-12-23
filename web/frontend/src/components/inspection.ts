// SPDX-License-Identifier: Apache-2.0
import type { Bar } from '../api/contracts.ts';
import type { Indicator } from '../api/analysis.ts';

const fields = ['timestamp', 'open', 'high', 'low', 'close', 'volume'] as const;

export function bindInspector(table: HTMLTableSectionElement, previous: HTMLButtonElement,
  next: HTMLButtonElement, live: HTMLElement, signal: AbortSignal) {
  let rows: readonly Bar[] = [];
  let index = -1;
  let studies: readonly Indicator[] = [];
  const identity = document.getElementById('inspected-series');
  const derived = document.getElementById('derived');
  const note = document.getElementById('observation-note');
  let describe: (index: number) => string = () => '';

  function show(selected: number, announce = false) {
    index = selected;
    const bar = rows[selected];
    const tr = document.createElement('tr');
    const detail = bar ? describe(selected) : '';
    if (note) note.textContent = detail;
    if (bar) {
      for (const field of fields) tr.insertCell().textContent = bar[field];
      if (announce) live.textContent = `Selected ${bar.timestamp}. Close ${bar.close}. Volume ${bar.volume}.${detail && ' ' + detail}`;
    } else {
      const cell = tr.insertCell();
      cell.colSpan = fields.length;
      cell.textContent = 'No observation selected';
      live.textContent = '';
    }
    table.replaceChildren(tr);
    derived?.replaceChildren(...(bar ? studies.flatMap(study => study.outputs.map(output => {
      const cell = document.createElement('div');
      const caption = document.createElement('span');
      caption.textContent = study.label + (output.name === 'values' ? '' : ` · ${output.name.replace('_', ' ')}`);
      const value = output.values[selected];
      cell.append(caption, value == null ? 'Not ready' : `≈ ${value}`);
      return cell;
    })) : []));
    previous.disabled = index < 1;
    next.disabled = index < 0 || index >= rows.length - 1;
  }

  previous.addEventListener('click', () => show(index - 1, true), { signal });
  next.addEventListener('click', () => show(index + 1, true), { signal });
  return {
    setBars(bars: readonly Bar[], description: string, indicators: readonly Indicator[],
      detail: (index: number) => string = () => '') {
      rows = bars;
      describe = detail;
      studies = indicators;
      if (identity) identity.textContent = description;
      live.textContent = '';
      show(rows.length - 1);
    },
    inspect(bar: Bar) {
      const selected = rows.indexOf(bar);
      if (selected >= 0 && selected !== index) show(selected);
    },
  };
}