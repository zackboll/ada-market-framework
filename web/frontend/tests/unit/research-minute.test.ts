// SPDX-License-Identifier: Apache-2.0
import assert from 'node:assert/strict';
import test from 'node:test';
import { decodeMinuteConfiguration, decodeMinutePage, decodeMinuteSettings, decodeMinuteSummary, type MinutePrice } from '../../src/api/research-minute-contracts.ts';
import { emptySlots } from '../../src/charts/chart-values.ts';
import { minuteAxis, time } from '../../src/charts/research-charts.ts';
import { minuteMarkers } from '../../src/charts/research-minute-chart.ts';
import { describeGap } from '../../src/components/research-minute-result.ts';
import { audit, tick } from '../research-minute-controls.ts';
import { checkAttempt } from '../../src/api/research-minute-checks.ts';
import { at, buy, configuration, day, documents, envelope as page, hash, id, key, points as all, sell, session, settings } from '../research-minute-sample.ts';

const summary = decodeMinuteSummary(documents.summary, { id, hash }, decodeMinuteConfiguration(configuration));

test('minute settings are whole UTC minutes of schema 2 and never daily settings', () => {
  assert.equal(decodeMinuteSettings(settings, 1).replay_end, at(4));
  for (const change of [{ schema_version: 1 }, { replay_start: day }, { replay_end: `${day}T14:34:30Z` }, { evaluation_start: at(5) }, { sessions_per_year: 0 },
    { series: [] }, { series: [2] }, { availability_cutoff: at(5) }, { periods_per_year: 252 }]) assert.throws(() => decodeMinuteSettings({ ...settings, ...change }, 1));
  assert.throws(() => decodeMinuteSettings(settings, 1, { replay_start: at(1), replay_end: at(4) }));
  assert.equal(decodeMinuteConfiguration(configuration).size.releases, 5);
  for (const change of [{ schema_version: 1 }, { mode: 'daily' }, { approved_series: [{ ...key, timeframe: '1Day' }] }, { availability_cutoff: at(4) },
    { size: { releases: 5, warmup_releases: 1, slots: 6, runnable: true } }, { size: { releases: 5000, warmup_releases: 1, slots: 5000, runnable: true } }]) {
    assert.throws(() => decodeMinuteConfiguration({ ...configuration, ...change }));
  }
});

test('execution pages accept only strictly later openings of the requested run', () => {
  const q = { after: 0, slot: 0 };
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
  const point = (n: number, more: object) => ({ ...all[n - 1]!, ...more }), q = { after: 0, slot: 0 };
  assert.equal(decodeMinutePage(page(all, 4), 'equity', summary, q).rows.length, 4);
  for (const rows of [all.slice(1), all.filter((_, i) => i !== 1), all.with(1, point(2, { sequence: 4 })), all.with(1, point(2, { available_at: at(4) })),
    all.with(0, point(1, { loss: '1.00000000' }))]) assert.throws(() => decodeMinutePage(page(rows, 4), 'equity', summary, q));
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

test('a complete run is accepted and every altered document of it is refused', () => {
  const found = audit(JSON.stringify(documents));
  assert.deepEqual(found.accepted, []);
  assert.ok(found.refused.length >= 60, String(found.refused.length));
});

test('adjusted and implied raw notionals round half ticks to even for either side', () => {
  const zero = '0.00000000', half = '0.50000000';
  // Price and notional in ticks. Each incorrect candidate still balances exactly.
  for (const [price, right, wrong] of [[1, 0, 1], [3, 2, 1], [5, 2, 3], [7, 4, 3], [4, 2, 1]] as const) {
    for (const side of ['buy', 'sell'] as const) {
      const buying = side === 'buy', target = buying ? half : zero, text = (n: number) => tick(zero, BigInt(n));
      const attempt = (notional: number, open = price, slip = 0) => ({ side, price: text(price), open: text(open), quantity: half,
        before: buying ? zero : half, after: target, notional: text(notional), slippage: text(slip), commission: zero,
        cash_before: text(20), cash_after: text(20 + (buying ? -notional : notional)), basis_before: zero,
        basis_after: buying ? text(notional) : zero, released_basis: zero, realized_pnl: buying ? zero : text(notional) });
      checkAttempt('fill', attempt(right), target);
      assert.throws(() => checkAttempt('fill', attempt(wrong), target));
      if (price === 4) {
        const raw = buying ? 3 : 5;
        checkAttempt('fill', attempt(2, raw), target);
        assert.throws(() => checkAttempt('fill', attempt(2, raw, 1), target));
      }
    }
  }
});

test('one tick either side of a half-share boundary is not a tie', () => {
  for (const [quantity, amount] of [['0.49999999', '0.00000000'], ['0.50000001', '0.00000001']] as const) {
    const fill = (notional: string) => ({ ...buy.attempt, side: 'buy' as const, open: '0.00000001', price: '0.00000001',
      cash_before: '100.00000000', basis_before: '0.00000000', released_basis: '0.00000000', realized_pnl: '0.00000000',
      quantity, after: quantity, notional, basis_after: notional, cash_after: notional === '0.00000000' ? '100.00000000' : '99.99999999' });
    checkAttempt('fill', fill(amount), quantity);
    assert.throws(() => checkAttempt('fill', fill(amount === '0.00000000' ? '0.00000001' : '0.00000000'), quantity));
  }
});

test('valuation times keep the seconds of any availability lag', () => {
  const shown = (label: string, lag: number) => minuteAxis.localization.timeFormatter((time(label) as number) + 60 + lag as never);
  assert.deepEqual([0, 1, 59, 60, 120].map(lag => shown(at(1), lag)), ['2024-01-02 14:32 UTC', '2024-01-02 14:32:01 UTC', '2024-01-02 14:32:59 UTC',
    '2024-01-02 14:33 UTC', '2024-01-02 14:34 UTC']);
  assert.equal(shown('1969-12-31T23:59:00Z', 0), '1970-01-01 00:00 UTC');
});

test('each gap has one empty slot, also at the Unix epoch', () => {
  assert.deepEqual(emptySlots([-60, 60]), [0]);
  assert.deepEqual(emptySlots([-600, -540, -60, 0, 60, 600]), [-480, 120]);
  assert.deepEqual(emptySlots([0, 60, 120]), []);
  assert.deepEqual(emptySlots([0, 180]), [60]);
  assert.deepEqual(emptySlots([]), []);
});
