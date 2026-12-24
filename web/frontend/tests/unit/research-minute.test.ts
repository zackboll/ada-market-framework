// SPDX-License-Identifier: Apache-2.0
import assert from 'node:assert/strict';
import test from 'node:test';
import { decodeMinuteConfiguration, decodeMinutePage, decodeMinuteSettings, type MinutePrice, type MinuteSummary } from '../../src/api/research-minute-contracts.ts';
import { minuteMarkers } from '../../src/charts/research-minute-chart.ts';
import { describeGap } from '../../src/components/research-minute-result.ts';

const id = `${'1'.repeat(32)}-1`, hash = 'f'.repeat(64), day = '2024-01-02', at = (m: number) => `${day}T14:3${m}:00Z`;
const key = { provider: 'synthetic', symbol: 'INVENTA', feed: 'synthetic', adjustment: 'raw', timeframe: '1Min', currency: 'USD', asof: day };
const settings = { schema_version: 2, series: [1], replay_start: at(0), evaluation_start: at(1), replay_end: at(4), missing_policy: 'complete',
  starting_capital: '100.00000000', maximum_target_quantity: '1.00000000', fixed_commission: '0.00000000', commission_bps: 0, slippage_bps: 0,
  sessions_per_year: 250, strategy: { type: 'cash', parameters: {} } };
const summary = { who: { id, hash }, releases: 5, warmup: 1, valuations: 4, sessions: 1, events: 2, lag: 0, positions: [{ key }],
  rule: { type: 'dual_sma' }, labels: settings } as unknown as MinuteSummary;
const page = (rows: unknown[], extent: number, more: object = {}) => ({ schema_version: 2, run_id: id, run_sha256: hash, after: 0, extent, slot: 0, series: null,
  disposition: null, rows, next_after: null, ...more });
const event = (n: number, side: string) => ({ index: n, sequence: 3 + n, day, interval: 1, slot: 1, opens_at: at(2 + n), disposition: 'fill',
  intent: { sequence: 1 + n, label: at(n), available_at: at(n + 1), target: side === 'buy' ? '1.00000000' : '0.00000000', delay_seconds: 60 },
  attempt: { side, quantity: '1.00000000', before: side === 'buy' ? '0.00000000' : '1.00000000', after: side === 'buy' ? '1.00000000' : '0.00000000',
    open: '10.00000000', price: '10.00000000', notional: '10.00000000', commission: '0.00000000', slippage: '0.00000000', cash_before: '100.00000000',
    cash_after: '90.00000000', basis_before: '0.00000000', basis_after: '10.00000000', released_basis: '0.00000000', realized_pnl: '0.00000000' } });

test('minute settings are whole UTC minutes of schema 2 and never daily settings', () => {
  assert.equal(decodeMinuteSettings(settings, 1).replay_end, at(4));
  for (const change of [{ schema_version: 1 }, { replay_start: day }, { replay_end: `${day}T14:34:30Z` }, { evaluation_start: at(5) }, { sessions_per_year: 0 },
    { series: [] }, { series: [2] }, { availability_cutoff: at(5) }, { periods_per_year: 252 }]) assert.throws(() => decodeMinuteSettings({ ...settings, ...change }, 1));
  assert.throws(() => decodeMinuteSettings(settings, 1, { replay_start: at(1), replay_end: at(4) }));
  const configuration = { schema_version: 2, mode: 'minute', instance: '1'.repeat(32), approved_series: [key], calendar: { calendar_id: 'c', timezone: 'UTC',
    from_date: day, through_date: day, intervals: 1, sha256: hash }, availability_lag_seconds: 0, availability_cutoff: at(5),
    limits: { series: 32, releases: 4096, slots: 131_072 }, settings, size: { releases: 5, warmup_releases: 1, slots: 5, runnable: true } };
  assert.equal(decodeMinuteConfiguration(configuration).size.releases, 5);
  for (const change of [{ schema_version: 1 }, { mode: 'daily' }, { approved_series: [{ ...key, timeframe: '1Day' }] }, { availability_cutoff: at(4) },
    { size: { releases: 5, warmup_releases: 1, slots: 6, runnable: true } }, { size: { releases: 5000, warmup_releases: 1, slots: 5000, runnable: true } }]) {
    assert.throws(() => decodeMinuteConfiguration({ ...configuration, ...change }));
  }
});

test('execution pages accept only strictly later openings of the requested run', () => {
  const buy = event(1, 'buy'), sell = event(2, 'sell'), q = { after: 0, slot: 0 };
  assert.equal(decodeMinutePage(page([buy, sell], 2), 'events', summary, q).rows[1]!.intent!.delay, 60);
  const altered: [string, unknown[]][] = [
    ['at availability', [{ ...buy, opens_at: at(2), intent: { ...buy.intent, delay_seconds: 0 } }, sell]],
    ['early', [{ ...buy, opens_at: at(1) }, sell]], ['late', [{ ...buy, opens_at: at(4) }, sell]],
    ['deferral as fill', [{ ...buy, attempt: { ...buy.attempt, after: '0.00000000' } }, sell]],
    ['fill as deferral', [{ ...buy, disposition: 'insufficient_cash' }, sell]], ['fill without a decision', [{ ...buy, intent: null }, sell]],
    ['order', [sell, buy]], ['missing row', [buy]], ['warm-up fill', [{ ...buy, sequence: 1 }, sell]]];
  for (const [name, rows] of altered) assert.throws(() => decodeMinutePage(page(rows, 2), 'events', summary, q), name);
  for (const more of [{ run_id: `${'1'.repeat(32)}-2` }, { run_sha256: '0'.repeat(64) }, { after: 1 }, { extent: 3 }, { slot: 1 }, { disposition: 'fill' },
    { next_after: 1 }, { schema_version: 1 }]) assert.throws(() => decodeMinutePage(page([buy, sell], 2, more), 'events', summary, q));
});

test('valuations follow evaluation and session clocks without holes', () => {
  const point = (n: number, more: object = {}) => ({ index: n, sequence: n + 1, day, interval: 1, label: at(n), available_at: at(n + 1), equity: '100.00000000',
    cash: '100.00000000', invested: '0.00000000', stale_held: 0, stale_flat: 0, change: '0.00000000', period_return: '0.0E+00', peak_evaluation: 0,
    loss: '0.00000000', drawdown: '0.0E+00', ...more });
  const all = [1, 2, 3, 4].map(n => point(n)), q = { after: 0, slot: 0 };
  assert.equal(decodeMinutePage(page(all, 4), 'equity', summary, q).rows.length, 4);
  for (const rows of [all.slice(1), all.filter((_, i) => i !== 1), all.with(1, point(2, { sequence: 4 })), all.with(1, point(2, { available_at: at(4) })),
    all.with(3, point(4, { loss: '1.00000000' }))]) assert.throws(() => decodeMinutePage(page(rows, 4), 'equity', summary, q));
  const session = point(4, { index: 1, first_evaluation: 1, last_evaluation: 4, count: 4, any_stale: false });
  assert.equal(decodeMinutePage(page([session], 1), 'sessions', summary, q).rows[0]!.count, 4);
  for (const change of [{ count: 3 }, { first_evaluation: 2 }, { sequence: 4 }]) assert.throws(() => decodeMinutePage(page([{ ...session, ...change }], 1), 'sessions', summary, q));
});

test('only fills are arrows, at their own minute; gaps name breaks and absent minutes', () => {
  const bar = (index: number, minute: number, more: object = {}) => ({ index, day, interval: 1, warmup: false, decision: null, event: null,
    bar: { timestamp: at(minute) }, ...more }) as unknown as MinutePrice;
  const rows = [bar(1, 0, { decision: '1.00000000' }), bar(2, 1, { decision: '1.00000000', event: { index: 1, side: 'buy', disposition: 'insufficient_cash' } }),
    bar(3, 2, { event: { index: 2, side: 'buy', disposition: 'fill' } }), bar(4, 3, { event: { index: 3, side: 'sell', disposition: 'fill' } })];
  const seconds = (m: number) => Date.parse(at(m)) / 1000;
  assert.deepEqual(minuteMarkers(rows, false).map(m => [m.time, m.shape, m.position, m.text]), [[seconds(1), 'square', 'aboveBar', 'No cash'],
    [seconds(2), 'arrowUp', 'belowBar', 'Buy'], [seconds(3), 'arrowDown', 'aboveBar', 'Sell']]);
  assert.deepEqual(minuteMarkers(rows, true).filter(m => m.shape === 'circle').map(m => m.time), [seconds(0)]);
  assert.equal(describeGap(bar(1, 0), bar(2, 1)), '');
  assert.equal(describeGap(bar(1, 0), bar(3, 2)), '1 scheduled minute without an observation');
  assert.equal(describeGap(bar(1, 0), bar(2, 5)), '4 unscheduled minutes (break)');
  assert.equal(describeGap(bar(1, 0), bar(2, 1, { day: '2024-01-03' })), 'a new session');
});
