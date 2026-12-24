// SPDX-License-Identifier: Apache-2.0
import { defaults, studies } from '../api/analysis.ts';
import type { Kind, StudySettings } from '../api/analysis.ts';
import { element } from './chart-panel.ts';
import { minuteFromInput } from './minutes.ts';

// Daily and one-minute series share the controls but none of the settings.
export type StudyMode = 'day' | 'minute';
interface State {
  readonly from: HTMLInputElement;
  readonly hidden: Set<string>;
  draft: string[];
  applied: StudySettings;
}
const none: StudySettings = { configs: [], from: '' };

// `apply` receives checked settings. They take effect only through `commit`,
// so that a caller can wait for the result they belong to.
export function bindStudyPanel(edited: (error?: string) => void, apply: (next: StudySettings) => void, signal: AbortSignal) {
  const selector = element('study-kind', 'select');
  const parameters = element('parameters', 'div');
  const add = element('add-study', 'button');
  const list = element('study-list', 'div');
  const state = (from: HTMLInputElement): State => ({ from, hidden: new Set(), draft: [], applied: none });
  const states = { day: state(element('calculate-from', 'input')), minute: state(element('minute-calculate-from', 'input')) };
  let mode: StudyMode = 'day';
  let current = states.day;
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
    const { draft } = current;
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

  // The listed settings, or nothing after reporting why they cannot be applied.
  // A given start replaces the calculation start of a list with indicators.
  function propose(start?: string): StudySettings | undefined {
    const { from, draft } = current;
    if (editing >= 0) { edited('Choose Update indicator before applying.'); return; }
    if (start !== undefined) {
      if (!draft.length) { edited('Add an indicator before choosing a calculation start.'); return; }
      from.value = start;
    }
    try {
      if (!from.validity.valid || (from.value && !draft.length)) throw new Error();
      return { configs: [...draft], from: mode === 'minute' && from.value ? minuteFromInput(from.value) : from.value };
    } catch {
      edited(mode === 'minute' ? 'Choose a valid UTC calculation minute and add an indicator, or leave the minute blank.'
        : 'Choose a valid calculation date and add an indicator, or leave the date blank.');
    }
  }

  function clear(target: State) {
    target.draft = [];
    target.applied = none;
    target.from.value = '';
    target.hidden.clear();
    if (target === current) { render(); fields('s'); }
  }

  selector.addEventListener('change', () => { fields(selector.value as Kind); edited(); }, { signal });
  parameters.addEventListener('input', () => edited(), { signal });
  for (const { from } of Object.values(states)) from.addEventListener('input', () => edited(), { signal });
  add.addEventListener('click', () => {
    const values = Array.from(parameters.querySelectorAll('input'), input => input.value);
    const next = [...current.draft];
    next[editing < 0 ? next.length : editing] = selector.value + values.join('_');
    try { studies(next); } catch {
      edited('Invalid or duplicate indicator. Check limits, periods and multiplier (omit trailing decimal zeroes).');
      return;
    }
    current.draft = next;
    render();
    edited();
  }, { signal });
  element('clear-studies', 'button').addEventListener('click', () => {
    current.draft = [];
    current.from.value = '';
    render();
    edited();
  }, { signal });
  element('apply-studies', 'button').addEventListener('click', () => {
    const next = propose();
    if (next) apply(next);
  }, { signal });
  return {
    propose,
    settings: () => current.applied,
    hidden: () => current.hidden,
    // Shows the settings of another timeframe. An unfinished edit is dropped.
    use(next: StudyMode) {
      if (next === mode) return;
      mode = next;
      current = states[next];
      for (const [name, { from }] of Object.entries(states)) from.parentElement!.hidden = name !== next;
      render();
      fields('s');
    },
    commit(next: StudySettings) {
      current.applied = next;
      for (const code of current.hidden) if (!next.configs.includes(code)) current.hidden.delete(code);
    },
    clear: (target: StudyMode) => clear(states[target]),
    reset() {
      clear(states.day);
      clear(states.minute);
      element('studies', 'details').open = false;
    },
  };
}
