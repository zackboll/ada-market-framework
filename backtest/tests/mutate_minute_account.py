# SPDX-License-Identifier: Apache-2.0
"""Rebuild each fault from committed sources; require a named runtime discrepancy."""
import os
from pathlib import Path
import subprocess
import tarfile
import tempfile

import portfolio_minute_oracle as oracle

BODY = 'backtest/src/market-backtest-intraday-portfolios.adb'
PROBE = 'backtest/tests/minute_portfolio_probe.adb'
CORE = 'backtest/tests/test_minute_settings-feedback.adb'
STRATEGY = 'strategies/src/market-strategies-intraday.adb'
CALL = 'Notify (Batch, Decisions, Deferred, Data);'
HOLD = 'Account.Holdings := Data.Holdings;'
RELEASE = 'On_Account_Release (Self, Batch, Account, Decisions);'
SETTLE = '--  Ties precede publication; replay already included lag.'
VALUE = 'Value_Release (Data, Batch);'
DISPATCH = "Dispatch (Self, Batch, Decisions, Deferred, Data);"
MISMATCH = 'trace mismatch'
FLAG = '(Snapshot.Deferred (Slot));'
ATTEMPT = 'Deferred (Slot) := E.Outcome = Insufficient_Cash;'
RESET = 'Deferred (Slot) := False;'


def after_copy(code):
    return (BODY, HOLD, HOLD+' '+code)


def early(anchor, seq):
    return [(BODY, CALL, f'if Info.Sequence /= {seq} then {CALL} end if;'),
            (BODY, anchor, f'if Info.Sequence = {seq} and Notify /= null then {CALL} end if;\n               '+anchor)]


def reread(field):
    return [(BODY, DISPATCH, 'declare Bad : Configuration := Data.Settings; begin Bad.'+field+
             ' := Settings.'+field+'; Dispatch (Self, Batch, Decisions, Deferred, Data, Bad); end;'),
            (BODY, 'Data : Result_Data)\n   is\n      Info', 'Data : Result_Data; Bad : Configuration)\n   is\n      Info'),
            (BODY, 'Account.Config := Data.Settings;', 'Account.Config := Bad;')]


def proposal(expression, replacement):
    # Disposable shared scratch simulates a view into live proposals. The
    # observer must re-read through accessors, not just compare record bytes.
    return [(STRATEGY[:-1]+'s', '   type Strategy is limited interface;',
             '   Proposed : Boolean := False;\n   type Strategy is limited interface;'),
            (STRATEGY, 'Decisions.Count := Decisions.Count + 1;',
             'Decisions.Count := Decisions.Count + 1; Proposed := True;'),
            (BODY, RELEASE, 'S.Proposed := False; '+RELEASE), (BODY, expression, replacement)]


FAULTS = [
    ('before-open', 'settled cash', early(SETTLE, 3)),
    ('before-close', 'marked equity', early(VALUE, 4)),
    ('future-close', MISMATCH, [(BODY, VALUE, VALUE+'''
       if M.Available (Next, 1) then
          Data.Cells (Released, 1).Close := Bars.Close_Price (M.Observation (Next, 1));
       end if;''')]),
    ('desired-shares', 'actual shares', [after_copy('for P of Account.Holdings loop if P.Desired.Present then '
                                            'P.Shares := P.Desired.Target; end if; end loop;')]),
    ('reserve', 'settled cash', [after_copy('for P of Account.Holdings loop if P.Unresolved.Present and then '
                                     'P.Desired.Target > P.Shares then Account.Ledger.Cash := Account.Ledger.Cash - '
                                     'Money.Notional (Data.Cells (Info.Sequence, 2).Close, P.Desired.Target - P.Shares); '
                                     'end if; end loop;')]),
    ('sale-credit', 'proposal changed cash', proposal('return Balances is (Snapshot.Ledger);',
         'return Balances is (if S.Proposed and Snapshot.Info.Sequence = 4 then '
         '(Snapshot.Ledger with delta Cash => Snapshot.Ledger.Cash + Money.Notional (Snapshot.Marks (1).Price, 4.0)) '
         'else Snapshot.Ledger);')),
    ('no-pending', 'pending intent', [after_copy('Account.Holdings (2).Unresolved := (Present => False);')]),
    ('zero-absent', 'explicit zero', [after_copy('if Account.Holdings (2).Desired.Present and then '
                                      'Account.Holdings (2).Desired.Target = 0.0 then '
                                      'Account.Holdings (2).Desired := (Present => False); end if;')]),
    ('fresh', 'stale state', [(BODY, 'View.Origin.Sequence /= Snapshot.Info.Sequence', 'False')]),
    ('mark-origin', 'mark provenance', [(BODY, 'Key, View.Price, View.Origin,', 'Key, View.Price, Snapshot.Info,')]),
    ('free-sizing', MISMATCH, [(PROBE, 'Reference, Config.Commission,', 'Reference, (0, Config.Commission.Rate),')]),
    ('absolute-extra', MISMATCH, [(PROBE, 'Target (J, Held + Extra);', 'Target (J, Extra);')]),
    *[('caller-'+field, 'owned configuration', reread(field))
      for field in ('Starting_Capital', 'Ceiling', 'Commission')],
    ('double', 'release sequence', [(BODY, RELEASE, RELEASE+' '+RELEASE)]),
    ('plain', 'ACCOUNT_FEEDBACK_REQUIRED', [(BODY, CALL, 'S.On_Release (Self, Batch, Decisions);')]),
    ('retained', MISMATCH, [(BODY, '   function Information (Snapshot',
                             '   Latest : Money.Amount := 0;\n   function Information (Snapshot'),
                            (BODY, RELEASE, 'Latest := Account.Ledger.Cash; '+RELEASE),
                            (BODY, 'return Balances is (Snapshot.Ledger);',
                             'return Balances is ((Snapshot.Ledger with delta Cash => Latest));')]),
    ('live-intent', 'proposal changed holdings', proposal('(Snapshot.Holdings (Slot));',
         '(if S.Proposed and Slot = 1 then (Snapshot.Holdings (Slot) with delta Desired => '
         '(True, (Snapshot.Info.Sequence, Snapshot.Info.Label, Snapshot.Info.Available_At), 6.0)) '
         'else Snapshot.Holdings (Slot));')),
    ('empty', 'release count mismatch', [(BODY, CALL, 'if (for some J in 1 .. Width => M.Available (Batch, J)) '
                                          'then '+CALL+' end if;')]),
    ('never-refused', 'cash refusal', [(BODY, FLAG, '(False);')]),
    ('pending-is-refused', MISMATCH, [(BODY, FLAG, '(Snapshot.Holdings (Slot).Unresolved.Present and then '
                                     'Snapshot.Holdings (Slot).Unresolved.Target > Snapshot.Holdings (Slot).Shares);')]),
    ('missing-is-refused', 'cash refusal', [(BODY, 'if Pass = Gap then\n            Stats.Missing_Openings',
        'if Pass = Gap then\n            Deferred (Slot) := Pending.Present; Stats.Missing_Openings')]),
    ('forget-on-gap', MISMATCH, [(BODY, 'Record_Event (Slot, Gap);',
                                  'Record_Event (Slot, Gap); Deferred (Slot) := False;')]),
    ('sticky-fill', 'cash refusal', [(BODY, ATTEMPT, 'if E.Outcome = Insufficient_Cash then '
                                      'Deferred (Slot) := True; end if;')]),
    ('sticky-replacement', MISMATCH, [(BODY, RESET, 'if P.Desired.Present and then P.Desired.Target = Intent.Target '
                                       'then Deferred (Slot) := False; end if;')]),
    ('sticky-repeat', MISMATCH, [(BODY, RESET, 'if not P.Desired.Present or else P.Desired.Target /= Intent.Target '
                                 'then Deferred (Slot) := False; end if;')]),
    ('wrong-slot', 'wrong refusal slot', [(BODY, ATTEMPT, ATTEMPT.replace('(Slot)', '(1)'))]),
    # Simulate retained copies observing later refusals via shared state.
    ('later-refusal', MISMATCH, [(BODY, '   function Information (Snapshot',
                                  '   Later : Boolean := False;\n   function Information (Snapshot'),
                                 (BODY, RELEASE, 'Later := Later or Deferred (Deferred\'Last); '+RELEASE),
                                 (BODY, FLAG, '(Snapshot.Deferred (Slot) or (Snapshot.Info.Sequence = 1 and Later));')]),
    ('live-refusal', 'proposal changed cash refusal', proposal(FLAG, '(Snapshot.Deferred (Slot) and not S.Proposed);')),
]


def trial(head, name='clean', expected=None, edits=()):
    with tempfile.TemporaryDirectory(prefix='account-fault-') as tmp:
        dest = Path(tmp)
        with subprocess.Popen(['git', 'archive', head], stdout=subprocess.PIPE) as proc:
            with tarfile.open(fileobj=proc.stdout, mode='r|*') as files:
                files.extractall(dest, filter='data')
            assert proc.wait() == 0
        for unit, old, new in edits:
            path = dest/unit
            text = path.read_text()
            assert text.count(old) == 1, (name, old, text.count(old))
            path.write_text(text.replace(old, new))
        probe = expected in (None, MISMATCH, 'release count mismatch')
        if not probe or not expected:
            subprocess.run(['gprbuild', '-q', '-p', '-j8', '-P', 'backtest/tests/portfolio_minute_tests.gpr',
                            'test_minute_settings.adb'], cwd=dest, check=True)
            p = subprocess.run([dest/'build/bin/test_minute_settings', '--account'], cwd=dest, text=True,
                               timeout=30, capture_output=True)
            if expected:
                assert p.returncode and expected in p.stderr, (name, p)
                print(name, p.stderr.strip(), flush=True)
            else:
                assert p.returncode == 0, p.stderr
                print(name, 'core passed', flush=True)
        if probe and name != 'construction failure preserved':
            subprocess.run(['gprbuild', '-q', '-p', '-j8', '-P', 'backtest/tests/portfolio_minute_probe.gpr'],
                           cwd=dest, check=True)
            oracle.sql.PROBE = dest/'build/bin/minute_portfolio_probe'
            try:
                oracle.account_controls(oracle.replay.Fixture(dest))
            except AssertionError as exc:
                assert expected and expected in str(exc), (name, exc)
                print(name, str(exc)[:160], flush=True)
            else:
                assert not expected, name+' survived'
                print('clean passed', head, flush=True)


if __name__ == '__main__':
    os.umask(0o077)
    head = subprocess.check_output(['git', 'rev-parse', 'HEAD'], text=True).strip()
    trial(head)
    trial(head, 'construction failure preserved', edits=[
        (BODY, HOLD, HOLD+' raise Execution_Failure with "building snapshot";'),
        (CORE, 'when Original =>', 'when Market.Backtest.Execution_Failure => '
         'Check (Mode = Callback and Instance.Calls = 0, "construction boundary"); when Original =>'),
        (CORE, '   Success;\n   for Mode', '   Failure (Callback); return;\n   for Mode')])
    for fault in FAULTS:
        trial(head, *fault)
    trial(head)