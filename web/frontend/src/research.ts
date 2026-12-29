// SPDX-License-Identifier: Apache-2.0
import './research.css';
import { createResearchClient, ObsoleteRequest, ResearchRequestError } from './api/research-client.ts';
import type { Body } from './api/research-client.ts';
import { record } from './api/contracts.ts';
import { decodeConfiguration, decodeSettings, decodeStatus, decodeSummary, financeKeys, intervalKeys,
  type Configuration, type Identity, type Settings, type Status } from './api/research-contracts.ts';
import { decodeApplied, decodeMinuteConfiguration, decodeMinuteSettings, decodeMinuteSummary, minuteFinance, minuteLabels, minuteLimits,
  type MinuteConfiguration, type MinuteSettings, type MinuteSize } from './api/research-minute-contracts.ts';
import { benchmarkFields, describeBenchmark } from './components/research-benchmark.ts';
import { settingsEditor } from './components/research-editor.ts';
import { renderMinuteResult } from './components/research-minute-result.ts';
import { block, button, el, label, live, notice, values } from './components/research-ui.ts';
import { renderResult, type ResultView } from './components/research-result.ts';

const unlock = document.querySelector<HTMLFormElement>('#unlock')!;
const token = document.querySelector<HTMLInputElement>('#token')!;
const workspace = document.querySelector<HTMLElement>('#workspace')!;
const message = document.querySelector<HTMLElement>('#message')!;
// What differs between the daily and the intraday mode. The authenticated
// configuration alone decides which one this server offers.
interface Mode {
  version: 1 | 2;
  instance: string;
  editor: HTMLElement;
  question: () => string;
  body: () => Body;
  runnable: () => boolean;
  load: (who: Identity) => Promise<() => ResultView>;
}
let mode: Mode | undefined;
let current: Status | undefined;
let result: ResultView | undefined;
let rendering: string | undefined;
let poll: ReturnType<typeof setTimeout> | undefined;
let generation = 0;
let statusOwner = 0;
let mutation = false;
let statusUnknown = false;
let dirty = false;
const statusText = live();
const resultHost = el('section');
const refresh = button('Refresh run status', () => void getStatus());
const reloadResult = button('Load retained result', () => { if (current) void loadResult(current); });
const run = button('Run backtest', () => void submit());
const retire = button('Acknowledge and clear run', () => void acknowledge());
const client = createResearchClient(() => {
  generation++; statusOwner++;
  clearTimeout(poll);
  mode = current = undefined;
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
  run.disabled = mutation || statusUnknown || dirty || !mode?.runnable() || current?.state !== 'idle';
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
  if (!status.id || !status.hash || !mode || rendering || result) return;
  const who = { id: status.id, hash: status.hash }, owner = generation;
  rendering = who.id; buttons();
  resultHost.textContent = 'Loading retained results…';
  try {
    const show = await mode.load(who);
    if (owner !== generation || rendering !== who.id || current?.id !== who.id) return;
    result = show();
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
  if (!mode || mutation) return;
  clearTimeout(poll);
  const { instance, version } = mode, owner = ++statusOwner, session = generation;
  try {
    const status = await client.status(data => decodeStatus(data, instance, version));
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
  if (!mode || !current || run.disabled) return;
  if (!window.confirm(mode.question())) return;
  const idle = current.idle, { instance, version } = mode, settings = mode.body();
  const owner = startMutation();
  try {
    const status = await client.run(settings, idle, raw => {
      const reply = decodeStatus(raw, instance, version);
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
  if (!mode || !current?.id || retire.disabled) return;
  const id = current.id, { instance, version } = mode, owner = startMutation();
  try {
    const status = await client.acknowledge(id, raw => decodeStatus(raw, instance, version), version);
    if (owner === generation) accept(status);
  } catch (error) {
    if (owner === generation) { statusUnknown = true; report(error, 'Could not acknowledge. Refresh status.'); }
  } finally { if (owner === generation) { mutation = false; buttons(); } }
}

function editorState() {
  return { edited: () => { dirty = true; buttons(); }, busy: () => mutation, session: () => generation };
}
function dailyMode(approved: Configuration): Mode {
  let effective: Settings = approved.settings;
  const initial = approved.settings;
  return { version: 1, instance: approved.instance, body: () => effective, runnable: () => true,
    question: () => 'Run the applied visual research settings once? This simulation can continue after disconnect.',
    editor: settingsEditor<Settings>({ ...editorState(), title: 'Research configuration', approved: approved.approved, initial,
      range: intervalKeys.slice(0, 3), minutes: false, finance: financeKeys,
      decode: raw => decodeSettings(raw, approved.approved.length, initial),
      save: draft => client.apply(draft, raw => decodeSettings(raw, approved.approved.length, initial)),
      effective: () => effective, accept: saved => { effective = saved; dirty = false; buttons(); },
      invalid: 'Invalid settings. Use exact eight-decimal amounts and valid dates/parameters.',
      intro: [el('p', `Approved dates: ${initial.replay_start} through ${initial.replay_end}. `
        + `${approved.sessions} scheduled sessions. Fixed availability cutoff: ${approved.cutoff}.`),
        el('p', 'Warm-up releases initialize the strategy. Only evaluation releases enter the financial curve.')] }),
    load: async who => {
      const summary = await client.summary(who.id, data => decodeSummary(data, who, approved));
      return () => renderResult(resultHost, client, summary);
    } };
}
function minuteMode(approved: MinuteConfiguration): Mode {
  let effective: MinuteSettings = approved.settings, size: MinuteSize = approved.size, checked = size;
  const initial = approved.settings, { calendar } = approved;
  return { version: 2, instance: approved.instance, body: () => effective, runnable: () => size.runnable,
    question: () => 'Run this intraday simulation once with the applied settings? No order is placed. It can continue after disconnect.'
      + (effective.benchmark ? `\n\nBenchmark: ${describeBenchmark(effective.benchmark, approved.approved)}. It is simulated once, with the capital, costs and execution rule of the strategy.` : ''),
    editor: settingsEditor<MinuteSettings>({ ...editorState(), title: 'Intraday simulation configuration', approved: approved.approved, initial,
      range: minuteLabels, minutes: true, finance: minuteFinance,
      decode: raw => decodeMinuteSettings(raw, approved.approved.length, initial),
      save: async draft => {
        const reply = await client.apply(draft, raw => decodeApplied(raw, approved.approved.length, initial));
        checked = reply.size;
        return reply.settings;
      },
      effective: () => effective, accept: saved => { effective = saved; size = checked; dirty = false; buttons(); },
      invalid: 'Invalid settings. Use exact eight-decimal amounts, whole UTC minutes within the approved range, valid parameters and an included benchmark instrument. '
        + 'The previously applied settings are unchanged.',
      extra: benchmarkFields(approved.approved, initial.series),
      notes: () => [el('p', `Benchmark: ${describeBenchmark(effective.benchmark, approved.approved)}.`), el('h3', 'Scheduled size'), values({ scheduled_releases: size.releases, warm_up_releases: size.warmup,
        evaluation_releases: size.releases - size.warmup, logical_slots: size.slots }),
        ...(size.runnable ? [] : [notice(`One run is limited to ${minuteLimits.releases} releases and ${minuteLimits.slots} slots. `
          + 'Apply a shorter range or fewer series before running.')])],
      intro: [notice('Intraday mode: one-minute bars. Every execution shown here is simulated.'),
        values({ approved_range_utc: `${initial.replay_start} through ${initial.replay_end}`,
          trading_calendar: `${calendar.calendar_id} (${calendar.timezone}), ${calendar.from_date} through ${calendar.through_date}, ${calendar.intervals} intervals`,
          availability_lag_seconds: approved.lag, availability_cutoff: approved.cutoff }),
        el('p', 'The calendar, lag and cutoff are fixed by the startup configuration. All times are UTC, and ranges include both ends. '
          + 'A bar labeled T becomes available at T + 60 seconds + lag; a decision can execute only at a strictly later opening.'),
        el('p', 'Warm-up minutes only initialize the indicators. Valuations begin with the evaluation start.')] }),
    load: async who => {
      const summary = await client.summary(who.id, data => decodeMinuteSummary(data, who, approved));
      return () => renderMinuteResult(resultHost, client, summary);
    } };
}

unlock.addEventListener('submit', async event => {
  event.preventDefault(); const key = token.value; token.value = '';
  const owner = ++generation;
  try {
    const next = await client.unlock(key, raw => record(raw).schema_version === 2
      ? minuteMode(decodeMinuteConfiguration(raw)) : dailyMode(decodeConfiguration(raw)));
    if (owner !== generation) return;
    mode = next;
    message.textContent = '';
    workspace.replaceChildren(button('Lock', client.lock), next.editor,
      block('Run coordination', el('p', 'One run at a time. Locking, navigation or timeout does not cancel admitted work.'),
        statusText, run, refresh, retire, reloadResult), resultHost);
    workspace.hidden = false; unlock.hidden = true; buttons();
    await getStatus();
  } catch (error) { if (owner === generation) report(error, 'Could not validate the research configuration.'); }
});
window.addEventListener('pagehide', client.lock);