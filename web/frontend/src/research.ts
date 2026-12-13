// SPDX-License-Identifier: Apache-2.0
import './research.css';
import { createResearchClient, ObsoleteRequest, ResearchRequestError } from './api/research-client.ts';
import { decodeConfiguration, decodeSettings, decodeStatus, decodeSummary, financeKeys, intervalKeys,
  strategies, type Configuration, type Settings, type Status } from './api/research-contracts.ts';
import { block, button, el, identity, label, live, select, values } from './components/research-ui.ts';
import { renderResult, type ResultView } from './components/research-result.ts';

const unlock = document.querySelector<HTMLFormElement>('#unlock')!;
const token = document.querySelector<HTMLInputElement>('#token')!;
const workspace = document.querySelector<HTMLElement>('#workspace')!;
const message = document.querySelector<HTMLElement>('#message')!;
let config: Configuration | undefined;
let effective: Settings | undefined;
let current: Status | undefined;
let result: ResultView | undefined;
let rendering: string | undefined;
let poll: ReturnType<typeof setTimeout> | undefined;
let generation = 0;
let statusOwner = 0;
let mutation = false;
let statusUnknown = false;
let dirty = false;
let showEffective: () => void;
const statusText = live();
const resultHost = el('section');
const refresh = button('Refresh run status', () => void getStatus());
const reloadResult = button('Load retained result', () => { if (current) void loadResult(current); });
const run = button('Run backtest', () => void submit());
const retire = button('Acknowledge and clear run', () => void acknowledge());
const client = createResearchClient(() => {
  generation++; statusOwner++;
  clearTimeout(poll);
  config = effective = current = undefined;
  mutation = statusUnknown = dirty = false;
  clearResult();
  token.value = '';
  message.textContent = 'Locked. An already admitted native run may continue.';
  statusText.textContent = '';
  workspace.replaceChildren(); workspace.hidden = true; unlock.hidden = false;
});

function clearResult() {
  rendering = undefined;
  client.cancel('result');
  result?.dispose(); result = undefined;
  resultHost.replaceChildren();
}
function report(error: unknown, fallback: string) {
  if (!(error instanceof ObsoleteRequest)) message.textContent = error instanceof ResearchRequestError ? error.message : fallback;
}
function buttons() {
  run.disabled = mutation || statusUnknown || dirty || current?.state !== 'idle';
  retire.disabled = mutation || statusUnknown || (current?.state !== 'completed' && current?.state !== 'failed');
  refresh.disabled = mutation;
  reloadResult.hidden = current?.state !== 'completed' || Boolean(result || rendering);
}
function accept(status: Status) {
  if (status.id !== current?.id || status.hash !== current?.hash) clearResult();
  current = status;
  statusUnknown = false;
  statusText.textContent = `Run status: ${status.state}${status.failure ? ` — ${label(status.failure)}.` : ''}`;
  buttons();
  clearTimeout(poll);
  if (status.state === 'completed') void loadResult(status);
  else if (status.state !== 'idle' && status.state !== 'failed') poll = setTimeout(() => void getStatus(), 750);
}
async function loadResult(status: Status) {
  if (!status.id || !status.hash || !config || rendering || result) return;
  const who = { id: status.id, hash: status.hash }, approved = config, owner = generation;
  rendering = who.id; buttons();
  resultHost.textContent = 'Loading retained results…';
  try {
    const summary = await client.summary(who.id, data => decodeSummary(data, who, approved));
    if (owner !== generation || rendering !== who.id || current?.id !== who.id) return;
    result = renderResult(resultHost, client, summary);
  } catch (error) {
    if (owner === generation && rendering === who.id) {
      resultHost.textContent = '';
      report(error, 'The retained result could not be validated.');
    }
  } finally {
    if (owner === generation && rendering === who.id) { rendering = undefined; buttons(); }
  }
}
async function getStatus() {
  if (!config || mutation) return;
  clearTimeout(poll);
  const instance = config.instance, owner = ++statusOwner, session = generation;
  try {
    const status = await client.status(data => decodeStatus(data, instance));
    if (owner === statusOwner && session === generation) accept(status);
  } catch (error) {
    if (owner === statusOwner && session === generation) {
      statusUnknown = true; buttons();
      report(error, 'Status unavailable. Refresh status manually; do not assume the run was canceled.');
    }
  }
}
function startMutation() {
  mutation = true; statusOwner++; clearTimeout(poll); client.cancel('status'); buttons(); return generation;
}
async function submit() {
  if (!config || !effective || !current || run.disabled) return;
  if (!window.confirm('Run the applied visual research settings once? This simulation can continue after disconnect.')) return;
  const idle = current.idle, instance = config.instance, settings = effective;
  const owner = startMutation();
  try {
    const status = await client.run(settings, idle, raw => {
      const reply = decodeStatus(raw, instance);
      if (reply.id !== `${instance}-${BigInt(idle.slice(33)) + 1n}`) throw new Error('Invalid run admission identity');
      return reply;
    });
    if (owner === generation) { message.textContent = ''; accept(status); }
  } catch (error) {
    if (owner === generation) {
      statusUnknown = true;
      report(error, 'Submission outcome unknown. Refresh status; the browser will not resubmit.');
      message.textContent += ' Refresh run status to reconcile before submitting another run.';
    }
  } finally { if (owner === generation) { mutation = false; buttons(); } }
}
async function acknowledge() {
  if (!config || !current?.id || retire.disabled) return;
  const id = current.id, instance = config.instance, owner = startMutation();
  try {
    const status = await client.acknowledge(id, raw => decodeStatus(raw, instance));
    if (owner === generation) accept(status);
  } catch (error) {
    if (owner === generation) { statusUnknown = true; report(error, 'Could not acknowledge. Refresh status.'); }
  } finally { if (owner === generation) { mutation = false; buttons(); } }
}

function editor(approved: Configuration) {
  const form = el('form'), series = el('fieldset'), inner = el('div'); inner.className = 'series';
  series.append(el('legend', 'Approved series (check to include)'), inner);
  const seriesBoxes = approved.approved.map((key, i) => {
    const field = el('label'), input = el('input'); input.type = 'checkbox';
    input.checked = approved.settings.series.includes(i + 1); field.append(input, identity(key)); inner.append(field); return input;
  });
  const fields = el('div'), parameters = el('div'); fields.className = parameters.className = 'grid';
  const controls = new Map<string, HTMLInputElement>();
  const initial = approved.settings;
  function field(host: HTMLElement, key: string, value: string, type = 'text') {
    const wrapper = el('label', label(key)), input = el('input'); input.type = type;
    input.name = key; input.required = true; input.value = value;
    if (type === 'date') { input.min = initial.replay_start; input.max = initial.replay_end; }
    else { input.maxLength = 39; input.inputMode = 'decimal'; }
    wrapper.append(input); host.append(wrapper); return input;
  }
  for (const key of intervalKeys.slice(0, 3)) controls.set(key, field(fields, key, initial[key], 'date'));
  for (const key of financeKeys) controls.set(key, field(fields, key, String(initial[key])));
  const missing = select('Missing observations', [['complete', 'Require complete'], ['allow-missing', 'Allow missing / retain marks']]);
  missing.control.value = initial.missing_policy;
  const defaults: Record<string, string> = { target_shares: '1.00000000', fast_period: '20', slow_period: '50',
    period: '14', entry_threshold: '30.00000000', exit_threshold: '70.00000000' };
  const parameterInputs = new Map<string, HTMLInputElement>();
  const byStrategy: Record<string, string[]> = { cash: [], buy_hold: ['target_shares'],
    dual_sma: ['target_shares', 'fast_period', 'slow_period'], rsi: ['target_shares', 'period', 'entry_threshold', 'exit_threshold'] };
  const rule = select('Reference strategy', strategies.map(key => [key, label(key)]), () => setParameters());
  rule.control.value = initial.strategy.type;
  function setParameters() {
    for (const [key, control] of parameterInputs) defaults[key] = control.value;
    parameters.replaceChildren(); parameterInputs.clear();
    for (const key of byStrategy[rule.control.value]!) parameterInputs.set(key, field(parameters, key, defaults[key]!));
  }
  for (const [key, value] of Object.entries(initial.strategy.parameters)) defaults[key] = String(value);
  setParameters();
  const applied = el('div');
  showEffective = () => {
    if (!effective) return;
    const { series: ids, strategy, schema_version: _schema, ...settings } = effective;
    applied.replaceChildren(el('h3', 'Applied settings for the next run'),
      el('p', ids.map(i => identity(approved.approved[i - 1]!)).join(' | ')),
      values({ ...settings, strategy: label(strategy.type), ...strategy.parameters }));
  };
  const change = live('Startup settings applied.');
  let edits = 0;
  const changed = () => { edits++; dirty = true; change.textContent = 'Unapplied edits.'; buttons(); };
  form.addEventListener('input', changed);
  form.addEventListener('change', changed);
  const apply = button('Apply settings', () => {}, 'submit');
  form.append(series, fields, missing.field, rule.field, parameters, apply, change);
  form.addEventListener('submit', async event => {
    event.preventDefault();
    if (mutation) return;
    const owner = generation, version = edits;
    try {
      const number = (text: string) => /^\d+$/.test(text) ? Number(text) : NaN;
      const draft = decodeSettings({ schema_version: 1, series: seriesBoxes.flatMap((b, i) => b.checked ? [i + 1] : []),
        ...Object.fromEntries([...controls].map(([key, input]) => [key, ['commission_bps', 'slippage_bps', 'periods_per_year']
          .includes(key) ? number(input.value) : input.value])), missing_policy: missing.control.value,
        strategy: { type: rule.control.value, parameters: Object.fromEntries([...parameterInputs].map(([key, input]) =>
          [key, key.includes('period') ? number(input.value) : input.value])) } }, approved.approved.length, approved.settings);
      apply.disabled = true;
      const saved = await client.apply(draft, raw => decodeSettings(raw, approved.approved.length, approved.settings));
      if (owner !== generation || edits !== version) return;
      if (JSON.stringify(saved) !== JSON.stringify(draft)) throw new Error('Applied settings mismatch');
      effective = saved; dirty = false; showEffective(); change.textContent = 'Settings applied. No backtest started.'; buttons();
    } catch (error) {
      if (owner === generation && edits === version && !(error instanceof ObsoleteRequest)) change.textContent =
        error instanceof ResearchRequestError ? error.message : 'Invalid settings. Use exact eight-decimal amounts and valid dates/parameters.';
    } finally { apply.disabled = false; }
  });
  showEffective();
  return block('Research configuration', el('p', `Approved dates: ${initial.replay_start} through ${initial.replay_end}. `
    + `${approved.sessions} scheduled sessions. Fixed availability cutoff: ${approved.cutoff}.`),
    el('p', 'Warm-up releases initialize the strategy. Only evaluation releases enter the financial curve.'), form, applied);
}

unlock.addEventListener('submit', async event => {
  event.preventDefault(); const key = token.value; token.value = '';
  const owner = ++generation;
  try {
    const approved = await client.unlock(key, decodeConfiguration);
    if (owner !== generation) return;
    config = approved; effective = approved.settings;
    message.textContent = '';
    workspace.replaceChildren(button('Lock', client.lock), editor(approved),
      block('Run coordination', el('p', 'One run at a time. Locking, navigation or timeout does not cancel admitted work.'),
        statusText, run, refresh, retire, reloadResult), resultHost);
    workspace.hidden = false; unlock.hidden = true; buttons();
    await getStatus();
  } catch (error) { if (owner === generation) report(error, 'Could not validate the research configuration.'); }
});
window.addEventListener('pagehide', client.lock);