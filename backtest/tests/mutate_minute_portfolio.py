# SPDX-License-Identifier: Apache-2.0
"""Compile each fault in a fresh export. Only named runtime differences count."""
from pathlib import Path
import os
import subprocess
import tarfile
import tempfile

import portfolio_minute_oracle as oracle

BODY = 'intraday-portfolios'
TRACE = 'trace mismatch'
LEDGER = 'unbalanced_ledger'
PROFIT = 'Stats.Net_Profit := Stats.Final.Equity - Data.Settings.Starting_Capital;'
CEILING = 'Intent.Target > Data.Settings.Ceiling'
SETTINGS_FAULTS = {
    'caller-capital': (PROFIT, 'FINAL_CAPITAL failed: PROGRAM_ERROR: profit vs initial equity'),
    'caller-ceiling': (CEILING, 'FIRST_CEILING failed: MARKET.BACKTEST.EXECUTION_FAILURE: unexpected_minute_target'),
}
FAULTS = [
    ('equal', TRACE, [('Label <= Info.Available_At', 'Label < Info.Available_At'),
                      ('Pending.Origin.Available_At >= Info.Label', 'False')]),
    ('future-close', TRACE, [('Value_Release (Data, Batch, Released);', 'Value_Release (Data, Batch, Next, Released);'),
                             ('procedure Value_Release (Data : in out Result_Data; Batch : M.Batch; N : Positive)',
                              'procedure Value_Release (Data : in out Result_Data; Batch, Future : M.Batch; N : Positive)'),
                             ('C.Close := Bars.Close_Price (M.Observation (Batch, Slot));',
                              'C.Close := Bars.Close_Price (M.Observation (Batch, Slot)); '
                              'if M.Available (Future, Slot) then C.Close := Bars.Close_Price '
                              '(M.Observation (Future, Slot)); end if;')]),
    ('missing-close', TRACE, [('C.Close := Data.Cells (N - 1, Slot).Close;',
                               'C.Close := Data.Cells (N - 1, Slot).Close; if P.Shares > 0.0 then '
                               'C.Close := Data.Log (Data.Last - 1).Open; end if;')]),
    ('buy-first', TRACE, [('(Gap, Sale, Purchase)', '(Gap, Purchase, Sale)')]),
    ('reverse-buy', TRACE, [("for Pass in Pass_Kind loop\n         for Slot in Data.Holdings'Range loop\n            declare",
                             "for Pass in Pass_Kind loop\n         for J in Data.Holdings'Range loop\n            declare\n"
                             '               Slot : constant Positive := (if Pass = Purchase then Data.Keys+1-J else J);')]),
    ('partial', TRACE, [(':= P.Desired.Target;', ':= (if P.Desired.Target = 3.0 and A.Cash < 6000000000 '
                         'then 1.0 else P.Desired.Target);')]),
    ('deferred-fee', LEDGER, [('E.Outcome := Insufficient_Cash;', 'E.Outcome := Insufficient_Cash; A.Cash := A.Cash - E.Fee;')]),
    ('discard', TRACE, [('E.Outcome := Insufficient_Cash;', 'E.Outcome := Insufficient_Cash; P.Unresolved := (Present => False);')]),
    ('missing-clears', TRACE, [('Record_Event (Slot, Gap);', 'Record_Event (Slot, Gap); P.Unresolved := (Present => False);')]),
    ('slip-down', TRACE, [('costs', 'Product rem BPS > 0', 'False')]),
    ('double-slip', LEDGER, [('A.Cash := A.Cash + Flow;', 'A.Cash := A.Cash + Flow - E.Slip;')]),
    ('no-buy-fee', LEDGER, [('P.Basis + E.Notional + E.Fee', 'P.Basis + E.Notional')]),
    ('fraction', TRACE, [('money', 'Whole + Part / Denominator, Part rem Denominator',
                          'Whole + Part / Denominator, 0')]),
    ('residual', 'invalid_position', [('money', 'return Basis;', 'return Basis - 1;')]),
    ('stale', TRACE, [('if C.Origin in 1 .. N - 1 then', 'if False then')]),
    ('ties-up', TRACE, [('money', 'Quotient rem 2 = 1', 'True')]),
    ('desired', TRACE, [('P.Desired := (True, Origin, Intent.Target);',
                         'declare Previous : constant Strategies.Target_Quantity := '
                         '(if P.Desired.Present then P.Desired.Target else P.Shares); begin '
                         'P.Desired := (True, Origin, Intent.Target);'),
                        ('Intent.Target /= P.Shares then P.Desired else (Present => False));',
                         'Intent.Target /= Previous then P.Desired else (Present => False)); end;')]),
    ('cost-wire', TRACE, [('Amount (E.Commission);', '')]),
    ('target-wire', TRACE, [('Intent (P.Unresolved);', '')]),
]


def trial(head, name='clean', expected=None, edits=(), inject=None):
    with tempfile.TemporaryDirectory(prefix='minute-fault-') as tmp:
        dest = Path(tmp)
        with subprocess.Popen(['git', 'archive', head], stdout=subprocess.PIPE) as proc:
            with tarfile.open(fileobj=proc.stdout, mode='r|*') as files:
                files.extractall(dest, filter='data')
            assert proc.wait() == 0
        for *unit, old, new in edits:
            path = dest / f'backtest/src/market-backtest-{unit[0] if unit else BODY}.adb'
            source = path.read_text()
            assert source.count(old) == 1, (name, old)
            path.write_text(source.replace(old, new))
        if name == 'clean' or name in SETTINGS_FAULTS:
            subprocess.run(['gprbuild', '-q', '-p', '-j8', '-P', 'backtest/tests/portfolio_minute_tests.gpr',
                            'test_minute_settings.adb'], cwd=dest, check=True)
            result = subprocess.run([dest / 'build/bin/test_minute_settings'], cwd=dest, timeout=30,
                                    capture_output=True, text=True)
            if name != 'clean':
                assert result.returncode != 0 and expected in result.stdout.splitlines(), (name, result)
                print(name, expected, flush=True)
                return
            result.check_returncode()
        if inject:
            # Exercise the last valuation and the last publication separately.
            # Require failed cleanup, even if cleanup itself raises.
            path = dest / 'backtest/src/market-backtest-intraday-portfolios.adb'
            source = path.read_text()
            assert source.count(inject) == 1
            path.write_text(source.replace(inject, inject+" if Released = Minutes then "
                                           'raise Execution_Failure with "late"; end if;'))
            path = dest / 'backtest/tests/test_minute_portfolio.adb'
            marker = '   for Action in Bad_Start .. Caught loop'
            assert path.read_text().count(marker) == 1
            source = path.read_text().split(marker)[0]
            path.write_text(source+"""   declare
      Self : Rule;
   begin
      Self.Action := Bad_Finish;
      declare
         Item : constant X.Result := X.Run (Input'Access, Self, Settings);
      begin
         raise Program_Error with X.Replay_Digest (Item);
      end;
   exception
      when E : Market.Backtest.Execution_Failure =>
         Check (Self.Outcome = S.Failed and Self.Starts = 1 and Self.Finishes = 1
                and Ada.Exceptions.Exception_Message (E) = "late", "failure boundary");
   end;
end Test_Minute_Portfolio;
""")
            path.write_text('with Ada.Exceptions;\n'+path.read_text())
            subprocess.run(['gprbuild', '-q', '-p', '-j8', '-P', 'backtest/tests/portfolio_minute_tests.gpr'],
                           cwd=dest, check=True)
            subprocess.run([dest / 'build/bin/test_minute_portfolio'], check=True, timeout=30)
            print('injected failure preserved:', inject, flush=True)
            return
        subprocess.run(['gprbuild', '-q', '-p', '-j8', '-P', 'backtest/tests/portfolio_minute_probe.gpr'],
                       cwd=dest, check=True)
        oracle.sql.PROBE = dest / 'build/bin/minute_portfolio_probe'
        try:
            oracle.hand(oracle.replay.Fixture(dest))
        except AssertionError as failure:
            if expected is None or expected not in str(failure):
                raise
            print(name, str(failure)[:180], flush=True)
        else:
            assert not expected, f'{name} survived'
            print('clean passed', head, flush=True)


if __name__ == '__main__':
    os.umask(0o077)
    commit = subprocess.check_output(['git', 'rev-parse', 'HEAD'], text=True).strip()
    trial(commit)
    trial(commit, inject='Value_Release (Data, Batch, Released);')
    trial(commit, inject=PROFIT)
    for name, (owned, failure) in SETTINGS_FAULTS.items():
        trial(commit, name, failure, [(owned, owned.replace('Data.Settings', 'Settings'))])
    for fault in FAULTS:
        trial(commit, *fault)
    trial(commit)
