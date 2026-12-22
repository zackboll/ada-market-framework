# SPDX-License-Identifier: Apache-2.0
"""Offline Linux benchmark for VALIDATION-014, three fresh O2 processes per row.

Capture is timed apart from the bootstrap. The simulated validation and passive
comparison are prepared first and excluded from every timing, but not from peak
RSS. Retained source bytes are the source's own measure; the heap growth is the
allocator's (mallinfo2) across the capture. Storage, charges and identities must
repeat exactly across processes. Source bytes must be equal at every release
density. Heap growth also depends on which free chunks malloc reuses, so between
densities it may differ by less than one byte per added release: anything kept
per release would cost more. Timings are hardware-dependent observations; nothing
here asserts a time limit.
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
with Market.Validation.Intraday.Holdouts.Continuous.Benchmarks.Sources;
with Market.Validation.Intraday.Holdouts.Continuous.Sources;
with Market.Validation.Statistics.Bootstrap;
with Market.Validation.Windows; use Market.Validation.Windows;
procedure Bench is
   package M renames Market.Replay.Intraday;
   package O renames Market.Optimization;
   package P renames Market.Backtest.Intraday.Portfolios;
   package B renames Market.Backtest.Intraday.Benchmarks;
   package S renames Market.Strategies;
   package Stat renames Market.Validation.Statistics;
   package Boot renames Stat.Bootstrap;
   use type Market.Replay.Phase, Market.Backtest.Money.Amount;
   Sessions : constant Positive := Positive'Value (Argument (1));
   Minutes : constant Positive := Positive'Value (Argument (2));
   Paired : constant Boolean := Argument (3) = "1";
   Block : constant Positive := Positive'Value (Argument (4));
   Replicates : constant Positive := Positive'Value (Argument (5));
   Retain : constant Boolean := Argument (6) = "1";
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
   package Active_Sources is new Live.Sources;
   package Paired_Sources is new Compared.Sources;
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
   X : constant Stat.Source := (if Paired then Paired_Sources.Capture (Other, Stat.Reject_Stale, Sessions)
                                else Active_Sources.Capture (Run, Stat.Reject_Stale, Sessions));
   T1 : constant Time := Clock;
   Grown : constant Long_Long_Integer := In_Use - Before;
   Cells : constant Long_Long_Integer := 21 * Long_Long_Integer (Replicates) + 20 * (2 + 3);
   T2 : constant Time := Clock;
   E : constant Boot.Result := Boot.Run
     (X, (1, 2, 2, (if Block = 1 then Boot.Independent else Boot.Circular_Block), Replicates, Sessions, Block, 140_014,
          250, Stat.Reject_Stale, 5_000, Retain, [9_500], [500, 9_500],
          [(Boot.Negative_Return, 0), (Boot.Negative_Excess, 0)]),
      (Sessions, Replicates, Sessions, Long_Long_Integer (Replicates) * Long_Long_Integer (Sessions), 3, 2,
       (if Retain then Replicates else 0), Cells));
   T3 : constant Time := Clock;
begin
   Put_Line (To_Duration (T1 - T0)'Image & To_Duration (T3 - T2)'Image & Stat.Source_Evidence (X).Count'Image &
             Stat.Retained_Bytes (X)'Image & Grown'Image & Boot.Payload_Bytes (E)'Image & Cells'Image & " " &
             Stat.Source_Evidence (X).ID & " " & Boot.Identity (E));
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

# sessions, releases per session, paired, block length, replicates, retained
MATRIX = [(n, m, paired, 1, 1000, 0) for n in (16, 64, 250, 1000) for m in (5, 60) for paired in (0, 1)]
MATRIX += [(250, 240, 0, 1, 1000, 0), (250, 240, 1, 1, 1000, 0), (250, 5, 1, 5, 1000, 0), (250, 5, 1, 5, 10000, 0),
           (250, 5, 1, 5, 10000, 1), (250, 5, 0, 5, 10000, 0), (1000, 5, 1, 20, 10000, 0)]


def sample(binary, row):
    with tempfile.TemporaryFile() as output:
        with subprocess.Popen([binary, *map(str, row)], stdout=output) as process:
            _, status, usage = os.wait4(process.pid, 0)
            process.returncode = os.waitstatus_to_exitcode(status)
        if process.returncode:
            raise RuntimeError(row)
        output.seek(0)
        capture, bootstrap, *rest = output.read().decode().split()
        return (float(capture), float(bootstrap)), tuple(rest), usage.ru_maxrss


def main():
    with tempfile.TemporaryDirectory() as directory:
        work = Path(directory)
        (work / 'bench.adb').write_text(PROBE)
        (work / 'bench.gpr').write_text(PROJECT)
        subprocess.run(['gprbuild', '-q', '-p', '-j8', '-P', work / 'bench.gpr'],
                       env=dict(os.environ, GPR_PROJECT_PATH=str(ROOT / 'gpr')), check=True, stderr=subprocess.DEVNULL)
        print('sessions minutes paired block replicates retained | capture_ms bootstrap_ms | rows source_B heap_B '
              'report_B cells periods | peak_KiB')
        held = {}
        for row in MATRIX:
            runs = [sample(work / 'bench', row) for _ in range(3)]
            assert len({r[1] for r in runs}) == 1, ('nondeterministic storage or identity', row)
            times = [statistics.median(column) * 1000 for column in zip(*(r[0] for r in runs))]
            rows, source, heap, report, cells, *_ = runs[0][1]
            releases = row[0] * row[1]
            first = held.setdefault((row[0], row[2]), (rows, source, int(heap), releases))
            drift, added = abs(first[2] - int(heap)), releases - first[3]
            assert first[:2] == (rows, source) and (drift < added if added else drift == 0), \
                ('retention depends on release density', row, drift, added)
            print(*row, '|', *(f'{t:.3f}' for t in times), '|', rows, source, heap, report, cells, row[0] * row[4], '|',
                  max(r[2] for r in runs), flush=True)
        print('identities, charges and storage identical across three fresh processes per row;')
        print('source bytes equal at every release density; heap growth differs by under one byte per added release')


if __name__ == '__main__':
    main()
