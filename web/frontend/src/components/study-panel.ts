// SPDX-License-Identifier: Apache-2.0
import { defaults, studies } from '../api/analysis.ts';
import type { Kind } from '../api/analysis.ts';
import { element } from './chart-panel.ts';

export function bindStudyPanel(edited: (error?: string) => void, apply: () => void, signal: AbortSignal) {
  const selector = element('study-kind', 'select');
  const parameters = element('parameters', 'div');
  const add = element('add-study', 'button');
  const list = element('study-list', 'div');
  const from = element('calculate-from', 'input');
  const hidden = new Set<string>();
  let draft: string[] = [];
  let applied: string[] = [];
  let appliedFrom = '';
  let editing = -1;

  function fields(kind: Kind, values = defaults[kind].split('_')) {
    selector.value = kind;
    const labels = kind === 'm' ? ['Fast', 'Slow', 'Signal'] : kind === 'b' ? ['Period', 'Multiplier'] : ['Period'];
    parameters.replaceChildren(...labels.map((name, index) => {
      const label = document.createElement('label');
      const input = document.createElement('input');
      input.type = 'number';
      input.autocomplete = 'off';
      input.min = input.step = name === 'Multiplier' ? '0.001' : '1';
      input.max = name === 'Multiplier' ? '100' : '4096';
      input.value = values[index]!;
      label.append(`${name} `, input);
      return label;
    }));
    add.textContent = editing < 0 ? 'Add indicator' : 'Update indicator';
  }

  function render() {
    editing = -1;
    add.textContent = 'Add indicator';
    list.replaceChildren(...(draft.length ? studies(draft) : []).map((study, index) => {
      const row = document.createElement('div');
      const edit = document.createElement('button');
      edit.textContent = 'Edit';
      edit.setAttribute('aria-label', `Edit ${study.label}`);
      edit.onclick = () => {
        editing = index;
        fields(study.kind, study.parameters);
        edited();
      };
      const remove = document.createElement('button');
      remove.textContent = 'Remove';
      remove.setAttribute('aria-label', `Remove ${study.label}`);
      remove.onclick = () => { draft.splice(index, 1); render(); edited(); };
      row.append(study.label, edit, remove);
      return row;
    }));
  }

  selector.addEventListener('change', () => { fields(selector.value as Kind); edited(); }, { signal });
  parameters.addEventListener('input', () => edited(), { signal });
  from.addEventListener('input', () => edited(), { signal });
  add.addEventListener('click', () => {
    const values = Array.from(parameters.querySelectorAll('input'), input => input.value);
    const next = [...draft];
    next[editing < 0 ? next.length : editing] = selector.value + values.join('_');
    try { studies(next); } catch {
      edited('Invalid or duplicate indicator. Check limits, periods and multiplier (omit trailing decimal zeroes).');
      return;
    }
    draft = next;
    render();
    edited();
  }, { signal });
  element('clear-studies', 'button').addEventListener('click', () => {
    draft = [];
    from.value = '';
    render();
    edited();
  }, { signal });
  element('apply-studies', 'button').addEventListener('click', () => {
    if (editing >= 0) { edited('Choose Update indicator before applying.'); return; }
    if (!from.validity.valid || (from.value && !draft.length)) {
      edited('Choose a valid calculation date and add an indicator, or leave the date blank.');
      return;
    }
    applied = [...draft];
    appliedFrom = from.value;
    for (const code of hidden) if (!applied.includes(code)) hidden.delete(code);
    apply();
  }, { signal });
  return {
    hidden,
    settings: () => ({ configs: applied, from: appliedFrom }),
    reset() {
      draft = [];
      applied = [];
      from.value = appliedFrom = '';
      hidden.clear();
      render();
      fields('s');
      element('studies', 'details').open = false;
    },
  };
}