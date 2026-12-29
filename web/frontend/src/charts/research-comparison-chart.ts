// SPDX-License-Identifier: Apache-2.0
// Synchronized charts of the paired observations. Every line has one item per
// observation, so a logical position means the same moment in all of them.
import { createSeriesMarkers, LineSeries, LineStyle } from 'lightweight-charts';
import type { AutoscaleInfo, IChartApi, IPriceLine, LineData, SeriesMarker, Time, WhitespaceData } from 'lightweight-charts';
import type { Comparison, Pair, PairedClock } from '../api/research-comparison-contracts.ts';
import { chartCoordinate as coord } from '../api/research-contracts.ts';
import type { MinuteSummary } from '../api/research-minute-contracts.ts';
import { chart, minuteAxis, time } from './research-charts.ts';

export const pairColors = { strategy: '#82d6ff', benchmark: '#c9a0ff', relative: '#f0f4fa', stale: '#ffd182' } as const;
export const presentations = {
  relative_wealth: { title: 'Relative wealth', reference: 1, percent: false }, cumulative_return: { title: 'Cumulative relative return', reference: 0, percent: true },
  active_return: { title: 'Period active return', reference: 0, percent: true }, relative_drawdown: { title: 'Relative drawdown', reference: 0, percent: true },
} as const;
export type Presentation = keyof typeof presentations;
export interface ChartChoices { normalized: boolean; strategy: boolean; benchmark: boolean; capital: boolean; relative: Presentation }

// The library joins the neighbors of an empty item. The stroke after a point
// has the color of that point, so the last one before a hole hides the bridge.
export function gapped(items: readonly { time: Time; value: number | null }[]): (LineData | WhitespaceData)[] {
  return items.map((item, i) => item.value === null ? { time: item.time }
    : { time: item.time, value: item.value, ...(items[i + 1]?.value === null && { color: 'transparent' }) });
}
// Points without a neighbor have no stroke at all and need a mark.
export const lonely = (items: readonly { value: number | null }[], i: number) => items[i]!.value !== null && (items[i - 1]?.value ?? null) === null && (items[i + 1]?.value ?? null) === null;

export function comparisonCharts(nodes: { equity: HTMLElement; drawdown: HTMLElement; relative: HTMLElement }, summary: MinuteSummary, comparison: Comparison,
  clock: PairedClock, rows: readonly Pair[], choices: ChartChoices, inspect: (row: Pair) => void) {
  const times = rows.map(r => time(r.available)), opening = time(summary.opens), capital = coord(summary.capital), made: IChartApi[] = [];
  const line = (first: number | null, value: (row: Pair) => number | null) => [{ time: opening, value: first }, ...rows.map((r, i) => ({ time: times[i]!, value: value(r) }))];
  const percentage = { type: 'custom' as const, minMove: 1e-6, formatter: (n: number) => `${n.toFixed(4)}%` }, plain = { type: 'price' as const, precision: 8, minMove: 1e-8 };
  try {
    const create = (node: HTMLElement) => { const api = chart(node, true); made.push(api); api.applyOptions(minuteAxis); api.timeScale().applyOptions({ lockVisibleTimeRangeOnResize: true }); return api; };
    const value = create(nodes.equity), loss = create(nodes.drawdown), ratio = create(nodes.relative);
    // A drawdown lies between -100% and zero, and so does its axis.
    const falling = { priceFormat: percentage, autoscaleInfoProvider: (original: () => AutoscaleInfo | null) => {
      const found = original(); return found?.priceRange ? { ...found, priceRange: { minValue: found.priceRange.minValue, maxValue: 0 } } : found; } };
    const styles = { strategy: { color: pairColors.strategy, lineWidth: 2 }, benchmark: { color: pairColors.benchmark, lineWidth: 2, lineStyle: LineStyle.Dashed } } as const;
    const equity = { strategy: value.addSeries(LineSeries, { ...styles.strategy, title: 'Strategy' }), benchmark: value.addSeries(LineSeries, { ...styles.benchmark, title: 'Benchmark' }) };
    const drawdown = { strategy: loss.addSeries(LineSeries, { ...styles.strategy, ...falling, title: 'Strategy' }), benchmark: loss.addSeries(LineSeries, { ...styles.benchmark, ...falling, title: 'Benchmark' }) };
    loss.priceScale('right').applyOptions({ scaleMargins: { top: .2, bottom: .25 } });
    ratio.priceScale('right').applyOptions({ scaleMargins: { top: .2, bottom: .2 } });
    const relative = ratio.addSeries(LineSeries, { color: pairColors.relative, lineWidth: 2 }), marks = createSeriesMarkers(relative, [], { autoScale: false });
    const wealth = { strategy: 'strategy_wealth', benchmark: 'benchmark_wealth' } as const, sides = ['strategy', 'benchmark'] as const;
    let base: IPriceLine | undefined, reference: IPriceLine | undefined;

    function show() {
      const { normalized } = choices, start = normalized ? 1 : capital;
      if (base) equity.strategy.removePriceLine(base);
      base = choices.capital ? equity.strategy.createPriceLine({ price: start, title: 'Starting capital', color: '#a8a7ec', lineStyle: LineStyle.Dotted }) : undefined;
      for (const side of sides) {
        equity[side].setData(gapped(line(start, r => coord(normalized ? r[wealth[side]] : r[side].equity))));
        for (const item of [equity[side], drawdown[side]]) item.applyOptions({ visible: choices[side] });
        equity[side].applyOptions({ priceFormat: normalized ? { ...plain, precision: 6, minMove: 1e-6 } : { ...plain, precision: 2, minMove: 1e-2 } });
      }
      const key = choices.relative, { title, reference: level, percent } = presentations[key], factor = percent ? 100 : 1;
      const items = line(key === 'active_return' ? null : level, r => r[key] === null ? null : factor * coord(r[key]));
      relative.applyOptions({ title, priceFormat: percent ? percentage : { ...plain, precision: 6, minMove: 1e-6 } });
      relative.setData(gapped(items));
      if (reference) relative.removePriceLine(reference);
      reference = relative.createPriceLine({ price: level, title: percent ? 'Zero' : 'Equal wealth', color: '#a8a7ec', lineStyle: LineStyle.Dotted });
      const { peak, trough, recovery } = comparison.relative[clock].drawdown, circle = { shape: 'circle', color: pairColors.relative } as const;
      const named = new Map<number, string>(key === 'active_return' || trough === null ? [] : [[peak!, 'Peak'], [trough, 'Trough'], ...(recovery === null ? [] : [[recovery, 'Recovery']] as [number, string][])]);
      marks.setMarkers(items.flatMap((item, i): SeriesMarker<Time>[] => {
        const text = item.value === null ? undefined : named.get(i ? rows[i - 1]!.last : 0);
        return text ? [{ ...circle, time: item.time, text, position: text === 'Trough' ? 'belowBar' : 'aboveBar' }]
          : lonely(items, i) ? [{ ...circle, time: item.time, position: 'inBar', size: 0.5 }] : [];
      }));
    }
    for (const side of sides) {
      drawdown[side].setData(gapped(line(0, r => 100 * coord(r[side].drawdown))));
      createSeriesMarkers(equity[side], rows.flatMap((r, i) => r[side].stale ? [{ time: times[i]!, shape: 'circle' as const, position: 'inBar' as const, color: pairColors.stale, size: 0.6 }] : []));
      const low = (side === 'strategy' ? summary : comparison).performance[clock].drawdown.trough?.evaluation, at = rows.findIndex(r => r.last === low);
      if (at >= 0) createSeriesMarkers(drawdown[side], [{ time: times[at]!, shape: 'circle', position: side === 'strategy' ? 'belowBar' : 'aboveBar', color: pairColors[side], size: 0.7, text: `${side === 'strategy' ? 'Strategy' : 'Benchmark'} trough` }], { autoScale: false });
    }
    show();

    const index = new Map(rows.map((row, i) => [times[i]!, row]));
    // Points the other charts at the same observation.
    const select = (row: Pair, from?: IChartApi) => {
      const at = time(row.available), key = choices.relative, { percent, reference: level } = presentations[key];
      const targets = [[value, coord(choices.normalized ? row.strategy_wealth : row.strategy.equity), equity.strategy], [loss, 100 * coord(row.strategy.drawdown), drawdown.strategy],
        [ratio, row[key] === null ? level : (percent ? 100 : 1) * coord(row[key]), relative]] as const;
      for (const [api, price, series] of targets) if (api !== from) api.setCrosshairPosition(price, at, series);
    };
    for (const api of made) {
      // Positions set by `select` have no source event and must not come back.
      api.subscribeCrosshairMove(event => {
        const row = event.time === undefined || !event.sourceEvent ? undefined : index.get(event.time);
        if (row) { inspect(row); select(row, api); }
      });
    }
    let syncing = false;
    for (const from of made) from.timeScale().subscribeVisibleLogicalRangeChange(range => {
      if (!range || syncing) return;
      syncing = true;
      try { for (const to of made) if (to !== from) to.timeScale().setVisibleLogicalRange(range); } finally { syncing = false; }
    });
    for (const api of made) api.timeScale().fitContent();
    return { show, select: (row: Pair) => select(row), fit: () => made[0]!.timeScale().fitContent(), remove: () => { for (const api of made) api.remove(); } };
  } catch (error) { for (const api of made) api.remove(); throw error; }
}
