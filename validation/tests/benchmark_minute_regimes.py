# SPDX-License-Identifier: Apache-2.0
"""Linux/GNAT synthetic regime benchmark using the VALIDATION-014 workload.

Exclude admission and simulation from timings, include both in process RSS.
Measure retained heap with mallinfo2 while timeline and report are live.
"""
import os
from pathlib import Path
import statistics
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]

PROBE = r'''with Ada.Calendar; with Ada.Calendar.Formatting;
with Ada.Command_Line; use Ada.Command_Line;
with Ada.Real_Time; use Ada.Real_Time;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Interfaces.C; use Interfaces.C;
with Market.Backtest.Intraday.Benchmarks;
with Market.Backtest.Intraday.Portfolios;
with Market.Backtest.Money;
with Market.Bars;
with Market.Collection.Intraday;
with Market.Optimization.Intraday_Analysis; use Market.Optimization.Intraday_Analysis;
with Market.Optimization.Intraday_Sweeps;
with Market.Replay.Intraday;
with Market.Storage;
with Market.Strategies.Intraday;
with Market.Validation.Intraday.Holdouts.Continuous.Benchmarks.Attribution;
with Market.Validation.Intraday.Holdouts.Continuous.Attribution;
with Market.Validation.Intraday.Regimes.Analysis;
with Market.Validation.Windows; use Market.Validation.Windows;
procedure Bench is
   package M renames Market.Replay.Intraday;
   package O renames Market.Optimization;
   package P renames Market.Backtest.Intraday.Portfolios;
   package B renames Market.Backtest.Intraday.Benchmarks;
   package S renames Market.Strategies;
   package G renames Market.Validation.Intraday.Regimes;
   use type Market.Replay.Phase, Market.Backtest.Money.Amount;
   Sessions : constant Positive := Positive'Value (Argument (1));
   Minutes : constant Positive := Positive'Value (Argument (2));
   Paired : constant Boolean := Argument (3) = "1";
   Days : constant Positive := Sessions + 1;
   Origin : constant Ada.Calendar.Time := Ada.Calendar.Formatting.Time_Of (2020, 1, 1);
   type Heap is array (1 .. 10) of size_t with Convention => C;
   type Heap_Info is record
      Fields : Heap;
   end record with Convention => C;
   function Mallinfo2 return Heap_Info with Import, Convention => C, External_Name => "mallinfo2";
   --  Bytes in use in arenas plus bytes in mapped blocks.
   function In_Use return Long_Long_Integer is
      H : constant Heap_Info := Mallinfo2;
   begin
      return Long_Long_Integer (H.Fields (8) + H.Fields (5));
   end In_Use;
   function Date (D : Positive) return String is
     (Ada.Calendar.Formatting.Image (Ada.Calendar."+" (Origin, Duration (86_400 * (D - 1)))) (1 .. 10));
   function Stamp (D, I : Positive) return String is
      H : constant String := Integer'Image (114 + (I + 29) / 60);
      N : constant String := Integer'Image (100 + (I + 29) mod 60);
   begin
      return Date (D) & "T" & H (3 .. 4) & ":" & N (3 .. 4) & ":00Z";
   end Stamp;
   Key : constant Market.Storage.Series :=
     (Market.Bars.Synthetic, To_Unbounded_String ("A"), Market.Bars.Synthetic_Feed, Market.Bars.Raw,
      To_Unbounded_String ("1Min"), To_Unbounded_String ("USD"), To_Unbounded_String (Date (1)));
   procedure Read (Series : Market.Storage.Series; First, Last : Market.Collection.Timestamp; Limit : Positive;
                   Visit : not null access procedure (Actual : Market.Storage.Series; Item : Market.Bars.Bar)) is
      Sent : Natural := 0;
   begin
      for D in 1 .. Days loop
         if Date (D) >= First (1 .. 10) and Date (D) <= Last (1 .. 10) then
            for I in 1 .. Minutes loop
               if Stamp (D, I) >= First and Stamp (D, I) <= Last then
                  declare
                     X : constant Market.Bars.Price := Market.Bars.Price (10 + (D * 7 + I * 3) mod 5);
                  begin
                     Visit (Series, Market.Bars.Create ("A", Stamp (D, I), X, X, X, X, 1.0, Series.Provider,
                            Series.Feed, Series.Adjustment));
                     Sent := Sent + 1;
                     if Sent = Limit then
                        return;
                     end if;
                  end;
               end if;
            end loop;
         end if;
      end loop;
   end Read;
   function Fixture (Evaluation : Positive) return M.Snapshot is
      Spans : Market.Collection.Intraday.Interval_Lists.Vector;
   begin
      for D in 1 .. Days loop
         Spans.Append (Market.Collection.Intraday.Interval'(Date (D), Stamp (D, 1), Stamp (D, Minutes + 1)));
      end loop;
      return Input : M.Snapshot do
         M.Admit (Input, (Stamp (1, 1), Stamp (Evaluation, 1), Stamp (Days, Minutes), 0, Stamp (Days, Minutes + 1),
                          Market.Replay.Allow_Missing),
                  Market.Collection.Intraday.Create ("bench", "UTC", Date (1), Date (Days), Spans), [Key], Read'Access);
      end return;
   end Fixture;
   function Shape (Size : Natural) return O.Extents is ([Size]);
   function Field (Size : Natural; Axis : Positive; Index : Natural) return String is
     (if Index = 0 then "rule" else Index'Image);
   function Build (Size : Natural; Indices : O.Coordinates) return Positive is (Indices (1));
   function Encode (Item : Positive) return String is (Item'Image);
   function Admit (Item : Positive; Settings : P.Configuration) return Boolean is (True);
   package Sweep is new O.Intraday_Sweeps (Positive, Natural, Shape, Field, Build, Encode, Admit);
   package Validation is new Market.Validation.Intraday.Holdouts (Sweep);
   package Live is new Validation.Continuous;
   package Compared is new Live.Benchmarks;
   package Solo is new Live.Attribution;
   package Pair is new Compared.Attribution;
'''

PROBE += r'''   type Rule is limited new S.Intraday.Strategy with null record;
   overriding procedure Start (Self : in out Rule) is null;
   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome) is null;
   overriding procedure On_Release (Self : in out Rule; Batch : M.Batch; Decisions : in out S.Intraday.Decision_Set) is
      Clock : constant M.Release := M.Information (Batch);
   begin
      if Clock.Stage = Market.Replay.Evaluation then
         S.Intraday.Set_Target (Decisions, 1, M.Key_At (Batch, 1), S.Quantity (1 + Clock.Sequence mod 3));
      end if;
   end On_Release;
   function Create (Item : Positive; Finance : P.Configuration) return S.Intraday.Strategy'Class is
   begin
      return R : Rule do
         null;
      end return;
   end Create;
   Source : constant Sweep.Provenance :=
     (To_Unbounded_String ("bench"), To_Unbounded_String ("1"), To_Unbounded_String ("all"));
   Config : constant P.Configuration :=
     (10_000 * Market.Backtest.Money.Scale, 100.0, (0, 0), 0, P.Cash_Constrained_Next_Eligible_Minute_Open);
   Split : constant Configuration :=
     (Fixed_Holdout, 1, Days * Minutes, 1, Session_Length (Sessions), Session_Length (Sessions), 0, 0, Reject);
   Run : constant Live.Result := Live.Run_Fixed
     (Fixture (1), Split, 1, Source, Config, 250, [others => <>], [(Final_Equity, Maximize)], Create'Access);
   Passive : aliased constant M.Snapshot := Fixture (2);
   Other : constant Compared.Comparison :=
     Compared.Compare (Run, Passive'Access, (B.Fixed_Shares, Key, 100.0), Config, 250);
   Before : constant Long_Long_Integer := In_Use;
   T0 : constant Time := Clock;
   Timeline : constant G.Timeline := G.Classify
     (Passive'Access, 1, Minutes + 1, Days * Minutes, G.Last_Represented,
      (5, 100, 10, 200, 1), (Days * Minutes, Days, 11, Sessions, 49));
   T1 : constant Time := Clock;
   Bound : constant G.Analysis.Limits := (Days * Minutes, Sessions, 7, Sessions);
   Result : constant G.Analysis.Report := (if Paired then Pair.Attribute (Other, Timeline, Bound)
                                          else Solo.Attribute (Run, Timeline, Bound));
   T2 : constant Time := Clock;
   Grown : constant Long_Long_Integer := In_Use - Before;
begin
   Put_Line (To_Duration (T1 - T0)'Image & To_Duration (T2 - T1)'Image & Result.Scheduled'Image &
             Grown'Image & " " & Result.Calendar & " " & Result.ID);
end Bench;
'''

PROJECT = '''with "market_validation.gpr";
project Bench is
   for Source_Dirs use (".");
   for Main use ("bench.adb");
   for Object_Dir use "obj";
   for Exec_Dir use ".";
   package Compiler is
      for Default_Switches ("Ada") use ("-gnat2022", "-O2", "-gnata", "-gnato");
   end Compiler;
end Bench;
'''

MATRIX = [(n, m, pair) for n in (16, 64, 250, 1000) for m in (5, 60, 240)
          if (n + 1) * m <= 100000 for pair in (0, 1)]


def sample(binary, row):
    with tempfile.TemporaryFile() as output:
        with subprocess.Popen([binary, *map(str, row)], stdout=output) as process:
            _, status, usage = os.wait4(process.pid, 0)
            process.returncode = os.waitstatus_to_exitcode(status)
        if process.returncode:
            raise RuntimeError(row)
        output.seek(0)
        classify, attribute, *rest = output.read().decode().split()
        return (float(classify), float(attribute)), tuple(rest), usage.ru_maxrss


def main():
    with tempfile.TemporaryDirectory() as directory:
        work = Path(directory)
        (work / 'bench.adb').write_text(PROBE)
        (work / 'bench.gpr').write_text(PROJECT)
        subprocess.run(['gprbuild', '-q', '-p', '-j6', '-P', work / 'bench.gpr', '--subdirs=v16-O2', '-cargs:Ada', '-O2'],
                       env=dict(os.environ, GPR_PROJECT_PATH=str(ROOT / 'gpr')), check=True)
        print('sessions minutes paired | classify_ms attribute_ms | retained_heap_bytes peak_RSS_KiB')
        for row in MATRIX:
            runs = [sample(work / 'v16-O2/bench', row) for _ in range(3)]
            assert len({r[1][-2:] for r in runs}) == 1
            assert all(int(r[1][0]) == row[0] for r in runs)
            times = [statistics.median(c) * 1000 for c in zip(*(r[0] for r in runs))]
            print(*row, '|', *(f'{t:.3f}' for t in times), '|',
                  statistics.median(int(r[1][1]) for r in runs), max(r[2] for r in runs), flush=True)
        print('Median of three fresh O2 processes; identities stable. RSS includes simulations.')


if __name__ == '__main__':
    main()
