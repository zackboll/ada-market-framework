--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Example_Averages;
with Market.Backtest;
with Market.Bars;
with Market.Collection;
with Market.Replay;
with Market.Storage;

procedure Example_Backtest is
   package B renames Market.Bars;
   package BT renames Market.Backtest;
   package C renames Market.Collection;
   package R renames Market.Replay;
   package K renames Market.Storage;
   use type B.Price;

   function Key (Symbol : String) return K.Series is
     (B.Synthetic, To_Unbounded_String (Symbol), B.Synthetic_Feed, B.Raw,
      To_Unbounded_String ("1Day"), To_Unbounded_String ("USD"), To_Unbounded_String ("2024-01-01"));

   Dates : constant array (1 .. 8) of C.Date :=
     ("2024-01-02", "2024-01-03", "2024-01-04", "2024-01-05",
      "2024-01-08", "2024-01-09", "2024-01-10", "2024-01-11");
   type Prices is array (Dates'Range) of B.Price;
   --  Zero here is a fixture marker for an absent row, never a price.
   A : constant Prices := (90.0, 100.0, 120.0, 0.0, 0.0, 105.0, 85.0, 130.0);
   Z : constant Prices := (110.0, 100.0, 101.0, 102.0, 103.0, 0.0, 90.0, 120.0);

   Sessions : C.Session_Lists.Vector;
   Schedule : BT.Execution_Schedule (Dates'Range);
   Input : aliased R.Snapshot;
   Strategy : Example_Averages.Instance;

   procedure Read
     (Series : K.Series; First, Last : C.Timestamp; Limit : Positive;
      Visit : not null access procedure (Actual : K.Series; Item : B.Bar))
   is
      Symbol : constant String := To_String (Series.Symbol);
      Remaining : Natural := Limit;
   begin
      for I in Dates'Range loop
         declare
            Label : constant C.Timestamp := Dates (I) & "T05:00:00Z";
            Closing : constant B.Price := (if Symbol = "EXAMPLEA" then A (I) else Z (I));
            Opening : constant B.Price := Closing + 3.12345678;
         begin
            if Closing > 0.0 and then Label >= First and then Label <= Last then
               Visit (Series, B.Create (Symbol, Label, Opening, Opening, Closing, Closing, 0.0,
                                        Series.Provider, Series.Feed, Series.Adjustment));
               Remaining := Remaining - 1;
               exit when Remaining = 0;
            end if;
         end;
      end loop;
   end Read;
begin
   for I in Dates'Range loop
      Sessions.Append (C.Session'(Dates (I), Dates (I) & "T05:00:00Z", Dates (I) & "T21:15:00Z"));
      Schedule (I) := (Dates (I), Dates (I) & "T14:30:00Z");
   end loop;
   R.Admit (Input, (Dates (1), Dates (3), Dates (8), Dates (8) & "T23:59:59Z", R.Allow_Missing),
            C.Create_Calendar ("invented-us-daily", "America/New_York", Dates (1), Dates (8), Sessions, 8),
            (Key ("EXAMPLEZ"), Key ("EXAMPLEA")), Read'Access);
   Example_Averages.Configure (Strategy, (1, 3, 100.12345678, True));
   declare
      Run : constant BT.Result := BT.Run (Input'Access, Strategy, Schedule, 150.0, BT.Next_Session_Open);
   begin
      --  Includes final positions as well as the chronological decision/fill trace.
      BT.Write_Trace (Run, Ada.Text_IO.Put'Access);
      Ada.Text_IO.New_Line; --  Console framing, not part of the canonical trace.
   end;
end Example_Backtest;