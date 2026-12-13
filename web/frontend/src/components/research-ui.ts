// SPDX-License-Identifier: Apache-2.0
import type { SeriesIdentity } from '../api/history-contracts.ts';

const labels: Record<string, string> = {
  cash: 'Cash', buy_hold: 'Buy and hold', dual_sma: 'Dual SMA', rsi: 'RSI', replay_start: 'Replay start (warm-up begins)',
  evaluation_start: 'Evaluation start (financial periods begin)', replay_end: 'Replay end (inclusive)',
  commission_bps: 'Proportional commission (bps)', slippage_bps: 'Adverse slippage (bps)', realized_pnl: 'Realized P&L',
  unrealized_pnl: 'Unrealized P&L', net_profit: 'Net profit or loss', cagr: 'CAGR (ACT/365)', sharpe: 'Sharpe ratio',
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