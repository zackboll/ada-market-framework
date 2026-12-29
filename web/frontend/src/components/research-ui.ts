// SPDX-License-Identifier: Apache-2.0
import type { SeriesIdentity } from '../api/history-contracts.ts';

const labels: Record<string, string> = {
  cash: 'Cash', buy_hold: 'Buy and hold', dual_sma: 'Dual SMA', rsi: 'RSI', replay_start: 'Replay start (warm-up begins)',
  evaluation_start: 'Evaluation start (financial periods begin)', replay_end: 'Replay end (inclusive)',
  commission_bps: 'Proportional commission (bps)', slippage_bps: 'Adverse slippage (bps)', realized_pnl: 'Realized P&L',
  unrealized_pnl: 'Unrealized P&L', net_profit: 'Net profit or loss', cagr: 'CAGR (ACT/365)', sharpe: 'Sharpe ratio',
  approved_range_utc: 'Approved range (UTC)', warm_up_releases: 'Warm-up releases', opening_utc: 'Execution opening (UTC)',
  label_utc: 'Bar label (UTC)', available_utc: 'Modeled availability (UTC)', decision_label_utc: 'Decision bar label (UTC)',
  decision_available_utc: 'Decision available (UTC)', calendar_sha256: 'Calendar SHA-256',
  delay_from_availability_to_opening: 'Delay from availability to opening',
  sessions_per_year: 'Sessions per year', annualized_sharpe: 'Annualized Sharpe ratio (session returns)',
  annualized_volatility: 'Annualized volatility', availability_lag_seconds: 'Availability lag (seconds)',
  replay_sha256: 'Replay-content SHA-256', opening_schedule_sha256: 'Opening-schedule SHA-256',
  financial_trace_sha256: 'Financial-trace SHA-256', run_sha256: 'Research-run SHA-256',
};
export function label(key: string): string { return labels[key] ?? key.replaceAll('_', ' ').replace(/^./, ch => ch.toUpperCase()); }
export function el<K extends keyof HTMLElementTagNameMap>(tag: K, value?: string): HTMLElementTagNameMap[K] {
  const node = document.createElement(tag);
  if (value !== undefined) node.textContent = value;
  return node;
}
export function button(text: string, action: () => void, type: 'button' | 'submit' = 'button') {
  const control = el('button', text); control.type = type; control.addEventListener('click', action); return control;
}
export function select(title: string, options: readonly (readonly [string, string])[], action?: () => void) {
  const control = el('select');
  control.setAttribute('aria-label', title);
  for (const [value, text] of options) control.add(new Option(text, value));
  if (action) control.addEventListener('change', action);
  const field = el('label', title); field.append(control);
  return { field, control };
}
export function toggle(title: string, handler: (show: boolean) => void) {
  const field = el('label'), control = el('input');
  control.type = 'checkbox'; control.checked = true;
  control.addEventListener('change', () => handler(control.checked));
  field.append(control, title); return { field, control };
}
export function values(data: Record<string, string | number | null>) {
  const dl = el('dl');
  for (const [key, value] of Object.entries(data)) {
    const cell = el('div'); cell.append(el('dt', label(key)), el('dd', String(value ?? 'Unavailable'))); dl.append(cell);
  }
  return dl;
}
export function details(title: string, ...nodes: HTMLElement[]) {
  const box = el('details'); box.append(el('summary', title), ...nodes); return box;
}
export function block(title: string, ...children: HTMLElement[]) {
  const box = el('article'); box.append(el('h2', title), ...children); return box;
}
export function notice(text: string) { const node = el('p', text); node.className = 'notice'; return node; }
export function live(text = '') { const node = el('p', text); node.setAttribute('role', 'status'); return node; }
export function table(headings: string[], rows: (string | HTMLElement)[][], title: string) {
  const box = el('div'); box.className = 'scroll'; box.tabIndex = 0; box.setAttribute('aria-label', title);
  const table = el('table'); table.setAttribute('aria-label', title);
  const head = table.createTHead().insertRow();
  for (const heading of headings) { const cell = el('th', heading); cell.scope = 'col'; head.append(cell); }
  const body = table.createTBody();
  for (const row of rows) {
    const tr = body.insertRow();
    for (const value of row) tr.insertCell().append(value);
  }
  box.append(table); return box;
}
export function identity(key: SeriesIdentity) {
  return `${key.symbol} · ${key.provider}/${key.feed}/${key.adjustment}/${key.timeframe}/${key.currency}/${key.asof}`;
}
export function stepper<T>(rows: T[], inspect: (row: T) => void, noun = 'observation') {
  const node = el('div'); let index = 0;
  const previous = button(`Previous ${noun}`, () => show(index - 1));
  const next = button(`Next ${noun}`, () => show(index + 1));
  function show(i: number) {
    index = i; previous.disabled = i <= 0; next.disabled = i + 1 >= rows.length;
    if (rows.length) inspect(rows[i]!);
  }
  // Follows a row selected elsewhere, for example with the crosshair.
  function follow(row: T) {
    const at = rows.indexOf(row);
    if (at >= 0) { index = at; previous.disabled = at === 0; next.disabled = at + 1 >= rows.length; }
  }
  node.append(previous, next); show(0); return { node, follow };
}
// A bounded accessible table over rows already in memory.
export function pagedTable<T>(headings: string[], rows: readonly T[], cells: (row: T) => (string | HTMLElement)[], title: string, noun: string) {
  const node = el('div'), size = 64; let offset = 0;
  const back = button(`Previous ${noun} page`, () => { offset -= size; render(); });
  const next = button(`Next ${noun} page`, () => { offset += size; render(); });
  function render() {
    back.disabled = offset === 0; next.disabled = offset + size >= rows.length;
    node.replaceChildren(back, next, table(headings, rows.slice(offset, offset + size).map(cells), title));
  }
  render(); return node;
}
