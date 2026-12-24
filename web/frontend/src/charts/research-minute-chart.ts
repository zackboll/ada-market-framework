// SPDX-License-Identifier: Apache-2.0
import type { SeriesMarker, Time } from 'lightweight-charts';
import type { MinutePrice, MinuteSummary } from '../api/research-minute-contracts.ts';
import { minuteText } from './chart-values.ts';
import { candleChart, time } from './research-charts.ts';

export const markerColors = { buy: '#00e5a8', sell: '#ff5c8a', deferred: '#ffb347', decision: '#b9a7ff' } as const;

// Fills are arrows at the minute whose opening executed them. A refused attempt
// is a square and never an arrow. A decision is a circle on the bar it was made
// from, drawn only where the target changes.
export function minuteMarkers(rows: readonly MinutePrice[], decisions: boolean): SeriesMarker<Time>[] {
  let target: string | null = null;
  return rows.flatMap(row => {
    const at = time(row.bar.timestamp), result: SeriesMarker<Time>[] = [];
    if (row.event?.disposition === 'fill') {
      const buy = row.event.side === 'buy';
      result.push({ time: at, text: buy ? 'Buy' : 'Sell', color: buy ? markerColors.buy : markerColors.sell,
        shape: buy ? 'arrowUp' : 'arrowDown', position: buy ? 'belowBar' : 'aboveBar' });
    } else if (row.event) result.push({ time: at, text: 'No cash', color: markerColors.deferred, shape: 'square', position: 'aboveBar' });
    if (row.decision !== null && row.decision !== target) {
      target = row.decision;
      if (decisions) result.push({ time: at, color: markerColors.decision, shape: 'circle', position: 'inBar', size: 0.6 });
    }
    return result;
  });
}

export function minuteChart(node: HTMLElement, summary: MinuteSummary, rows: MinutePrice[], decisions: boolean,
  inspect: (row: MinutePrice) => void, choose: (row: MinutePrice) => void, range: (text: string) => void) {
  const slots = rows.flatMap((row, i) => {
    const after = i && (time(rows[i - 1]!.bar.timestamp) as number) + 60;
    return after && after < (time(row.bar.timestamp) as number) ? [after as Time] : [];
  });
  const view = candleChart(node, summary.rule, rows.map(row => ({ ...row, time: time(row.bar.timestamp) })), minuteMarkers(rows, decisions), true, slots);
  const index = new Map(rows.map(row => [time(row.bar.timestamp), row])), axis = view.api.timeScale();
  let pointed: MinutePrice | undefined, down = { x: 0, y: 0 };
  view.api.subscribeCrosshairMove(event => {
    pointed = event.time === undefined || !event.point ? undefined : index.get(event.time);
    if (pointed) inspect(pointed);
  });
  // The library drops a click that soon follows one elsewhere on the chart, so
  // clicks are read from the page. A drag is not a click.
  const listeners = new AbortController(), { signal } = listeners;
  node.addEventListener('pointerdown', event => { down = { x: event.clientX, y: event.clientY }; }, { signal, capture: true });
  node.addEventListener('click', event => {
    if (pointed && Math.abs(event.clientX - down.x) + Math.abs(event.clientY - down.y) < 5) choose(pointed);
  }, { signal });
  const report = () => {
    const visible = axis.getVisibleRange();
    range(visible ? `${minuteText(visible.from)} — ${minuteText(visible.to)} UTC` : 'No visible minutes');
  };
  axis.subscribeVisibleLogicalRangeChange(report);
  if (rows.length) axis.fitContent();
  report();
  return { volume: view.volume, remove: () => { listeners.abort(); view.remove(); }, decisions: (show: boolean) => view.marks.setMarkers(minuteMarkers(rows, show)) };
}
