# SPDX-License-Identifier: Apache-2.0
"""Expected minute research documents, calculated without the Ada product.

Settlement comes from the integer ledger of BACKTEST-004. Strategy decisions,
indicators, both performance views and the run identity are calculated here with
exact fractions."""
from copy import deepcopy
from datetime import date
from decimal import Decimal, localcontext
from fractions import Fraction
from hashlib import sha256
from itertools import groupby
from pathlib import Path
import sys

from minute_fixtures import FIELDS, UNIT, later, money, schedule, ticks, utc

sys.path.insert(0, str(Path(__file__).resolve().parents[3] / 'backtest/tests'))
import portfolio_minute_oracle as ledger

ACCOUNT = ('final_cash', 'remaining_basis', 'realized_pnl', 'unrealized_pnl', 'final_invested_value', 'final_equity',
           'commissions', 'modeled_slippage', 'buy_notional', 'sell_notional')


def readings(strategy, closes):
    """(fast, slow) after each present close; None until ready."""
    kind, p = strategy['type'], strategy['parameters']
    result, gain, loss = [], Fraction(0), Fraction(0)
    for n in range(1, len(closes) + 1):
        fast = slow = None
        if kind == 'dual_sma':
            fast, slow = (Fraction(sum(closes[n - k:n]), k * UNIT) if n >= k else None
                          for k in (p['fast_period'], p['slow_period']))
        elif kind == 'rsi' and n > 1:
            k, delta = p['period'], closes[n - 1] - closes[n - 2]
            up, down = max(delta, 0), max(-delta, 0)
            if n <= k + 1:
                gain, loss = gain + Fraction(up, k), loss + Fraction(down, k)
            else:
                gain, loss = (gain * (k - 1) + up) / k, (loss * (k - 1) + down) / k
            if n > k:
                fast = 100 * gain / (gain + loss) if gain + loss else Fraction(50)
        result.append((fast, slow))
    return result


def target(strategy, value, first):
    kind, p = strategy['type'], strategy['parameters']
    size = ticks(p.get('target_shares', 0))
    fast, slow = value
    if kind == 'buy_hold':
        return size if first else None
    if kind == 'dual_sma' and slow is not None:
        return size if fast > slow else 0
    if kind == 'rsi' and fast is not None:
        if fast <= Fraction(str(p['entry_threshold'])):
            return size
        if fast >= Fraction(str(p['exit_threshold'])):
            return 0
    return None


def view(groups, base):
    """Statistics and rows over the last point of each group."""
    curve = [base] + [group[-1] for group in groups]
    rows, returns = [], []
    for j, group in enumerate(groups, 1):
        end, before = group[-1], curve[j - 1]['equity']
        peak = max(curve[:j + 1], key=lambda x: x['equity'])
        change = end['equity'] - before
        returns.append(Fraction(change, before) if before else None)
        rows.append(dict(end, first=group[0]['evaluation'], count=len(group), any_stale=any(x['held'] for x in group),
                         change=change, period=returns[-1], peak=peak['evaluation'], loss=peak['equity'] - end['equity'],
                         fraction=Fraction(peak['equity'] - end['equity'], peak['equity'])))
    worst, j, i = max((Fraction(a['equity'] - b['equity'], a['equity']), -j, -i)
                      for j, b in enumerate(curve) for i, a in enumerate(curve[:j + 1]) if a['equity'])
    peak, trough = curve[-i], curve[-j]
    recovery = next((x for x in curve[1 - j:] if x['equity'] >= peak['equity']), None) if worst else None
    mean = deviation = sharpe = None
    if None not in returns:
        mean = sum(returns) / len(returns)
        if len(returns) > 1:
            square = sum((r - mean) ** 2 for r in returns) / (len(returns) - 1)
            deviation = (Decimal(square.numerator) / square.denominator).sqrt()
            sharpe = Decimal(mean.numerator) / mean.denominator / deviation if deviation else None
    return rows, dict(count=len(groups), undefined=returns.count(None), stale=sum(g[-1]['held'] > 0 for g in groups),
                      mean=mean, deviation=deviation, sharpe=sharpe, loss=peak['equity'] - trough['equity'], fraction=worst,
                      peak=peak if worst else None, trough=trough if worst else None, recovery=recovery)


def expected(cfg, document, rows):
    with localcontext() as context:
        context.prec = 80
        return calculate(cfg, document, rows)


def calculate(cfg, document, rows, passive=None):
    """`passive` replaces the decisions of the strategy, by (sequence, slot)."""
    keys = sorted(tuple(s[f] for f in FIELDS) for s in cfg['series'])
    lag, strategy, width = cfg['availability_lag_seconds'], cfg['strategy'], len(keys)
    times = [t for t in schedule(document) if cfg['replay_start'] <= t[2] <= cfg['replay_end']]
    clock = [dict(sequence=n, day=day, interval=ordinal, label=label, available_at=later(label, 60 + lag))
             for n, (day, ordinal, label) in enumerate(times, 1)]
    warm = sum(t['label'] < cfg['evaluation_start'] for t in clock)
    stored = {r[:8]: r[8:] for r in rows}
    script, bars = {}, {}
    for slot, series in enumerate(keys, 1):
        present = [(t, stored[(*series, t['label'])]) for t in clock if (*series, t['label']) in stored]
        values = readings(strategy, [b[3] for _, b in present])
        chosen = False
        bars[slot] = []
        for (t, values_in), value in zip(present, values, strict=True):
            evaluation = t['sequence'] > warm
            goal = None if not evaluation else target(strategy, value, not chosen) if passive is None else passive.get((t['sequence'], slot))
            if goal is not None:
                script[t['sequence'], slot] = goal
                chosen = True
            bars[slot].append(dict(index=t['sequence'], day=t['day'], interval=t['interval'], available_at=t['available_at'],
                                   warmup=not evaluation, bar=dict(zip(('timestamp', 'open', 'high', 'low', 'close', 'volume'),
                                                                       (t['label'], *map(money, values_in)))),
                                   fast=value[0], slow=value[1], decision=None if goal is None else money(goal), event=None))
    capital = ticks(cfg['starting_capital'])
    request = [cfg['replay_start'], cfg['evaluation_start'], cfg['replay_end'], lag, cfg['availability_cutoff'], cfg['missing_policy']]
    trace, _, _, journal, records, curve, final = ledger.oracle(
        document, request, keys, rows, script, ticks(cfg['maximum_target_quantity']), capital, ticks(cfg['fixed_commission']),
        cfg['commission_bps'], cfg['slippage_bps'])

    def moment(n):
        return clock[n - 1]

    def intent(n, slot):
        return dict(sequence=n, label=moment(n)['label'], available_at=moment(n)['available_at'], target=money(script[n, slot]))

    events = []
    for e in journal:
        n, kind, slot, origin = e[:4]
        t = moment(n)
        item = dict(index=len(events) + 1, sequence=n, day=t['day'], interval=t['interval'], slot=slot, opens_at=t['label'],
                    disposition=dict(MISSING_OPENING='missing', INSUFFICIENT_CASH='insufficient_cash', FILLED='fill')[kind],
                    intent=None, attempt=None)
        if origin:
            source = intent(origin, slot)
            item['intent'] = source | dict(delay_seconds=int((utc(t['label']) - utc(source['available_at'])).total_seconds()))
        if kind != 'MISSING_OPENING':
            side, quantity, opened, price, notional, fee, slip = e[5:12]
            before, after, cash, cash_after, basis, basis_after, released, realized = e[-8:]
            item['attempt'] = dict(side=side.lower(), quantity=quantity, before=before, after=after, open=opened, price=price,
                                   notional=notional, commission=fee, slippage=slip, cash_before=cash, cash_after=cash_after,
                                   basis_before=basis, basis_after=basis_after, released_basis=released, realized_pnl=realized)
            next(b for b in bars[slot] if b['index'] == n)['event'] = [item['index'], side.lower(), item['disposition']]
        events.append(item)
    releases = {r[1]: r for r in records if r[0] == 'release'}
    points = []
    for number, (n, equity) in enumerate(curve, 1):
        tail = releases[n][-width - 12:-width]
        points.append(dict(moment(n), evaluation=number, equity=equity, cash=tail[0], invested=tail[4], held=tail[10],
                           flat=tail[11], at=moment(n)['available_at']))
    base = dict(moment(warm + 1), evaluation=0, equity=capital, at=moment(warm + 1)['label'])
    equity_rows, release_view = view([[p] for p in points], base)
    session_rows, session_view = view([list(g) for _, g in groupby(points, key=lambda p: p['day'])], base)
    ending = points[-1]['equity']
    days = (date.fromisoformat(points[-1]['day']) - date.fromisoformat(base['day'])).days
    scale = Decimal(cfg['sessions_per_year']).sqrt()
    annual = {name: None if session_view[k] is None else session_view[k] * scale
              for name, k in (('annualized_volatility', 'deviation'), ('annualized_sharpe', 'sharpe'))}
    annual['cagr'] = (Decimal(ending) / capital) ** (Decimal(365) / days) - 1 if days else None
    positions = []
    offset = 1
    for slot, series in enumerate(keys, 1):
        shares, basis, realized, value, unrealized = final[offset:offset + 5]
        offset += 5
        found = []
        for _ in range(2):
            found.append(intent(final[offset], slot) if final[offset] else None)
            offset += 2 if final[offset] else 1
        last = bars[slot][-1] if bars[slot] else None
        positions.append(dict(series=dict(zip(FIELDS, series)), shares=shares, remaining_basis=basis, invested_value=value,
                              realized_pnl=realized, unrealized_pnl=unrealized, desired=found[0], unresolved=found[1],
                              mark=last and dict(price=last['bar']['close'], sequence=last['index'], day=last['day'],
                                                 label=last['bar']['timestamp'], available_at=last['available_at'],
                                                 stale=last['index'] != len(clock))))
    counts = dict(zip(('warmup', 'valuations', 'scheduled_slots', 'observations', 'accepted_intentions', 'buy_fills', 'sell_fills',
                       'cash_deferrals', 'missing_openings', 'events', 'unresolved_final_targets'), final[offset:]))
    account = dict(zip(ACCOUNT, final[offset + 13:]))
    digest = ledger.replay.oracle(document, request, keys, rows)[0]
    trace_hash = sha256(trace.encode('ascii')).hexdigest()
    parameters = {k: v if isinstance(v, str) else money(ticks(v)) if k.endswith('threshold') else str(v)
                  for k, v in strategy['parameters'].items()}
    order = [k for k in ('fast_period', 'slow_period', 'period', 'entry_threshold', 'exit_threshold', 'target_shares') if k in parameters]
    framed = ['market-research-minute-run-v1', digest, trace_hash, 'cash-constrained-next-eligible-minute-open',
              cfg['starting_capital'], cfg['maximum_target_quantity'], cfg['fixed_commission'], cfg['commission_bps'],
              cfg['slippage_bps'], 'release-and-session-returns-zero-risk-free-act365-v1', cfg['sessions_per_year'],
              strategy['type'], 1, *(x for k in order for x in (k, parameters[k]))]
    return dict(releases=len(clock), warmup=warm, base=base, equity=equity_rows, sessions=session_rows,
                views=dict(releases=release_view, sessions=session_view), annual=annual,
                stale_sessions=sum(r['any_stale'] for r in session_rows), bars=bars, events=events,
                decisions=[dict(index=(n - 1) * width + slot, day=moment(n)['day'], interval=moment(n)['interval'],
                                evaluation=n - warm, slot=slot, **intent(n, slot)) for n, slot in sorted(script)],
                positions=positions, counts=counts, account=account, net=ending - capital, capital=capital,
                total=Fraction(ending - capital, capital), replay_sha256=digest, trace_sha256=trace_hash,
                parameters=parameters, run_sha256=sha256(''.join(f'{len(str(x))}:{x}' for x in framed).encode('ascii')).hexdigest())


def close(observed, value):
    """Compare one approximate wire value; tolerance 2E-12 of the exact value."""
    if value is None:
        assert observed is None, observed
        return
    assert isinstance(observed, str) and 'E' in observed, observed
    exact = Decimal(value.numerator) / value.denominator if isinstance(value, Fraction) else value
    assert abs(Decimal(observed) - exact) <= max(abs(exact), Decimal('1E-18')) * Decimal('2E-12'), (observed, exact)


def same(observed, wanted, where):
    assert observed == wanted, (where, observed, wanted)


def check_points(rows, wanted, sessions):
    same(len(rows), len(wanted), 'valuation count')
    for n, (row, w) in enumerate(zip(rows, wanted), 1):
        row = dict(row)
        close(row.pop('period_return'), w['period'])
        drawdown = row.pop('drawdown')
        close(drawdown.removeprefix('-'), w['fraction'])
        assert drawdown.startswith('-') == (w['loss'] > 0), drawdown
        item = dict(index=n, sequence=w['sequence'], day=w['day'], interval=w['interval'], label=w['label'],
                    available_at=w['available_at'], equity=money(w['equity']), cash=w['cash'], invested=w['invested'],
                    stale_held=w['held'], stale_flat=w['flat'], change=money(w['change']), peak_evaluation=w['peak'],
                    loss=money(w['loss']))
        if sessions:
            item |= dict(first_evaluation=w['first'], last_evaluation=w['evaluation'], count=w['count'], any_stale=w['any_stale'])
        same(row, item, ('valuation', sessions, n))


def check_performance(observed_report, want):
    """Both views and the annualized values of one portfolio."""
    performance = dict(observed_report)
    for name in ('releases', 'sessions'):
        observed, w = performance.pop(name), want['views'][name]
        for field, value in (('total_return', want['total']), ('mean_return', w['mean']), ('deviation', w['deviation']),
                             ('sharpe', w['sharpe'])):
            close(observed.pop(field), value)
        loss = observed.pop('maximum_drawdown')
        close(loss.pop('fraction'), w['fraction'])
        same(loss, dict(loss=money(w['loss']), **{k: w[k] and dict(
            evaluation=w[k]['evaluation'], sequence=w[k]['sequence'], day=w[k]['day'], interval=w[k]['interval'],
            label=w[k]['label'], at=w[k]['at'], equity=money(w[k]['equity'])) for k in ('peak', 'trough', 'recovery')}),
             ('drawdown', name))
        same(observed, dict(count=w['count'], undefined_returns=w['undefined'], stale_valuations=w['stale'],
                            net_profit=money(want['net'])), ('view', name))
    same(performance.pop('sessions_with_stale'), want['stale_sessions'], 'stale sessions')
    for name, value in want['annual'].items():
        close(performance.pop(name), value)
    assert not performance, performance


def verify(data, want, cfg):
    """Compare every page of one completed run with the expected documents."""
    with localcontext() as context:
        context.prec = 80
        data = deepcopy(data)  # Approximate members are removed once compared.
        summary, report = data['summary'], data['summary']['report']
        same({k: summary[k] for k in ('releases', 'warmup_releases', 'sessions', 'events', 'run_sha256', 'baseline')},
             dict(releases=want['releases'], warmup_releases=want['warmup'], sessions=len(want['sessions']),
                  events=len(want['events']), run_sha256=want['run_sha256'],
                  baseline=dict(capital=money(want['capital']), opens_at=want['base']['label'], day=want['base']['day'])), 'summary')
        same(data['events'], want['events'], 'events')
        same(data['decisions'], want['decisions'], 'decisions')
        check_points(data['equity'], want['equity'], False)
        check_points(data['sessions'], want['sessions'], True)
        for slot, rows in want['bars'].items():
            same(len(data['bars'][slot]), len(rows), ('bars', slot))
            for observed, w in zip(data['bars'][slot], rows):
                close(observed['fast'], w['fast'])
                close(observed['slow'], w['slow'])
                same(observed | dict(fast=None, slow=None), w | dict(fast=None, slow=None), ('bar', slot))
        same(report['positions'], want['positions'], 'positions')
        same(report['portfolio'], want['account'] | dict(starting_capital=money(want['capital']), net_profit=money(want['net'])), 'portfolio')
        same(report['execution'], {k: want['counts'][k] for k in report['execution']}, 'execution')
        check_performance(report['performance'], want)
        same(report['run'], dict(
            strategy=cfg['strategy']['type'], strategy_version=1, parameters=want['parameters'], run_sha256=want['run_sha256'],
            replay_sha256=want['replay_sha256'], financial_trace_sha256=want['trace_sha256'],
            execution_model='cash-constrained-next-eligible-minute-open', accounting_model='weighted-average-usd-v1',
            performance_model='release-and-session-returns-zero-risk-free-act365-v1',
            **{k: cfg[k] for k in ('replay_start', 'evaluation_start', 'replay_end', 'availability_lag_seconds', 'availability_cutoff',
                                   'missing_policy', 'sessions_per_year', 'maximum_target_quantity', 'fixed_commission',
                                   'commission_bps', 'slippage_bps')}), 'run')
