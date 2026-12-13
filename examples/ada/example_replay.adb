--  SPDX-License-Identifier: Apache-2.0

--  Admits two invented daily series over a four-session calendar into a
--  replay snapshot, then replays it and prints what each release makes
--  visible. EXAMPLEB has no bar for the second session.

with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Bars;
with Market.Collection;
with Market.Replay;
with Market.Storage;

procedure Example_Replay is
   package B renames Market.Bars;
   package C renames Market.Collection;
   package R renames Market.Replay;
   package K renames Market.Storage;
   use type B.Price;

   --  Replay keys are daily series: the timeframe must be 1Day.
   function Key (Symbol : String) return K.Series is
     (B.Synthetic, To_Unbounded_String (Symbol), B.Synthetic_Feed, B.Raw,
      To_Unbounded_String ("1Day"), To_Unbounded_String ("USD"),
      To_Unbounded_String ("2024-01-01"));

   Dates : constant array (1 .. 4) of C.Date :=
     ["2024-01-02", "2024-01-03", "2024-01-04", "2024-01-05"];
   type Prices is array (Dates'Range) of B.Price;
   --  Zero marks a missing bar in this table; it is never a price.
   Closes_A : constant Prices := [10.0, 11.0, 12.0, 13.0];
   Closes_B : constant Prices := [20.0, 0.0, 19.0, 18.0];

   Sessions : C.Session_Lists.Vector;
   Input    : aliased R.Snapshot;

   --  Stands in for a store: visits the bars of one key within the UTC
   --  range, in timestamp order, up to Limit bars. Labels are midnight New
   --  York time on each session's date.
   procedure Read
     (Series : K.Series; First, Last : C.Timestamp; Limit : Positive;
      Visit  : not null access procedure (Actual : K.Series; Item : B.Bar))
   is
      Symbol    : constant String := To_String (Series.Symbol);
      Remaining : Natural := Limit;
   begin
      for Day in Dates'Range loop
         declare
            Label   : constant C.Timestamp := Dates (Day) & "T05:00:00Z";
            Closing : constant B.Price :=
              (if Symbol = "EXAMPLEA" then Closes_A (Day) else Closes_B (Day));
         begin
            if Closing > 0.0 and then Label >= First and then Label <= Last then
               Visit (Series, B.Create (Symbol, Label, Closing, Closing, Closing, Closing,
                                        100.0, Series.Provider, Series.Feed,
                                        Series.Adjustment));
               Remaining := Remaining - 1;
               exit when Remaining = 0;
            end if;
         end;
      end loop;
   end Read;
begin
   --  Each session's bar becomes visible at its eligibility instant, after
   --  the 16:00 New York close.
   for Day in Dates'Range loop
      Sessions.Append
        (C.Session'(Dates (Day), Dates (Day) & "T05:00:00Z", Dates (Day) & "T21:15:00Z"));
   end loop;

   --  Sessions 1 and 2 are warm-up; evaluation starts with session 3.
   --  Admit sorts the keys into slots, so EXAMPLEA takes slot 1.
   R.Admit
     (Target   => Input,
      Request  =>
        (Replay_Start        => Dates (1),
         Evaluation_Start    => Dates (3),
         Replay_End          => Dates (4),
         Availability_Cutoff => Dates (4) & "T23:59:59Z",
         Missing             => R.Allow_Missing),
      Calendar =>
        C.Create_Calendar ("example-daily", "America/New_York", Dates (1), Dates (4),
                           Sessions, Session_Limit => 4),
      Keys     => [Key ("EXAMPLEB"), Key ("EXAMPLEA")],
      Read     => Read'Access);
   Put_Line ("series:" & R.Series_Count (Input)'Image
             & ", releases:" & R.Release_Count (Input)'Image);
   Put_Line ("snapshot digest: " & R.Digest (Input));

   declare
      Run   : R.Session := R.Initialize (Input'Access);
      Batch : R.Batch;
   begin
      Put_Line ("before the first Advance, a release occurred: "
                & R.Current (Run).Occurred'Image);
      while R.Has_Next (Run) loop
         R.Advance (Run, Batch);
         declare
            Info : constant R.Release := R.Information (Batch);
         begin
            Put_Line ("release" & Info.Sequence'Image & " " & Info.Day & " "
                      & Info.Stage'Image & ", visible from " & Info.Available_At);
            for Slot in 1 .. R.Series_Count (Batch) loop
               Put ("  " & To_String (R.Key_At (Batch, Slot).Symbol) & ": ");
               if R.Available (Batch, Slot) then
                  Put_Line ("close"
                            & B.Price'Image (B.Close_Price (R.Observation (Batch, Slot))));
               else
                  Put_Line ("no bar in this release");
               end if;
            end loop;
         end;
      end loop;
   end;
end Example_Replay;
