// SPDX-License-Identifier: Apache-2.0
import { CandlestickSeries, ColorType, CrosshairMode, HistogramSeries, LineSeries, TickMarkType, createChart } from 'lightweight-charts';
import type { CandlestickData, HistogramData, ISeriesApi, MouseEventParams, Time, UTCTimestamp, WhitespaceData } from 'lightweight-charts';
import { chartDate, compareDecimal } from '../api/contracts.ts';
import type { Bar } from '../api/contracts.ts';
import type { Indicator } from '../api/analysis.ts';
import { minuteSeconds } from '../api/minute-contracts.ts';
import { chartNumber } from './chart-values.ts';

const rising = '#36c8a3';
const falling = '#f47b84';
const panel = '#101a2c';
const averages = ['#ffd166', '#6ad5ff', '#ff8cca', '#bcf077'];

export function studyColors(study: Indicator, all: readonly Indicator[]) {
  switch (study.kind) {
    case 'b': return ['#bf9aff', '#b399ff', '#988ae8'];
    case 'r': return ['#d2a1ff'];
    case 'a': return ['#65dec7'];
    case 'm': return ['#6ad5ff', '#ffba65', '#718aaf'];
    default: return [averages[all.filter(s => s.kind === 's' || s.kind === 'e').indexOf(study)]!];
  }
}

function dateKey(time: Time): string {
  return typeof time === 'number' ? new Date(time * 1000).toISOString().slice(0, 10) : '';
}

function dayCoordinate(bar: Bar): UTCTimestamp {
  // Use UTC midnight seconds: TradingView BusinessDay uses Date.UTC, which
  // remaps years 0001–0099 to 1901–1999 and could merge two validated dates.
  return (Date.parse(chartDate(bar.timestamp) + 'T00:00:00Z') / 1000) as UTCTimestamp;
}

// All parts come from the UTC ISO text. The library's default tick formatter
// goes through a local Date, which shifts labels in a skipped DST hour.
function minuteText(time: Time): string {
  return typeof time === 'number' ? new Date(time * 1000).toISOString().slice(0, 16).replace('T', ' ') : '';
}

function minuteTick(time: Time, type: TickMarkType): string {
  const text = minuteText(time);
  switch (type) {
    case TickMarkType.Year: return text.slice(0, 4);
    case TickMarkType.Month: return text.slice(0, 7);
    case TickMarkType.DayOfMonth: return text.slice(5, 10);
    default: return text.slice(11);
  }
}

export function mountMarketChart(host: HTMLElement, onInspect: (bar: Bar) => void,
  onRange: (from: string, to: string) => void) {
  let minutes = false; // Whether the current rows are one-minute rather than daily.
  const coordinate = (bar: Bar) => minutes ? minuteSeconds(bar.timestamp) as UTCTimestamp : dayCoordinate(bar);
  const chart = createChart(host, {
    autoSize: true, // TradingView owns and disconnects its ResizeObserver in remove().
    layout: {
      background: { type: ColorType.Solid, color: panel }, textColor: '#b8c7df',
      panes: { enableResize: true, separatorColor: '#34445f', separatorHoverColor: '#4d657e' },
      attributionLogo: false, // The persistent HTML footer supplies the NOTICE and attribution link.
    },
    grid: { vertLines: { color: '#21304a' }, horzLines: { color: '#21304a' } },
    rightPriceScale: { borderColor: '#3a4c68' },
    timeScale: { borderColor: '#3a4c68', rightOffset: 2, timeVisible: false, secondsVisible: false,
      tickMarkFormatter: (point: Time, type: TickMarkType) => minutes ? minuteTick(point, type) : null },
    crosshair: { mode: CrosshairMode.Normal },
    localization: { dateFormat: 'yyyy-MM-dd' },
  });
  const price = chart.addSeries(CandlestickSeries, {
    upColor: rising, downColor: falling, wickUpColor: rising, wickDownColor: falling,
    borderVisible: false,
  }, 0);
  const time = chart.timeScale();
  let rows: readonly Bar[] = [];
  let byTime = new Map<Time, Bar>();
  let volume: ISeriesApi<'Histogram'> | undefined;
  let volumes: HistogramData[] = [];
  let volumeHeight: number | undefined;
  let studies: readonly Indicator[] = [];
  const plotted = new Map<string, (ISeriesApi<'Line'> | ISeriesApi<'Histogram'>)[]>();

  function sizePanes() {
    const count = chart.panes().length;
    host.style.minHeight = count > 2 ? `${300 + (count - 1) * 140}px` : '';
  }

  function setVolume(visible: boolean) {
    if (visible && !volume) {
      volume = chart.addSeries(HistogramSeries, {
        priceFormat: { type: 'volume' }, lastValueVisible: false, priceLineVisible: false,
      }, chart.panes().length);
      const pane = volume.getPane();
      const afterPrice = price.getPane().paneIndex() + 1;
      if (pane.paneIndex() !== afterPrice) pane.moveTo(afterPrice);
      volume.setData(volumes);
      volume.priceScale().applyOptions({ scaleMargins: { top: 0.12, bottom: 0.04 } });
      pane.setHeight(volumeHeight ?? Math.round(host.clientHeight * 0.27));
    } else if (!visible && volume) {
      volumeHeight = volume.getPane().getHeight();
      chart.removeSeries(volume); // Removes the now-empty pane; the price series survives.
      volume = undefined;
    }
    sizePanes();
  }

  function showStudy(code: string, visible: boolean) {
    const active = plotted.get(code);
    const study = studies.find(s => s.code === code);
    if (active && !visible) {
      for (const series of active) chart.removeSeries(series);
      plotted.delete(code);
    } else if (visible && !active && study) {
      const { kind, outputs } = study;
      const separate = kind === 'm' || kind === 'r' || kind === 'a';
      const index = separate ? chart.panes().length : price.getPane().paneIndex();
      const colors = studyColors(study, studies);
      const group: (ISeriesApi<'Line'> | ISeriesApi<'Histogram'>)[] = [];
      for (const [i, output] of outputs.entries()) {
        if (output.name === 'standard_deviation') continue; // Inspector only, not a price.
        const options = { color: colors[i]!, lastValueVisible: false, priceLineVisible: false, priceScaleId: 'right' };
        const series = output.name === 'histogram' ? chart.addSeries(HistogramSeries, options, index)
          : chart.addSeries(LineSeries, { ...options, lineWidth: kind === 'b' ? 1 : 2,
            lineStyle: output.name === 'middle' ? 2 : 0,
            ...(kind === 'r' ? { autoscaleInfoProvider: () => ({ priceRange: { minValue: 0, maxValue: 100 } }) } : {}),
          }, index);
        group.push(series);
        series.setData(rows.map((bar, j) => {
          const time = coordinate(bar);
          const sample = output.values[j];
          return sample == null ? { time } : { time, value: Number(sample) };
        }));
        if (i === 0 && separate) {
          series.getPane().setStretchFactor(price.getPane().getStretchFactor() * 0.42);
          series.priceScale().applyOptions({ scaleMargins: { top: 0.08, bottom: 0.08 } });
          for (const level of kind === 'r' ? [30, 70] : kind === 'm' ? [0] : []) {
            series.createPriceLine({ price: level, color: '#8999ae', lineWidth: 1, lineStyle: 2, axisLabelVisible: true });
          }
        }
      }
      plotted.set(code, group);
    }
    sizePanes();
  }

  function inspect(event: MouseEventParams) {
    if (event.time !== undefined && event.point) {
      const bar = byTime.get(event.time);
      if (bar) onInspect(bar);
    }
  }

  function reportRange() {
    const visible = time.getVisibleRange();
    const text = minutes ? minuteText : dateKey;
    if (visible) onRange(text(visible.from), text(visible.to));
    else onRange('', '');
  }

  function setBars(bars: readonly Bar[], indicators: readonly Indicator[], hidden: ReadonlySet<string>, minute: boolean) {
    for (const code of plotted.keys()) showStudy(code, false);
    studies = indicators;
    rows = bars;
    if (minutes !== minute) {
      // Daily and minute points must never share one time scale. An empty
      // plot between them also keeps the formatters from seeing old points.
      volumes = [];
      volume?.setData([]);
      price.setData([]);
      minutes = minute;
      // 1,000 rows and their empty slots must also fit a narrow screen.
      chart.applyOptions({ localization: { timeFormatter: minute ? (point: Time) => minuteText(point) + ' UTC' : null },
        timeScale: { timeVisible: minute, minBarSpacing: minute ? 0.1 : 0.5 } });
    }
    byTime = new Map(bars.map(bar => [coordinate(bar), bar]));
    volumes = bars.map(bar => ({
      time: coordinate(bar), value: chartNumber(bar.volume, false),
      color: compareDecimal(bar.close, bar.open) >= 0 ? rising : falling,
    }));
    const candles: (CandlestickData | WhitespaceData)[] = [];
    let previous = 0;
    for (const bar of bars) {
      const time = coordinate(bar);
      // One empty slot, without a value, marks each jump between minute rows.
      if (minute && candles.length && time - previous > 60) candles.push({ time: previous + 60 as UTCTimestamp });
      candles.push({ time, open: chartNumber(bar.open, true), high: chartNumber(bar.high, true),
        low: chartNumber(bar.low, true), close: chartNumber(bar.close, true) });
      previous = time;
    }
    price.setData(candles);
    volume?.setData(volumes);
    for (const study of studies) if (!hidden.has(study.code)) showStudy(study.code, true);
    if (bars.length) time.fitContent();
    reportRange();
  }

  function showRange(start: number) {
    const first = rows[start];
    const last = rows.at(-1);
    if (!first || !last || start === 0) time.fitContent();
    else time.setVisibleRange({ from: coordinate(first), to: coordinate(last) });
    reportRange();
  }

  chart.subscribeCrosshairMove(inspect);
  time.subscribeVisibleLogicalRangeChange(reportRange);
  setVolume(true);
  return {
    setBars, showRange, setVolume, showStudy,
    dispose() {
      time.unsubscribeVisibleLogicalRangeChange(reportRange);
      chart.unsubscribeCrosshairMove(inspect);
      chart.remove();
    },
  };
}