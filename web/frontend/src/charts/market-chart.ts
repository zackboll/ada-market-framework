// SPDX-License-Identifier: Apache-2.0
import { CandlestickSeries, ColorType, CrosshairMode, HistogramSeries, createChart } from 'lightweight-charts';
import type { HistogramData, ISeriesApi, MouseEventParams, Time, UTCTimestamp } from 'lightweight-charts';
import { chartDate, compareDecimal } from '../api/contracts.ts';
import type { Bar } from '../api/contracts.ts';
import { chartNumber } from './chart-values.ts';

const rising = '#36c8a3';
const falling = '#f47b84';
const panel = '#101a2c';

function dateKey(time: Time): string {
  return typeof time === 'number' ? new Date(time * 1000).toISOString().slice(0, 10) : '';
}

function dayCoordinate(bar: Bar): UTCTimestamp {
  // Use UTC midnight seconds: TradingView BusinessDay uses Date.UTC, which
  // remaps years 0001–0099 to 1901–1999 and could merge two validated dates.
  return (Date.parse(chartDate(bar.timestamp) + 'T00:00:00Z') / 1000) as UTCTimestamp;
}

export function mountMarketChart(host: HTMLElement, onInspect: (bar: Bar) => void,
  onRange: (from: string, to: string) => void) {
  const chart = createChart(host, {
    autoSize: true, // TradingView owns and disconnects its ResizeObserver in remove().
    layout: {
      background: { type: ColorType.Solid, color: panel }, textColor: '#b8c7df',
      panes: { enableResize: true, separatorColor: '#34445f', separatorHoverColor: '#4d657e' },
      attributionLogo: false, // The persistent HTML footer supplies the NOTICE and attribution link.
    },
    grid: { vertLines: { color: '#21304a' }, horzLines: { color: '#21304a' } },
    rightPriceScale: { borderColor: '#3a4c68' },
    timeScale: { borderColor: '#3a4c68', rightOffset: 2, timeVisible: false },
    crosshair: { mode: CrosshairMode.Normal },
    localization: { dateFormat: 'yyyy-MM-dd' },
  });
  const price = chart.addSeries(CandlestickSeries, {
    upColor: rising, downColor: falling, wickUpColor: rising, wickDownColor: falling,
    borderVisible: false,
  }, 0);
  const time = chart.timeScale();
  let rows: readonly Bar[] = [];
  let byDate = new Map<string, Bar>();
  let volume: ISeriesApi<'Histogram'> | undefined;
  let volumes: HistogramData[] = [];
  let volumeHeight: number | undefined;

  function setVolume(visible: boolean) {
    if (visible && !volume) {
      volume = chart.addSeries(HistogramSeries, {
        priceFormat: { type: 'volume' }, lastValueVisible: false, priceLineVisible: false,
      }, 1);
      volume.setData(volumes);
      volume.priceScale().applyOptions({ scaleMargins: { top: 0.12, bottom: 0.04 } });
      chart.panes()[1]?.setHeight(volumeHeight ?? Math.round(host.clientHeight * 0.27));
    } else if (!visible && volume) {
      volumeHeight = chart.panes()[1]?.getHeight();
      chart.removeSeries(volume); // Removes the now-empty pane; the price series survives.
      volume = undefined;
    }
  }

  function inspect(event: MouseEventParams) {
    if (event.time !== undefined && event.point) {
      const bar = byDate.get(dateKey(event.time));
      if (bar) onInspect(bar);
    }
  }

  function reportRange() {
    const visible = time.getVisibleRange();
    if (visible) onRange(dateKey(visible.from), dateKey(visible.to));
    else onRange('', '');
  }

  function setBars(bars: readonly Bar[]) {
    rows = bars;
    byDate = new Map(bars.map(bar => [chartDate(bar.timestamp), bar]));
    volumes = bars.map(bar => ({
      time: dayCoordinate(bar), value: chartNumber(bar.volume, false),
      color: compareDecimal(bar.close, bar.open) >= 0 ? rising : falling,
    }));
    price.setData(bars.map(bar => ({
      time: dayCoordinate(bar), open: chartNumber(bar.open, true), high: chartNumber(bar.high, true),
      low: chartNumber(bar.low, true), close: chartNumber(bar.close, true),
    })));
    volume?.setData(volumes);
    if (bars.length) time.fitContent();
    reportRange();
  }

  function showRange(start: number) {
    const first = rows[start];
    const last = rows.at(-1);
    if (!first || !last || start === 0) time.fitContent();
    else time.setVisibleRange({ from: dayCoordinate(first), to: dayCoordinate(last) });
    reportRange();
  }

  chart.subscribeCrosshairMove(inspect);
  time.subscribeVisibleLogicalRangeChange(reportRange);
  setVolume(true);
  return {
    setBars, showRange, setVolume,
    dispose() {
      time.unsubscribeVisibleLogicalRangeChange(reportRange);
      chart.unsubscribeCrosshairMove(inspect);
      chart.remove();
    },
  };
}