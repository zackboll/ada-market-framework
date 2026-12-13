# SPDX-License-Identifier: Apache-2.0
"""Independent research model: Decimal settlement, recomputed windows and Wilder RSI."""
from datetime import date
from decimal import Decimal as D, ROUND_CEILING, ROUND_FLOOR
from hashlib import sha256
from math import sqrt
from statistics import mean, stdev

Q = D('0.00000001')
ZERO = D(0)
KEY_FIELDS = ('provider', 'symbol', 'feed', 'adjustment', 'timeframe', 'currency', 'asof')
ACCOUNT_FIELDS = ('final_cash', 'remaining_basis', 'realized_pnl', 'unrealized_pnl',
                  'final_invested_value', 'final_equity', 'commissions', 'modeled_slippage',
                  'buy_notional', 'sell_notional')
COUNTS = ('accepted_intentions', 'buy_fills', 'sell_fills', 'cash_deferrals',
          'missing_openings', 'unresolved_final_targets')
ANNUALIZATION = 'scheduled-sample-returns-zero-risk-free-act365-v1'


def decimal(value):
    return D(str(value))


def exact(value):
    return format(D(value).quantize(Q), 'f')


def wire(fields):
    return b''.join(f'{len(s)}:{s}'.encode('ascii') for s in map(str, fields))


def digest(fields):
    return sha256(wire(fields)).hexdigest()


def decisions(kind, params, present_closes, evaluation):
    """Generate intentions from present closes, with no access to execution."""
    closes = []
    gains = losses = ZERO
    first_evaluation = True
    target = decimal(params.get('target_shares', 0))
    for close, active in zip(present_closes, evaluation, strict=True):
        requested = None
        if close is not None:
            closes.append(close)
            if kind == 'buy_hold' and active and first_evaluation:
                requested = target
                first_evaluation = False
            elif kind == 'dual_sma' and active:
                fast, slow = params['fast_period'], params['slow_period']
                if len(closes) >= slow:
                    requested = target if sum(closes[-fast:]) * slow > sum(closes[-slow:]) * fast else ZERO
            elif kind == 'rsi' and len(closes) > 1:
                period = params['period']
                delta = closes[-1] - closes[-2]
                gain, loss = max(delta, ZERO), max(-delta, ZERO)
                if len(closes) <= period + 1:
                    gains, losses = gains + gain, losses + loss
                else:
                    # Keep scaled Wilder sums, not Ada's compensated means.
                    gains = gains * (period - 1) / period + gain
                    losses = losses * (period - 1) / period + loss
                if active and len(closes) > period:
                    # Compare products rather than introducing division in equality cases.
                    denominator = gains + losses
                    numerator = 100 * gains if denominator else D(50)
                    denominator = denominator or D(1)
                    if numerator <= decimal(params['entry_threshold']) * denominator:
                        requested = target
                    elif numerator >= decimal(params['exit_threshold']) * denominator:
                        requested = ZERO
        yield requested


def analytics(initial, observations, baseline, periods):
    peak, peak_at = initial, baseline
    drawdown, peak_loss, trough = ZERO, None, None
    returns = []
    previous = initial
    for day, stamp, equity, stale in observations:
        if equity > peak:
            peak, peak_at = equity, stamp
        loss = (peak - equity) / peak
        if loss > drawdown:
            drawdown, peak_loss, trough = loss, peak_at, stamp
        returns.append((equity - previous) / previous if previous else None)
        previous = equity
    undefined = returns.count(None)
    sigma = stdev(returns) if len(returns) >= 2 and not undefined else None
    elapsed = (date.fromisoformat(observations[-1][0]) - date.fromisoformat(observations[0][0])).days if observations else 0
    return dict(total_return=float((previous - initial) / initial),
                cagr=float((previous / initial) ** (D(365) / elapsed) - 1) if elapsed else None,
                maximum_drawdown=float(drawdown), peak_at=peak_loss, trough_at=trough,
                annualized_volatility=None if sigma is None else float(sigma) * sqrt(periods),
                sharpe=float(mean(returns) / sigma) * sqrt(periods) if sigma else None,
                evaluation_valuations=len(returns), stale_valuations=sum(bool(x[3]) for x in observations),
                undefined_returns=undefined)


def simulate(config, calendar, calendar_bytes, input_rows):
    keys = sorted(tuple(key[field] for field in KEY_FIELDS) for key in config['series'])
    sessions = calendar['sessions']
    scoped = [s for s in sessions if config['replay_start'] <= s['date'] <= config['replay_end']]
    rows = {tuple(row[:8]): row[8:] for row in input_rows}
    grid = [[rows.get((*key, s['label_utc'])) for key in keys] for s in scoped]
    active = [s['date'] >= config['evaluation_start'] for s in scoped]
    kind, params = config['strategy']['type'], config['strategy']['parameters']
    proposals = [list(decisions(kind, params, [D(line[i][3]) * Q if line[i] else None for line in grid], active))
                 for i in range(len(keys))]
    scope_fields = ('replay_start', 'evaluation_start', 'replay_end', 'availability_cutoff', 'missing_policy')
    replay = ['market-replay-v1', *(config[f] for f in scope_fields), calendar['calendar_id'], calendar['timezone'],
              calendar['from_date'], calendar['through_date'], sha256(calendar_bytes).hexdigest(), len(sessions)]
    for s in sessions:
        replay.extend(s[f] for f in ('date', 'label_utc', 'eligible_utc'))
    key_parts = [len(keys), *(part for key in keys for part in key)]
    replay.extend((*key_parts, len(scoped)))
    for s, line in zip(scoped, grid, strict=True):
        for key, row in zip(keys, line, strict=True):
            provider, symbol, feed, adjustment, *_ = key
            replay.append('' if not row else ','.join((symbol, s['label_utc'], *(exact(D(t) * Q) for t in row),
                                                       provider, feed, adjustment)))
    replay_hash = digest(replay)
    costs = ('starting_capital', 'maximum_target_quantity', 'fixed_commission', 'commission_bps', 'slippage_bps', 'periods_per_year')
    trace = ['market-portfolio-v1', replay_hash, 'cash-constrained-next-open', 1, 'weighted-average-usd', 1,
             *(config[f] for f in costs), *key_parts, len(scoped)]
    schedule = ['market-opening-schedule-v1', len(scoped)]
    initial = cash = D(config['starting_capital'])
    fixed = D(config['fixed_commission'])
    rate, slip = (D(config[name]) / 10000 for name in ('commission_bps', 'slippage_bps'))
    sizes, bases, realized, prices = ([ZERO] * len(keys) for _ in range(4))
    marks, origins = ([0] * len(keys) for _ in range(2))
    desired = [ZERO] * len(keys)
    fees = slippage = purchases = sales = ZERO
    accepted = buys = sells = deferrals = missing = 0
    observations, releases = [], []
    baseline = None

    def balances():
        value = sum((qty * close).quantize(Q) for qty, close in zip(sizes, prices, strict=True))
        basis, gains = sum(bases), sum(realized)
        assert cash >= 0 and cash + value == initial + gains + value - basis
        return list(map(exact, (cash, basis, gains, value - basis, value, cash + value,
                                fees, slippage, purchases, sales)))

    for seq, (session, opening, row, evaluate) in enumerate(zip(scoped, config['openings'], grid, active, strict=True), 1):
        day, label, stamp = (session[k] for k in ('date', 'label_utc', 'eligible_utc'))
        opens_at = opening['opens_at']
        schedule.extend((day, opens_at))
        if evaluate and baseline is None:
            baseline = opens_at
        release = ['opening', seq, day, opens_at, label]
        orders = []
        for i, observation in enumerate(row):
            change = desired[i] - sizes[i]
            if observation is None:
                release.extend(('missing', i + 1, origins[i] if change else 0))
                missing += 1
            elif change:
                orders.append((change > 0, i, change, D(observation[0]) * Q))
        for buy, i, change, price in sorted(orders):
            before = sizes[i]
            qty = abs(change)
            fill_price = (price * (1 + slip if buy else 1 - slip)).quantize(Q, rounding=ROUND_CEILING if buy else ROUND_FLOOR)
            notional = (qty * fill_price).quantize(Q)
            fee = fixed + (notional * rate).quantize(Q)
            debit = fee + (notional if buy else -notional)
            released = gain = impact = ZERO
            if debit <= cash:
                cash -= debit
                fees += fee
                impact = abs(notional - (qty * price).quantize(Q))
                slippage += impact
                sizes[i] += change
                if buy:
                    buys += 1
                    purchases += notional
                    bases[i] += debit
                else:
                    sells += 1
                    sales += notional
                    released = (bases[i] * qty / before).quantize(Q)
                    gain = -debit - released
                    bases[i] -= released
                    realized[i] += gain
                outcome = 'fill'
            else:
                deferrals += 1
                outcome = 'insufficient-cash'
            release.extend((outcome, i + 1, origins[i], 'buy' if buy else 'sell',
                            *map(exact, (qty, before, sizes[i], price, fill_price, notional, fee, cash,
                                         bases[i], released, gain, impact))))
        for i, observation in enumerate(row):
            if observation is not None:
                marks[i], prices[i] = seq, D(observation[3]) * Q
        release.extend(('release', stamp, 'evaluation' if evaluate else 'warm-up'))
        if evaluate:
            account = balances()
            stale = sum(bool(qty) and mark != seq for qty, mark in zip(sizes, marks, strict=True))
            observations.append((day, stamp, D(account[5]), stale))
            release.extend((*account, stale))
            for mark, price in zip(marks, prices, strict=True):
                release.append(mark)
                if mark:
                    release.append(exact(price))
        for i, series in enumerate(proposals):
            target = series[seq - 1]
            release.append('' if target is None else exact(target))
            if target is not None:
                accepted += 1
                origins[i], desired[i] = seq, target
        trace.extend(release)
        releases.append(wire(release))

    final = balances()
    net = exact(D(final[5]) - initial)
    unresolved = sum(a != b for a, b in zip(sizes, desired, strict=True))
    performance = analytics(initial, observations, baseline, config['periods_per_year'])
    trace.extend(('final', *final, accepted, buys, sells, exact(purchases + sales), deferrals, missing, unresolved,
                  net, performance['undefined_returns'], performance['stale_valuations']))
    positions = []
    for i, key in enumerate(keys):
        value = (sizes[i] * prices[i]).quantize(Q)
        fields = list(map(exact, (sizes[i], bases[i], realized[i], value, value - bases[i])))
        trace.extend((*fields, marks[i]))
        if marks[i]:
            trace.append(exact(prices[i]))
        pending = origins[i] if sizes[i] != desired[i] else 0
        trace.extend((origins[i], pending))
        intent = (dict(shares=exact(desired[i]), origin_sequence=origins[i],
                       origin_available_at=scoped[origins[i] - 1]['eligible_utc']) if origins[i] else None)
        positions.append(dict(zip(('shares', 'remaining_basis', 'realized_pnl', 'invested_value', 'unrealized_pnl'), fields),
                              series=dict(zip(KEY_FIELDS, key)), desired=intent, unresolved=intent if pending else None))
    portfolio = dict(zip(ACCOUNT_FIELDS, final), starting_capital=exact(initial), net_profit=net)
    execution = dict(zip(COUNTS, (accepted, buys, sells, deferrals, missing, unresolved)))
    encoded = wire(trace)
    canonical = {'cash': (), 'buy_hold': ('target_shares',), 'dual_sma': ('fast_period', 'slow_period', 'target_shares'),
                 'rsi': ('period', 'entry_threshold', 'exit_threshold', 'target_shares')}[kind]
    parameters = {k: exact(decimal(params[k])) if k.endswith('threshold') else str(params[k]) for k in canonical}
    schedule_hash, trace_hash = digest(schedule), sha256(encoded).hexdigest()
    run_hash = digest(('market-research-run-v1', replay_hash, schedule_hash, trace_hash, ANNUALIZATION, kind, 1,
                       *(s for pair in parameters.items() for s in pair)))
    run = dict(strategy=kind, strategy_version=1, parameters=parameters, run_sha256=run_hash, replay_sha256=replay_hash,
               opening_schedule_sha256=schedule_hash, financial_trace_sha256=trace_hash,
               execution_model='cash-constrained-next-open', execution_version=1,
               accounting_model='weighted-average-usd', accounting_version=1, annualization=ANNUALIZATION)
    run.update({f: config[f] for f in (*scope_fields, *costs[1:])})
    return encoded, dict(schema_version=1, run=run, portfolio=portfolio, execution=execution, performance=performance,
                         positions=positions), releases
