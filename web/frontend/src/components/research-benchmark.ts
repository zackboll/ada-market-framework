// SPDX-License-Identifier: Apache-2.0
// The benchmark part of the intraday settings form.
import type { SeriesIdentity } from '../api/history-contracts.ts';
import type { Benchmark } from '../api/research-comparison-contracts.ts';
import { el, identity, live, select } from './research-ui.ts';

const policies = [['none', 'No benchmark'], ['cash', 'Cash'], ['fixed_shares', 'Buy and hold — fixed shares'], ['allocated_capital', 'Buy and hold — allocated capital']] as const;
export const policyNames = Object.fromEntries(policies) as Record<(typeof policies)[number][0], string>;
// Basis points as a percentage, by moving the decimal point only.
export const bpsPercent = (bps: number) => `${Math.floor(bps / 100)}.${String(bps % 100).padStart(2, '0')}%`;
export function describeBenchmark(b: Benchmark | undefined, approved: readonly SeriesIdentity[]): string {
  if (!b) return policyNames.none;
  if (b.mode === 'cash') return 'Cash, without interest';
  return `${policyNames[b.mode]}: ${b.mode === 'fixed_shares' ? `${b.shares} shares` : `${b.allocation_bps} bps (${bpsPercent(b.allocation_bps)}) of starting capital`} of ${identity(approved[b.series - 1]!)}`;
}

export function benchmarkFields(approved: readonly SeriesIdentity[], selected: readonly number[]) {
  const node = el('fieldset'), parts = el('div'), help = el('p'), note = live(); parts.className = 'grid';
  const policy = select('Benchmark policy', policies, () => show());
  const instrument = select('Benchmark instrument', [], () => { note.textContent = ''; });
  const input = (title: string, value: string, length: number) => {
    const field = el('label', title), control = el('input'); control.value = value; control.maxLength = length; control.inputMode = 'decimal'; control.required = true;
    field.append(control); return { field, control };
  };
  const shares = input('Benchmark shares', '1.00000000', 19), allocation = input('Benchmark allocation (bps)', '10000', 5), share = el('span');
  allocation.field.append(share);
  const allocated = () => { const text = allocation.control.value; share.textContent = /^\d{1,5}$/.test(text) && Number(text) <= 10_000 ? `= ${bpsPercent(Number(text))} of starting capital` : 'Enter 0 to 10000'; };
  allocation.control.addEventListener('input', allocated); allocated();
  function offer(ids: readonly number[]) {
    const { control } = instrument, chosen = control.value;
    control.replaceChildren(new Option('Choose an instrument', ''), ...ids.map(id => new Option(identity(approved[id - 1]!), String(id))));
    control.value = ids.includes(Number(chosen)) ? chosen : '';
    // Never replaced by another instrument without a choice.
    if (chosen && !control.value && policy.control.value !== 'cash' && policy.control.value !== 'none') {
      note.textContent = 'The benchmark instrument is no longer included. Choose another one, or No benchmark.';
    }
  }
  const texts: Record<string, string> = { none: 'The run shows the strategy alone.', cash: 'Holds the starting capital. No purchase, no costs, no interest.',
    fixed_shares: 'Buys this quantity once. It may not exceed the maximum target quantity.',
    allocated_capital: 'Buys once. The quantity is the largest that this share of the original capital can pay for, costs included, at the first completed evaluation close. '
      + 'The purchase executes at a later opening, whose price may differ.' };
  function show() {
    const kind = policy.control.value;
    parts.replaceChildren(policy.field, ...(kind === 'fixed_shares' ? [instrument.field, shares.field] : kind === 'allocated_capital' ? [instrument.field, allocation.field] : []));
    help.textContent = texts[kind]!; note.textContent = '';
  }
  offer(selected); show();
  node.append(el('legend', 'Benchmark'), parts, note, help, el('p', 'The benchmark has the capital, costs, execution rule, availability and sessions per year of the strategy. '
    + 'It is a simulated price return without dividends, corporate actions or interest.'));
  return { node, series: offer, read(): { benchmark?: unknown } {
    const mode = policy.control.value, series = Number(instrument.control.value);
    return mode === 'none' ? {} : { benchmark: mode === 'cash' ? { mode } : mode === 'fixed_shares' ? { mode, series, shares: shares.control.value }
      : { mode, series, allocation_bps: /^\d+$/.test(allocation.control.value) ? Number(allocation.control.value) : NaN } };
  } };
}
