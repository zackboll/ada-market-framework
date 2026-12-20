# SPDX-License-Identifier: Apache-2.0
"""Build each single edit in isolation; accept only its named runtime failure."""
import shutil
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
P = 'backtest/src/market-backtest-intraday-portfolios.adb'
V = 'validation/src/market-validation-intraday-holdouts-continuous.adb'
D = 'backtest/src/market-backtest-intraday-performance.adb'
FAULTS = [
    (P, 'Capture (True);', 'Capture (True, M.Digest (Input.all));', 'exit digest only'),
    (P, 'Released * Width - Stats.Missing_Openings,', 'Total.Present,', 'prefix coverage'),
    (P, 'Stats.Final, Stats.Final.Equity - Data.Settings.Starting_Capital);', 'Stats.Final, 0);', 'boundary profit'),
    (P, 'Stats.Cash_Deferrals, Pending, Stats.Stale_Held', 'Stats.Cash_Deferrals, 0, Stats.Stale_Held', 'boundary pending'),
    (P, 'Stats.Unresolved := Stats.Unresolved + 1;', 'Stats.Unresolved := Stats.Unresolved + 2;', 'EOF totals'),
    (P, 'Capture (True);', 'if I > 1 then Stats.Final := Initial (Settings.Starting_Capital); end if; Capture (True);', 'boundary'),
    (P, 'P.Desired := (Present => False);', 'P.Shares := 0.0; P.Desired := (Present => False);', 'boundary'),
    (P, 'P.Desired := (Present => False);', 'P.Basis := 0; P.Desired := (Present => False);', 'boundary'),
    (P, 'P.Desired := (Present => False);', 'exit when P.Unresolved.Present and then P.Desired.Target > P.Shares; P.Desired := (Present => False);', 'boundary'),
    (P, 'P.Desired := (Present => False);', 'exit when P.Unresolved.Present and then P.Desired.Target < P.Shares; P.Desired := (Present => False);', 'boundary'),
    (P, '                  Deferred := [others => False];', '                  null;', 'boundary'),
    (P, 'Capture (True);', 'if I > 1 then Data.Cells (Released, 1).Origin := 0; end if; Capture (True);', 'boundary'),
    (P, 'View.Origin.Label /= Snapshot.Info.Label', 'View.Origin.Sequence /= Snapshot.Info.Sequence', 'collision freshness'),
    (P, 'Notify (Batch, Account, Decisions);', 'if Segmented and Released = 1 and not M.Available (Batch, 1) then Account.Marks (1) := Warm.Marks (1); end if; Notify (Batch, Account, Decisions);', 'no warm mark import'),
    (P, 'M.Information (Next).Label <= Info.Available_At', 'M.Information (Next).Label < Info.Available_At', 'tie'),
    (V, 'A.Ordinal_At (Ranked, 1)', 'A.Ordinal_At (Ranked, A.Count (Ranked))', 'same winner'),
    (V, """function Train (Data : not null access constant M.Snapshot; Cap : O.Budget) return Sweep.Experiment is
        (Sweep.Run_Fixed (Values, Version, Cap, Data, Finance, Rate, Create, Policy));""",
     """Runs : Natural := 0;
      function Train (Data : not null access constant M.Snapshot; Cap : O.Budget) return Sweep.Experiment is
         Terms : P.Configuration := Finance;
      begin
         Runs := Runs + 1;
         if Runs = 2 then Terms.Starting_Capital := 11_000_000_000; end if;
         return Sweep.Run_Fixed (Values, Version, Cap, Data, Terms, Rate, Create, Policy);
      end Train;""", 'capital'),
    (V, 'Charge (Used.Records, Cap.Records, Live, 2);', "if I < Schedule'Last then Charge (Used.Records, Cap.Records, Live, 2); end if;", 'admission totals'),
    (D, 'First := I;', 'R.Peak := Current; First := I;', 'cross-fold release drawdown'),
    (D, 'Finish (S, Result.Sessions, Initial);', 'Finish (S, Result.Sessions, Initial); Result.Releases.Maximum_Drawdown := Result.Sessions.Maximum_Drawdown;', 'cross-fold release drawdown'),
    (P, 'if Outcome = Strategies.Completed then', 'if True then', 'preserve failure'),
    (V, 'Field (X.Deferred\'Image);', 'null;', 'continuous trace identity'),
]


def build(work):
    subprocess.run(['gprbuild', '-q', '-p', '-m2', '-j8', '-P', 'validation/tests/minute_continuous_tests.gpr',
                    '-cargs:Ada', '-O0', '-gnata', '-gnato'], cwd=work, check=True)
    return subprocess.run([work / 'build/bin/test_minute_continuous'], cwd=work, input='',
                          capture_output=True, text=True, timeout=60)


def invalidate(work, path):
    # GNAT and the linker can see equal timestamps on rapid edits. Force
    # recompilation of the changed unit, re-archiving and relinking.
    for obj in [*(work / 'build/obj').rglob(path.stem + '.o'), *(work / 'build/lib').glob('*.a')]:
        obj.unlink()
    (work / 'build/bin/test_minute_continuous').unlink()


with tempfile.TemporaryDirectory() as directory:
    work = Path(directory)
    for name in ('src', 'gpr', 'storage', 'sync', 'replay', 'strategies', 'backtest', 'optimization', 'validation',
                 'indicators', 'filesystem'):
        shutil.copytree(ROOT / name, work / name, ignore=shutil.ignore_patterns('build', '*.db'))

    def control():
        run = build(work)
        run.check_returncode()
        assert run.stdout == (work / 'validation/tests/minute_continuous_golden.txt').read_text()

    control()
    for unit, old, new, message in FAULTS:
        path = work / unit
        source = path.read_text()
        if source.count(old) != 1:
            raise ValueError(old)
        path.write_text(source.replace(old, new, 1))
        if message == 'tie':
            # Also remove the redundant rejection of tied origins in settlement.
            assert path.read_text().count('Pending.Origin.Available_At >= Info.Label') == 1
            path.write_text(path.read_text().replace('Pending.Origin.Available_At >= Info.Label',
                                                     'Pending.Origin.Available_At > Info.Label'))
        invalidate(work, path)
        result = build(work)
        if message == 'continuous trace identity':
            result.check_returncode()
            assert result.stdout != (work / 'validation/tests/minute_continuous_golden.txt').read_text(), message
        elif message == 'tie':
            assert result.returncode > 0 and 'ASSERTION_ERROR : strict opening' in result.stderr, result
        elif result.returncode <= 0 or f'ASSERTION_ERROR : {message}' not in result.stderr:
            raise AssertionError((message, result))
        print(message, result.stderr.strip(), flush=True)
        path.write_text(source)
        invalidate(work, path)
        control()
    print(len(FAULTS), 'mutations detected; clean controls passed')

    # Faults that valid market data cannot normally force. Exercise the real
    # runner's failed-Finish boundary and then reuse the same generic instance.
    test = work / 'validation/tests/test_minute_continuous.adb'
    original = test.read_text()
    portfolio = work / P
    clean = portfolio.read_text()
    for marker, phase in [('Reconcile (Data, Next, Deferred);', 'SETTLEMENT'),
                          ('Stage := Reconciliation;', 'RECONCILIATION')]:
        assert clean.count(marker) == 1
        assert clean.count('   package M renames Replay.Intraday;') == 1
        assert original.count('   for Kind in Rolling .. Expanding loop') == 1
        portfolio.write_text(clean.replace('   package M renames Replay.Intraday;',
            '   Inject : Boolean := True;\n   package M renames Replay.Intraday;').replace(
            marker, marker + '''
                        if Segmented and Current = 2 and Inject then
                           Inject := False;
                           raise Program_Error with "private injected message";
                        end if;'''))
        test.write_text(original.replace('   for Kind in Rolling .. Expanding loop', f'''
   Monitor.Reset;
   begin
      declare
         R : constant Live.Result := Run;
      begin
         raise Program_Error with "missing injected failure";
      end;
   exception
      when Error : Market.Backtest.Execution_Failure =>
         pragma Assert (Ada.Exceptions.Exception_Message (Error) = "fold 2 {phase}", "injected phase");
         pragma Assert (Monitor.Snapshot (Starts) = 6 and Monitor.Snapshot (Finishes) = 6 and
                        Monitor.Snapshot (Failed) = 1, "injected cleanup");
   end;
   for Kind in Rolling .. Expanding loop'''))
        invalidate(work, portfolio)
        control()
        portfolio.write_text(clean)
        test.write_text(original)
        invalidate(work, portfolio)
        control()
        print(phase, 'failure cleanup, reuse and restoration passed', flush=True)
