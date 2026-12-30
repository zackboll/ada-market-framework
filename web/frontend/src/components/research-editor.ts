// SPDX-License-Identifier: Apache-2.0
import { ObsoleteRequest, ResearchRequestError, type Body } from '../api/research-client.ts';
import type { SeriesIdentity } from '../api/history-contracts.ts';
import { strategies } from '../api/research-contracts.ts';
import { minuteFromInput, minuteInput } from './minutes.ts';
import { block, button, el, identity, label, live, select, values } from './research-ui.ts';

export interface EditorOptions<S extends Body> {
  title: string;
  intro: HTMLElement[];
  approved: readonly SeriesIdentity[];
  initial: S;
  range: readonly string[]; // Inclusive UTC dates, or whole UTC minutes.
  minutes: boolean;
  finance: readonly string[];
  decode: (raw: unknown) => S; // Strict local check of a draft.
  save: (draft: S) => Promise<S>; // Ada's normalized answer.
  effective: () => S;
  accept: (saved: S) => void;
  edited: () => void;
  busy: () => boolean;
  session: () => number; // Changes when the terminal is locked.
  notes?: () => HTMLElement[];
  // More members of the settings, with their own fields.
  extra?: { node: HTMLElement; read: () => object; series: (ids: number[]) => void };
  invalid: string;
}
const integers = ['commission_bps', 'slippage_bps', 'periods_per_year', 'sessions_per_year'];
const byStrategy: Record<string, string[]> = { cash: [], buy_hold: ['target_shares'],
  dual_sma: ['target_shares', 'fast_period', 'slow_period'], rsi: ['target_shares', 'period', 'entry_threshold', 'exit_threshold'] };

// The settings form of both research modes. Edits are a draft: only an answer
// from Ada that equals the draft replaces the applied settings.
export function settingsEditor<S extends Body>(options: EditorOptions<S>) {
  const { approved, minutes } = options, initial = options.initial as unknown as Record<string, unknown>;
  const form = el('form'), series = el('fieldset'), inner = el('div'); inner.className = 'series';
  series.append(el('legend', 'Approved series (check to include)'), inner);
  const seriesBoxes = approved.map((key, i) => {
    const field = el('label'), input = el('input'); input.type = 'checkbox';
    input.checked = options.initial.series.includes(i + 1); field.append(input, identity(key)); inner.append(field); return input;
  });
  const included = () => seriesBoxes.flatMap((b, i) => b.checked ? [i + 1] : []);
  inner.addEventListener('change', () => options.extra?.series(included()));
  const fields = el('div'), parameters = el('div'); fields.className = parameters.className = 'grid';
  const controls = new Map<string, HTMLInputElement>();
  const shown = (value: unknown) => minutes ? minuteInput(String(value)) : String(value);
  function field(host: HTMLElement, key: string, value: string, type = 'text') {
    const wrapper = el('label', label(key) + (type === 'datetime-local' ? ' (UTC)' : '')), input = el('input'); input.type = type;
    input.name = key; input.required = true; input.value = value;
    if (type !== 'text') { input.min = shown(initial[options.range[0]!]); input.max = shown(initial[options.range.at(-1)!]); }
    else { input.maxLength = 39; input.inputMode = 'decimal'; }
    wrapper.append(input); host.append(wrapper); return input;
  }
  for (const key of options.range) controls.set(key, field(fields, key, shown(initial[key]), minutes ? 'datetime-local' : 'date'));
  for (const key of options.finance) controls.set(key, field(fields, key, String(initial[key])));
  const missing = select('Missing observations', [['complete', 'Require complete'], ['allow-missing', 'Allow missing / retain marks']]);
  missing.control.value = options.initial.missing_policy;
  const defaults: Record<string, string> = { target_shares: '1.00000000', fast_period: '20', slow_period: '50',
    period: '14', entry_threshold: '30.00000000', exit_threshold: '70.00000000' };
  const parameterInputs = new Map<string, HTMLInputElement>();
  const rule = select('Reference strategy', strategies.map(key => [key, label(key)]), () => setParameters());
  rule.control.value = options.initial.strategy.type;
  function setParameters() {
    for (const [key, control] of parameterInputs) defaults[key] = control.value;
    parameters.replaceChildren(); parameterInputs.clear();
    for (const key of byStrategy[rule.control.value]!) parameterInputs.set(key, field(parameters, key, defaults[key]!));
  }
  for (const [key, value] of Object.entries(options.initial.strategy.parameters)) defaults[key] = String(value);
  setParameters();
  const applied = el('div');
  function show() {
    const { series: ids, strategy, schema_version: _schema, benchmark: _benchmark, ...settings } = options.effective() as Body & { benchmark?: unknown };
    applied.replaceChildren(el('h3', 'Applied settings for the next run'),
      el('p', ids.map(i => identity(approved[i - 1]!)).join(' | ')),
      values({ ...settings, strategy: label(strategy.type), ...strategy.parameters }), ...(options.notes?.() ?? []));
  }
  const change = live('Startup settings applied.');
  let edits = 0;
  const changed = () => { edits++; change.textContent = 'Unapplied edits.'; options.edited(); };
  form.addEventListener('input', changed);
  form.addEventListener('change', changed);
  const apply = button('Apply settings', () => {}, 'submit');
  form.append(series, fields, missing.field, rule.field, parameters, ...(options.extra ? [options.extra.node] : []), apply, change);
  form.addEventListener('submit', async event => {
    event.preventDefault();
    if (options.busy()) return;
    const owner = options.session(), version = edits;
    try {
      const number = (text: string) => /^\d+$/.test(text) ? Number(text) : NaN;
      const read = (key: string, text: string) => integers.includes(key) ? number(text)
        : minutes && options.range.includes(key) ? minuteFromInput(text) : text;
      const draft = options.decode({ schema_version: options.initial.schema_version,
        series: included(),
        ...Object.fromEntries([...controls].map(([key, input]) => [key, read(key, input.value)])),
        missing_policy: missing.control.value,
        strategy: { type: rule.control.value, parameters: Object.fromEntries([...parameterInputs].map(([key, input]) =>
          [key, key.includes('period') ? number(input.value) : input.value])) }, ...options.extra?.read() });
      apply.disabled = true;
      if (minutes) change.textContent = 'Checking settings…';
      const saved = await options.save(draft);
      if (owner !== options.session() || edits !== version) return;
      if (JSON.stringify(saved) !== JSON.stringify(draft)) throw new Error('Applied settings mismatch');
      options.accept(saved); show(); change.textContent = 'Settings applied. No backtest started.';
    } catch (error) {
      if (owner === options.session() && edits === version && !(error instanceof ObsoleteRequest)) change.textContent =
        error instanceof ResearchRequestError ? error.message : options.invalid;
    } finally { apply.disabled = false; }
  });
  show();
  return block(options.title, ...options.intro, form, applied);
}
