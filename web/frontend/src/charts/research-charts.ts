// SPDX-License-Identifier: Apache-2.0
import { CandlestickSeries, ColorType, createChart, createSeriesMarkers, HistogramSeries, LineSeries, LineStyle } from 'lightweight-charts';
import type { CandlestickData, IChartApi, MouseEventParams, SeriesMarker, TickMarkType, Time, WhitespaceData } from 'lightweight-charts';
import { minuteText, minuteTick } from './chart-values.ts';
import { chartCoordinate as coord } from '../api/research-contracts.ts';
import type { EquityRow, PriceRow, Summary } from '../api/research-contracts.ts';

export function chart(node: HTMLElement, intraday = false) {
  return createChart(node, { autoSize: true, layout: { background: { type: ColorType.Solid, color: '#142237' },
    textColor: '#d8e6fb', attributionLogo: true }, grid: { vertLines: { color: '#293c54' }, horzLines: { color: '#293c54' } },
    timeScale: { timeVisible: intraday, secondsVisible: false }, localization: { locale: 'en-US' } });
}
export function time(stamp: string): Time { return (Date.parse(stamp) / 1000) as Time; }
export function selected<T>(api: IChartApi, rows: Map<Time, T>, inspect: (row: T) => void) {
  api.subscribeCrosshairMove((event: MouseEventParams<Time>) => {
    if (event.time !== undefined) {
      const row = rows.get(event.time);
      if (row) inspect(row);
    }
  });
}
// Exact UTC minutes, independent of the browser's time zone.
export const minuteAxis = { localization: { timeFormatter: (point: Time) => minuteText(point) + ' UTC' },
  timeScale: { timeVisible: true, minBarSpacing: 0.05, tickMarkFormatter: (point: Time, type: TickMarkType) => minuteTick(point, type) } };
export type CurveRow = Pick<EquityRow, 'available' | 'equity' | 'cash' | 'invested' | 'drawdown' | 'stale'>;
export function equityCharts<T extends CurveRow>(valueNode: HTMLElement, lossNode: HTMLElement,
  summary: Pick<Summary, 'capital' | 'opens'>, rows: T[], inspect: (row: T) => void, minute = false) {
  const points = rows.map(row => ({ time: time(row.available), equity: coord(row.equity), cash: coord(row.cash),
    invested: coord(row.invested), drawdown: 100 * coord(row.drawdown), stale: row.stale !== 0 }));
  const starting = coord(summary.capital);
  const opening = summary.opens ? time(summary.opens) : undefined;
  const value = chart(valueNode, true);
  let loss: IChartApi | undefined;
  try {
    loss = chart(lossNode, true);
    if (minute) for (const item of [value, loss]) item.applyOptions(minuteAxis);
    const equity = value.addSeries(LineSeries, { title: 'Equity', color: '#82d6ff' });
    const cash = value.addSeries(LineSeries, { title: 'Cash', color: '#89dcad' });
    const invested = value.addSeries(LineSeries, { title: 'Invested', color: '#ffd182' });
    const dd = loss.addSeries(LineSeries, { title: 'Drawdown %', color: '#ff8b9e',
      priceFormat: { type: 'custom', formatter: (n: number) => `${n.toFixed(3)}%` } });
    equity.createPriceLine({ price: starting, title: 'Initial capital', color: '#a8a7ec', lineStyle: LineStyle.Dotted });
    equity.setData([...(opening === undefined ? [] : [{ time: opening, value: starting }]),
      ...points.map(p => ({ time: p.time, value: p.equity, color: p.stale ? '#ffd182' : '#82d6ff' }))]);
    cash.setData(points.map(p => ({ time: p.time, value: p.cash })));
    invested.setData(points.map(p => ({ time: p.time, value: p.invested })));
    dd.setData([...(opening === undefined ? [] : [{ time: opening, value: 0 }]),
      ...points.map(p => ({ time: p.time, value: p.drawdown }))]);
    createSeriesMarkers(equity, points.filter(p => p.stale).map(p => ({ time: p.time, shape: 'circle',
      position: 'inBar', color: '#ffd182' })));
    const index = new Map(rows.map(row => [time(row.available), row]));
    selected(value, index, inspect);
    selected(loss, index, inspect);
    if (points.length) { value.timeScale().fitContent(); loss.timeScale().fitContent(); }
    const drawdownChart = loss;
    let syncing = false;
    function synchronize(from: IChartApi, to: IChartApi) {
      from.timeScale().subscribeVisibleLogicalRangeChange(range => {
        if (range && !syncing && points.length) {
          syncing = true;
          try { to.timeScale().setVisibleLogicalRange(range); } finally { syncing = false; }
        }
      });
    }
    synchronize(value, drawdownChart);
    synchronize(drawdownChart, value);
    return { cash: (visible: boolean) => cash.applyOptions({ visible }),
      invested: (visible: boolean) => invested.applyOptions({ visible }),
      remove: () => { value.remove(); drawdownChart.remove(); } };
  } catch (error) {
    value.remove(); loss?.remove(); throw error;
  }
}

interface Candle { time: Time; bar: PriceRow['bar']; fast: string | null; slow: string | null; warmup: boolean }
type Rule = Summary['rule'];

// Candles, volume and the configured indicators of one instrument. `slots`
// are empty times without a price that make a jump visible.
export function candleChart(node: HTMLElement, rule: Rule, rows: Candle[], markers: SeriesMarker<Time>[], minute = false, slots: Time[] = []) {
  const points = rows.map(({ time, bar, fast, slow, warmup }) => ({ time, open: coord(bar.open), high: coord(bar.high), low: coord(bar.low),
    close: coord(bar.close), volume: coord(bar.volume), fast: fast === null ? null : coord(fast), slow: slow === null ? null : coord(slow), warmup }));
  const api = chart(node, minute);
  try {
    if (minute) api.applyOptions(minuteAxis);
    const candles = api.addSeries(CandlestickSeries, { upColor: '#8bd4ad', downColor: '#f68b9a', borderVisible: false,
      wickUpColor: '#8bd4ad', wickDownColor: '#f68b9a', priceFormat: { type: 'price', precision: 8, minMove: 1e-8 } });
    const items: (CandlestickData | WhitespaceData)[] = points.map(p => ({ time: p.time, open: p.open, high: p.high, low: p.low, close: p.close,
      ...(p.warmup && { color: '#8395aa', wickColor: '#8395aa' }) }));
    candles.setData(slots.length ? [...items, ...slots.map(time => ({ time }))].sort((a, b) => Number(a.time) - Number(b.time)) : items);
    // Markers below a bar stay clear of the volume histogram.
    if (minute) candles.priceScale().applyOptions({ scaleMargins: { top: .1, bottom: .3 } });
    const volume = api.addSeries(HistogramSeries, { title: 'Volume', color: '#526989', priceFormat: { type: 'volume' }, priceScaleId: '' });
    volume.priceScale().applyOptions({ scaleMargins: { top: .81, bottom: 0 } });
    volume.setData(points.map(p => ({ time: p.time, value: p.volume })));
    if (rule.type === 'dual_sma') {
      for (const [key, period, color] of [['fast', rule.parameters.fast_period, '#ffd182'], ['slow', rule.parameters.slow_period, '#82d6ff']] as const) {
        const line = api.addSeries(LineSeries, { title: `SMA ${period}`, color, lineWidth: 1 });
        line.setData(points.map(p => p[key] === null ? { time: p.time } : { time: p.time, value: p[key] }));
      }
    } else if (rule.type === 'rsi') {
      const line = api.addSeries(LineSeries, { title: `RSI ${rule.parameters.period}`, color: '#82d6ff',
        autoscaleInfoProvider: () => ({ priceRange: { minValue: 0, maxValue: 100 } }) }, 1);
      line.setData(points.map(p => p.fast === null ? { time: p.time } : { time: p.time, value: p.fast }));
      line.createPriceLine({ price: coord(rule.parameters.entry_threshold!), title: 'Entry', color: '#89dcad' });
      line.createPriceLine({ price: coord(rule.parameters.exit_threshold!), title: 'Exit', color: '#ff8b9e' });
    }
    const marks = createSeriesMarkers(candles, markers);
    return { api, marks, volume: (visible: boolean) => volume.applyOptions({ visible }), remove: () => api.remove() };
  } catch (error) { api.remove(); throw error; }
}

export function priceChart(node: HTMLElement, summary: Summary, rows: PriceRow[], inspect: (row: PriceRow) => void) {
  const view = candleChart(node, summary.rule, rows.map(row => ({ ...row, time: row.date })), rows.flatMap(p => p.fill ? [{ time: p.date,
    text: p.fill[1] === 'buy' ? 'Buy' : 'Sell', color: p.fill[1] === 'buy' ? '#8bd4ad' : '#f68b9a',
    shape: p.fill[1] === 'buy' ? 'arrowUp' as const : 'arrowDown' as const, position: p.fill[1] === 'buy' ? 'belowBar' as const : 'aboveBar' as const }] : []));
  selected(view.api, new Map(rows.map(row => [row.date as Time, row])), inspect);
  if (rows.length) view.api.timeScale().fitContent();
  return { volume: view.volume, remove: view.remove };
}
