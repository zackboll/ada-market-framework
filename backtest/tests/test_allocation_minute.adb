--  SPDX-License-Identifier: Apache-2.0
--  Run test_allocation_minute without arguments (docs/intraday-allocation.md).
--  Synthetic admission, aliasing and daily parity controls. Failures propagate.
with Ada.Text_IO;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Market.Backtest.Allocation;
with Market.Backtest.Intraday.Allocation;
with Market.Backtest.Intraday.Portfolios.Allocation_Checks;
with Market.Backtest.Money;
with Market.Backtest.Portfolios;
with Market.Collection.Intraday;
with Market.Replay.Intraday;
with Market.Strategies.Intraday;
with Replay_Test_Data;

procedure Test_Allocation_Minute is
   package D renames Replay_Test_Data;
   package Daily renames Market.Backtest.Allocation;
   package P renames Market.Backtest.Portfolios;
   package X renames Market.Backtest.Intraday.Portfolios;
   package A renames Market.Backtest.Intraday.Allocation;
   package S renames Market.Strategies;
   package M renames Market.Replay.Intraday;
   package C renames Market.Collection.Intraday;
   package USD renames Market.Backtest.Money;
   use type A.Allocation_Plan, USD.Amount, A.Totals, A.Commitments, Daily.Allocation_Row, S.Quantity;
   Capital : constant USD.Amount := 100 * USD.Scale + 1;
   Config : constant X.Configuration :=
     (Capital, 10.0, (USD.Scale, 37), 17, X.Cash_Constrained_Next_Eligible_Minute_Open);
   Limits : constant A.Configuration := (6_000, 9_000, 1_000, 8.0);
   function Orders (Keys : Market.Replay.Series_List) return A.Request_List is
     (4 => (2, Keys (2), 3.0, 0), 5 => (1, Keys (1), 6.0, A.Priority'Last));
   type Row_Array is array (1 .. 2) of Daily.Allocation_Row;
   type Reference is new P.Account_Strategy with record
      Summary : Daily.Totals;
      Projection : Daily.Commitments;
      Rows : Row_Array;
   end record;
   overriding procedure Start (Self : in out Reference) is null;
   overriding procedure Finish (Self : in out Reference; Outcome : S.Run_Outcome) is null;
   overriding procedure On_Account_Release
     (Self : in out Reference; Batch : Market.Replay.Batch; Account : P.Account_Snapshot;
      Decisions : in out S.Decision_Set) is
      Plan : constant Daily.Allocation_Plan := Daily.Plan
        (Account, Batch, (6_000, 9_000, 1_000, 8.0, Config.Commission, Config.Slippage), Orders (D.Keys (2)));
   begin
      Self.Summary := Daily.Summary (Daily.Before (Plan));
      Self.Projection := Daily.Projected (Plan);
      for J in Self.Rows'Range loop
         Self.Rows (J) := Daily.Allocation_At (Plan, J);
      end loop;
   end On_Account_Release;
   Expected : Reference;
   type Consumer is new X.Account_Strategy with record
      Policy : A.Configuration := Limits;
      Previous : M.Batch;
      Calls : Natural := 0;
   end record;
   overriding procedure Start (Self : in out Consumer) is null;
   overriding procedure Finish (Self : in out Consumer; Outcome : S.Run_Outcome) is null;
   overriding procedure On_Account_Release
     (Self : in out Consumer; Batch : M.Batch; Account : X.Account_Snapshot;
      Decisions : in out S.Intraday.Decision_Set) is
      Keys : constant Market.Replay.Series_List := [M.Key_At (Batch, 1), M.Key_At (Batch, 2)];
      Requests : A.Request_List := Orders (Keys);
      procedure Reject (List : A.Request_List; Other : M.Batch := Batch) is
      begin
         declare
            Bad : constant A.Allocation_Plan := A.Plan (Account, Other, Limits, List);
         begin
            raise Program_Error with A.Instrument_Count (Bad)'Image;
         end;
      exception
         when A.Invalid_Request => null;
      end Reject;
   begin
      Self.Calls := Self.Calls + 1;
      if Self.Calls = 2 then
         Reject ([], Self.Previous);
         X.Allocation_Checks.Check (Account, Batch);
         return;
      end if;
      Self.Previous := Batch;
      Reject ([(0, Keys (1), 0.0, 0)]);
      Reject ([(3, Keys (1), 0.0, 0)]);
      Reject ([(1, Keys (2), 0.0, 0)]);
      Reject ([(1, Keys (1), -0.00000001, 0)]);
      Reject ([Requests (4), Requests (4)]);
      Reject ([Requests (4), Requests (5), Requests (4)]);
      Requests (4).Key.Asof := To_Unbounded_String ("2001-01-01");
      Reject (Requests);
      Requests := Orders (Keys);
      declare
         Plan : constant A.Allocation_Plan := A.Plan (Account, Batch, Self.Policy, Requests);
      begin
         pragma Assert (Plan = A.Plan (Account, Batch, Limits, [Requests (5), Requests (4)]));
         Self.Policy.Cash_Reserve := 10_000;
         pragma Assert (Plan /= A.Plan (Account, Batch, Self.Policy, Requests));
         pragma Assert (A.Projected (A.Plan (Account, Batch, Self.Policy, Requests)).Purchase_Cost = 0);
         Requests (4).Target := 0.0;
         pragma Assert (A.Summary (A.Before (Plan)) = Expected.Summary and A.Projected (Plan) = Expected.Projection);
         for J in 1 .. 2 loop
            declare
               R : constant A.Allocation_Row := A.Allocation_At (Plan, J);
            begin
               pragma Assert (Expected.Rows (J) = Daily.Allocation_Row'
                              (R.Requested, R.Outcome, R.Publish, R.Final_Target, R.Estimated_Cost, R.Reasons));
            end;
         end loop;
      end;
   end On_Account_Release;
   Day : constant String := "2000-01-01";
   First : constant D.C.Timestamp := Day & "T14:30:00Z";
   Last : constant D.C.Timestamp := Day & "T14:31:00Z";
   Spans : C.Interval_Lists.Vector;
   Input : aliased M.Snapshot;
   Keys : Market.Replay.Series_List := D.Keys (2);
   procedure Read (Key : D.S.Series; First, Last : D.C.Timestamp; Limit : Positive;
                   Visit : not null access procedure (Actual : D.S.Series; Item : D.B.Bar)) is
   begin
      if First <= Test_Allocation_Minute.First then
         Visit (Key, D.Bar (Key, Test_Allocation_Minute.First, 1));
      end if;
      if Key.Symbol = Keys (2).Symbol and Last >= Test_Allocation_Minute.Last then
         Visit (Key, D.Bar (Key, Test_Allocation_Minute.Last, 2));
      end if;
   end Read;
   Success : array (1 .. 2) of Boolean := [others => False];
   task type Worker (Id : Positive);
   task body Worker is
      Strategy : Consumer;
      Result : constant X.Result := X.Run_With_Account (Input'Access, Strategy, Config);
   begin
      Success (Id) := Strategy.Calls = 2 and X.Summary (Result).Intentions = 0 and X.Summary (Result).Final.Cash = Capital;
   end Worker;
begin
   declare
      Calendar : constant D.C.Session_Calendar := D.Schedule (1);
      Source : aliased Market.Replay.Snapshot;
   begin
      D.Generate (Source, D.Settings (Calendar), Calendar, Keys);
      declare
         Result : constant P.Result := P.Run_With_Account
           (Source'Access, Expected, [1 => (Day, First)],
            (Capital, 10.0, Config.Commission, Config.Slippage, P.Cash_Constrained_Next_Open, 252));
      begin
         pragma Assert (P.Instrument_Count (Result) = 2);
      end;
   end;
   for Key of Keys loop
      Key.Timeframe := To_Unbounded_String ("1Min");
   end loop;
   Spans.Append (C.Interval'(Day, First, Day & "T14:32:00Z"));
   M.Admit (Input, (First, First, Last, 0, Day & "T14:32:00Z", Market.Replay.Allow_Missing),
            C.Create ("demo", "UTC", Day, Day, Spans), Keys, Read'Access);
   declare
      Left : Worker (1);
      Right : Worker (2);
   begin
      null;
   end;
   pragma Assert (Success (1) and Success (2));
   Ada.Text_IO.Put_Line ("minute allocation: daily parity, malformed input, defensive states, concurrency and discard passed");
end Test_Allocation_Minute;
