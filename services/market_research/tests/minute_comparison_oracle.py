# SPDX-License-Identifier: Apache-2.0
"""Expected comparison documents, calculated without the Ada product.

The passive purchase is decided here and settled by the integer ledger of
BACKTEST-004. Paired statistics come from the exact oracle of PORTFOLIO-007."""
from copy import deepcopy
from decimal import Decimal, localcontext
from fractions import Fraction
from itertools import groupby

import minute_research_oracle as single
from minute_fixtures import FIELDS, money, ticks
from minute_research_oracle import close, same

import benchmarks_minute_oracle as paired  # backtest/tests, on the path of the import above

MODES = dict(cash='CASH', fixed_shares='FIXED_SHARES', allocated_capital='ALLOCATED_CAPITAL')
STATS = ('count', 'undefined', 'wins', 'losses', 'ties', 'winning_streak', 'losing_streak')


def purchase(cfg, active):
    """(slot, sequence, shares, close) of the single decision; None for what is absent."""
    policy = cfg['benchmark']
    if policy['mode'] == 'cash':
        return None, None, None, None
    keys = sorted(tuple(s[f] for f in FIELDS) for s in cfg['series'])
    slot = keys.index(tuple(policy['series'][f] for f in FIELDS)) + 1
    first = next((b for b in active['bars'][slot] if not b['warmup']), None)
    if first is None:
        return slot, None, None, None
    price = ticks(first['bar']['close'])
    if policy['mode'] == 'fixed_shares':
        shares = ticks(policy['shares'])
    else:
        shares = paired.ledger.affordable(ticks(cfg['starting_capital']) * policy['allocation_bps'] // 10_000, price, ticks(cfg['fixed_commission']),
                                          cfg['commission_bps'], cfg['slippage_bps'], ticks(cfg['maximum_target_quantity']))
    return slot, first['index'], shares, price


def expected(cfg, document, rows, active):
    """`active` is the expectation for the strategy of the same run."""
    with localcontext() as context:
        context.prec = 80
        slot, sequence, shares, price = purchase(cfg, active)
        passive = single.calculate(cfg, document, rows, {(sequence, slot): shares} if sequence else {})
        capital, count = active['capital'], len(active['equity'])
        points = [(i, *(([], p['equity'], p['held'], p['flat']) for p in (a, b)))
                  for i, (a, b) in enumerate(zip(active['equity'], passive['equity'], strict=True), 1)]
        days = [p['day'] for p in active['equity']]
        views = dict(releases=paired.view([[p] for p in points], capital),
                     sessions=paired.view([list(g) for _, g in groupby(points, key=lambda p: days[p[0] - 1])], capital))
        fields = ['market-relative-minute-v1', money(capital), cfg['sessions_per_year'], count]
        for a, b in zip(active['equity'], passive['equity']):
            for p in (a, b):
                fields += [p['sequence'], p['day'], p['interval'], p['label'], p['available_at'], money(p['equity']), p['held'], p['flat']]
        ends = [p['evaluation'] for p in active['sessions']]
        relative = paired.digest(fields + [len(ends), *ends])
        policy = cfg['benchmark']
        detail = [] if slot is None else [*(policy['series'][f] for f in FIELDS), policy.get('shares', policy.get('allocation_bps'))]
        benchmark = paired.digest(['market-passive-benchmark-minute-v1', passive['trace_sha256'], MODES[policy['mode']], *detail])
        identity = dict(strategy_replay_sha256=active['replay_sha256'], benchmark_replay_sha256=active['replay_sha256'],
                        strategy_trace_sha256=active['trace_sha256'], benchmark_trace_sha256=passive['trace_sha256'],
                        benchmark_sha256=benchmark, relative_sha256=relative,
                        comparison_sha256=paired.digest(['market-benchmark-comparison-minute-v1', active['trace_sha256'], benchmark, relative]))
        fill = next((e for e in passive['events'] if e['disposition'] == 'fill'), None)
        position = passive['positions'][slot - 1] if slot else dict(desired=None, unresolved=None, shares='0.00000000')
        acquisition = fill and dict({k: fill[k] for k in ('sequence', 'day', 'interval', 'opens_at')}, delay_seconds=fill['intent']['delay_seconds'],
                                    **{k: fill['attempt'][k] for k in ('quantity', 'open', 'price', 'notional', 'commission', 'slippage',
                                                                       'cash_before', 'cash_after')})
        outcome = ('cash' if slot is None else 'no_decision' if sequence is None else 'acquired' if fill else 'pending' if shares else 'zero_target')
        a, b = active['equity'][-1]['equity'], passive['equity'][-1]['equity']
        own, other = (sum(ticks(x['account'][k]) for k in ('commissions', 'modeled_slippage')) for x in (active, passive))
        scale = Decimal(cfg['sessions_per_year']).sqrt()
        annual = [None if x is None else x * scale for x in views['sessions'][0][9:11]]
        return dict(
            slot=slot, passive=passive, views=views, identity=identity, annual=annual,
            execution=dict(outcome=outcome, passive_runs=1, desired=position['desired'], decision_close=None if price is None else money(price),
                           unresolved=position['unresolved'], acquisition=acquisition, shares=position['shares'],
                           buy_fills=passive['counts']['buy_fills'], cash_deferrals=passive['counts']['cash_deferrals']),
            costs=dict(strategy=money(own), benchmark=money(other), difference=money(own - other), excess_before_costs=money(a - b + own - other)),
            totals=(money(a - b), Fraction(a - b, capital), Fraction(a, b) if b else None, Fraction(a - b, b) if b else None))


def check_view(observed, stats):
    same({k: observed.pop(k) for k in STATS}, dict(zip(STATS, stats[1:8])), 'relative counts')
    for name, value in zip(('mean', 'tracking_error', 'information_ratio'), stats[8:11]):
        close(observed.pop(name), value)
    loss = observed.pop('maximum_drawdown')
    close(loss.pop('fraction'), stats[11])
    _, peak, trough, recovery = stats[11:]
    same(loss, dict(peak=peak if trough else None, trough=trough or None, recovery=recovery or None), 'relative episode')
    assert not observed, observed


def check_pairs(rows, stats_and_rows, active, passive, sessions):
    wanted = stats_and_rows[1:]
    same(len(rows), len(wanted), 'paired count')
    for n, (row, w, a, b) in enumerate(zip(rows, wanted, active, passive, strict=True), 1):
        row = deepcopy(row)
        for name, p in (('strategy', a), ('benchmark', b)):
            side = row.pop(name)
            close(side.pop('period_return'), p['period'])
            drawdown = side.pop('drawdown')
            close(drawdown.removeprefix('-'), p['fraction'])
            assert drawdown.startswith('-') == (p['loss'] > 0), drawdown
            same(side, dict(equity=money(p['equity']), change=money(p['change']), peak_evaluation=p['peak'], stale_held=p['held'],
                            stale_flat=p['flat'], **(dict(any_stale=p['any_stale']) if sessions else {})), (name, n))
        for name, value in zip(('strategy_wealth', 'benchmark_wealth', 'relative_wealth', 'cumulative_return', 'active_return'), w[-6:-1]):
            close(row.pop(name), value)
        close(row.pop('relative_drawdown'), None if w[-1] is None else -w[-1])
        same(row, dict(index=n, sequence=a['sequence'], day=a['day'], interval=a['interval'], label=a['label'], available_at=a['available_at'],
                       **(dict(first_evaluation=a['first'], last_evaluation=a['evaluation'], count=a['count']) if sessions else {})), ('pair', n))


def verify(data, want, active, cfg):
    """Compare the comparison document and both complete paired views."""
    with localcontext() as context:
        context.prec = 80
        d, passive, policy = deepcopy(data['comparison']), want['passive'], cfg['benchmark']
        same(d.pop('policy'), dict(mode=policy['mode'], **({} if want['slot'] is None else dict(
            slot=want['slot'], series=policy['series'], **{k: policy[k] for k in ('shares', 'allocation_bps') if k in policy}))), 'policy')
        same(d.pop('assumptions'), dict({k: cfg[k] for k in ('starting_capital', 'maximum_target_quantity', 'fixed_commission', 'commission_bps',
                                                          'slippage_bps', 'sessions_per_year')},
                                        execution_model='cash-constrained-next-eligible-minute-open',
                                        return_model='price-return-no-dividends-zero-interest'), 'assumptions')
        same(d.pop('identity'), want['identity'], 'identity')
        same(d.pop('execution'), want['execution'], 'execution')
        same(d.pop('account'), passive['account'] | dict(net_profit=money(passive['net'])), 'account')
        same(d.pop('costs'), want['costs'], 'costs')
        single.check_performance(d.pop('performance'), passive)
        relative = d.pop('relative')
        same(relative.pop('excess_profit'), want['totals'][0], 'excess profit')
        for name, value in zip(('excess_return', 'terminal_wealth', 'cumulative_return'), want['totals'][1:]):
            close(relative.pop(name), value)
        for name, value in zip(('annualized_tracking_error', 'annualized_information_ratio'), want['annual']):
            close(relative.pop(name), value)
        for name in ('releases', 'sessions'):
            check_view(relative.pop(name), want['views'][name][0])
        assert not relative and not d, (relative, d)
        check_pairs(data['paired_releases'], want['views']['releases'], active['equity'], passive['equity'], False)
        check_pairs(data['paired_sessions'], want['views']['sessions'], active['sessions'], passive['sessions'], True)
