--  SPDX-License-Identifier: Apache-2.0
--  One process per control; every Analyze call ends its own scope.
with Ada.Exceptions;
separate (Test_Benchmarks_Minute)
procedure Ownership is
   use Ada.Text_IO;
   Mode : constant String := Ada.Command_Line.Argument (2);
   Calls : constant Positive := Positive'Value (Ada.Command_Line.Argument (3));
   Date : constant String := "2024-02-29";
   Capital : constant Amount := 10_000_000_000;
   A, D : P.Observations (1 .. 1000);
   function Two (N : Natural) return String is
      S : constant String := Natural'Image (100 + N);
   begin
      return S (3 .. 4);
   end Two;
   function Stamp (I : Natural) return String is
     (Date & "T" & Two (I / 60) & ":" & Two (I mod 60) & ":00Z");
   procedure Attempt (Valid : Boolean) is
   begin
      declare
         Data : constant R.Result := R.Analyze (Capital, Capital, A, D, 250, 250, (1000, 1, 1001));
      begin
         Check (Valid and then R.Summary_Of (Data).Releases.Ties = 1000
                and then R.Session_At (Data, 1).Benchmark.Last.Equity = Capital, "ownership");
      end;
   exception
      when E : Market.Backtest.Performance.Invalid_Series =>
         Check (not Valid and then Ada.Exceptions.Exception_Message (E) =
                  (if Mode = "completion" then "injected completion" else "invalid evaluation"), "diagnostic");
   end Attempt;
begin
   for I in A'Range loop
      A (I) := ((True, I, Date, 1, Stamp (I - 1), Stamp (I), Market.Replay.Evaluation), Capital, 0, 0);
   end loop;
   D := A;
   if Mode = "strategy" then
      A (1000).Equity := -1;
   elsif Mode = "benchmark" then
      D (1000).Equity := -1;
   elsif Mode = "early" then
      D (1).Equity := -1;
   elsif Mode = "phase" then
      A (1).Timing.Stage := Market.Replay.Warm_Up;
   elsif Mode = "stale" then
      D (1000).Stale_Held := Market.Replay.Max_Series;
      D (1000).Stale_Flat := 1;
   elsif Mode = "completion" then
      --  Valid marker recognized only in the isolated fault-injection build.
      D (1000).Stale_Flat := 1;
   else
      Check (Mode = "valid", "mode");
   end if;
   for I in 1 .. Calls loop
      Attempt (Mode = "valid");
      Put_Line ("completed" & I'Image);
      Flush;
      if I in 5 | 150 then
         declare
            F : File_Type;
         begin
            Open (F, In_File, "/proc/self/status");
            while not End_Of_File (F) loop
               declare
                  Line : constant String := Get_Line (F);
               begin
                  if Line'Length >= 6 and then Line (1 .. 6) = "VmRSS:" then
                     Put_Line (Line);
                  end if;
               end;
            end loop;
            Close (F);
         end;
      end if;
   end loop;
   A (1).Timing.Stage := Market.Replay.Evaluation;
   A (1000).Equity := Capital;
   D := A;
   Attempt (True);
   Put_Line ("reuse passed");
end Ownership;
