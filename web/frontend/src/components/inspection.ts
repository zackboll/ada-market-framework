// SPDX-License-Identifier: Apache-2.0
import type { Bar } from '../api/contracts.ts';

const fields = ['timestamp', 'open', 'high', 'low', 'close', 'volume'] as const;

export function bindInspector(table: HTMLTableSectionElement, previous: HTMLButtonElement,
  next: HTMLButtonElement, live: HTMLElement, signal: AbortSignal) {
  let rows: readonly Bar[] = [];
  let index = -1;

  function show(selected: number, announce = false) {
    index = selected;
    const bar = rows[selected];
    const tr = document.createElement('tr');
    if (bar) {
      for (const field of fields) tr.insertCell().textContent = bar[field];
      if (announce) live.textContent = `Selected ${bar.timestamp}. Close ${bar.close}. Volume ${bar.volume}.`;
    } else {
      const cell = tr.insertCell();
      cell.colSpan = fields.length;
      cell.textContent = 'No observation selected';
      live.textContent = '';
    }
    table.replaceChildren(tr);
    previous.disabled = index < 1;
    next.disabled = index < 0 || index >= rows.length - 1;
  }

  previous.addEventListener('click', () => show(index - 1, true), { signal });
  next.addEventListener('click', () => show(index + 1, true), { signal });
  return {
    setBars(bars: readonly Bar[]) { rows = bars; show(rows.length - 1); },
    inspect(bar: Bar) {
      const selected = rows.indexOf(bar);
      if (selected >= 0 && selected !== index) show(selected);
    },
  };
}