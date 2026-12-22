--  SPDX-License-Identifier: Apache-2.0
with Ada.Strings.Fixed;
with Ada.Real_Time; use Ada.Real_Time;
with Ada.Strings.Unbounded;
with Ada.Unchecked_Deallocation;
with GNAT.SHA256;
with Market.Backtest.Costs;
with Market.Backtest.Money;

package body Market.Backtest.Intraday.Benchmarks is
   package P renames Portfolios;
   package M renames Replay.Intraday;
   package I renames Strategies.Intraday;
   package R renames Performance.Relative;
   package H renames GNAT.SHA256;
   use type Costs.Commission;
   use type Costs.Slippage_Rate;
   use Ada.Strings.Unbounded;
   use type Money.Amount;
   use type P.Execution_Model;
   use type Replay.Phase;
   use type Storage.Series;
   use type Strategies.Target_Quantity;

   type Passive (Mode : Kind) is new I.Strategy with record
      Choice : Definition (Mode);
      Settings : P.Configuration;
      Slot : Natural;
      Chosen : Boolean := False;
      Starts : Natural := 0;
   end record;
   overriding procedure Start (Self : in out Passive);
   overriding procedure Finish (Self : in out Passive; Outcome : Strategies.Run_Outcome);
   overriding procedure On_Release
     (Self : in out Passive; Batch : M.Batch; Decisions : in out I.Decision_Set);

   --  Counts at the runner's Start call, not in Compare, so a portfolio run
   --  is counted however it was requested. Shared by all tasks.
   protected Portfolio_Runs is
      procedure Add;
      function Total return Long_Long_Integer;
   private
      Value : Long_Long_Integer := 0;
   end Portfolio_Runs;
   protected body Portfolio_Runs is
      procedure Add is
      begin
         Value := Value + 1;
      end Add;
      function Total return Long_Long_Integer is (Value);
   end Portfolio_Runs;
   function Portfolio_Starts return Long_Long_Integer is (Portfolio_Runs.Total);

   overriding procedure Start (Self : in out Passive) is
   begin
      Portfolio_Runs.Add;
      Self.Starts := Self.Starts + 1;
      Self.Chosen := False;
   end Start;

   overriding procedure Finish (Self : in out Passive; Outcome : Strategies.Run_Outcome) is null;

   overriding procedure On_Release
     (Self : in out Passive; Batch : M.Batch; Decisions : in out I.Decision_Set)
   is
      Target : Strategies.Target_Quantity;
   begin
      if Self.Mode = Cash or else Self.Chosen or else M.Information (Batch).Stage /= Replay.Evaluation
        or else not M.Available (Batch, Self.Slot)
      then
         return;
      end if;
      if Self.Mode = Fixed_Shares then
         Target := Self.Choice.Shares;
      else
         declare
            Capital : constant Money.Amount := Self.Settings.Starting_Capital;
            Rate : constant Money.Amount := Money.Amount (Self.Choice.Allocation);
            --  Split before multiplication, flooring only the budget. This
            --  budget includes fees, not just exposure. The completed close
            --  is the reference; a future opening may defer this exact target.
            Budget : constant Money.Amount := (Capital / 10_000) * Rate + (Capital rem 10_000) * Rate / 10_000;
            Price : constant Bars.Price := Costs.Execution_Price
              (Bars.Close_Price (M.Observation (Batch, Self.Slot)), Buy, Self.Settings.Slippage);
         begin
            Target := Sizing.Cash_Budget (Budget, Price, Self.Settings.Commission, Self.Settings.Ceiling);
         end;
      end if;
      I.Set_Target (Decisions, Self.Slot, Self.Choice.Key, Target);
      --  Omitting all later decisions preserves the pending target as well as
      --  completed holdings. EOF is not a sell signal.
      Self.Chosen := True;
   end On_Release;

   procedure Frame (Hash : in out H.Context; Value : String) is
   begin
      H.Update (Hash, Ada.Strings.Fixed.Trim (Value'Length'Image, Ada.Strings.Left) & ":" & Value);
   end Frame;

   function Trace (Ledger : P.Result) return R.Digest is
      Hash : H.Context := H.Initial_Context;
      procedure Write (Bytes : String) is
      begin
         H.Update (Hash, Bytes);
      end Write;
   begin
      P.Write_Trace (Ledger, Write'Access);
      return H.Digest (Hash);
   end Trace;

   function Benchmark_Identity (Choice : Definition; Trace_ID : R.Digest) return R.Digest is
      Hash : H.Context := H.Initial_Context;
   begin
      Frame (Hash, "market-passive-benchmark-minute-v1");
      Frame (Hash, Trace_ID);
      Frame (Hash, Choice.Mode'Image);
      if Choice.Mode /= Cash then
         Frame (Hash, Bars.Image (Choice.Key.Provider));
         Frame (Hash, To_String (Choice.Key.Symbol));
         Frame (Hash, Bars.Image (Choice.Key.Feed));
         Frame (Hash, Bars.Image (Choice.Key.Adjustment));
         Frame (Hash, To_String (Choice.Key.Timeframe));
         Frame (Hash, To_String (Choice.Key.Currency));
         Frame (Hash, To_String (Choice.Key.Asof));
         Frame (Hash, Ada.Strings.Fixed.Trim
           ((if Choice.Mode = Fixed_Shares then Choice.Shares'Image else Choice.Allocation'Image), Ada.Strings.Left));
      end if;
      return H.Digest (Hash);
   end Benchmark_Identity;

   function Compare
     (Strategy : P.Result; Input : not null access constant M.Snapshot;
      Choice : Definition; Settings : P.Configuration; Strategy_Rate, Benchmark_Rate : Performance.Frequency;
      Limits : Budget; Profile : access Timings := null;
      Inspect : access procedure (Ledger : P.Result) := null) return Result
   is
      Started : constant Time := Clock;
      Active : constant P.Configuration := P.Settings_Of (Strategy);
      N : constant Natural := P.Valuation_Count (Strategy);
      Total : constant M.Coverage := M.Totals (Input.all);
      Width : constant Positive := M.Series_Count (Input.all);
      Slot, Count, Days : Natural := 0;
      Prior : Collection.Date := (others => ' ');
   begin
      if Total.Releases > Limits.Scheduled or else Total.Releases > Limits.Slots / Width then
         raise R.Limit_Exceeded with "passive geometry";
      end if;
      R.Admit (N, 1, Limits.Rows);
      if Active.Starting_Capital /= Settings.Starting_Capital or else Active.Commission /= Settings.Commission
        or else Active.Model /= Settings.Model or else Active.Slippage /= Settings.Slippage
        or else Strategy_Rate /= Benchmark_Rate
      then
         raise R.Incompatible with "minute finance";
      end if;
      P.Check_Configuration (Input.all, Settings);
      if Choice.Mode /= Cash then
         for J in 1 .. Width loop
            if M.Key_At (Input.all, J) = Choice.Key then
               Slot := J;
            end if;
         end loop;
         if Slot = 0 or else (Choice.Mode = Fixed_Shares and then Choice.Shares > Settings.Ceiling) then
            raise Invalid_Definition;
         end if;
      end if;

      --  Walk a separate cursor before Start. Missing batches count; local
      --  sequence and interval ordinals need not match across replays.
      declare
         Cursor : M.Session := M.Initialize (Input);
         Batch : M.Batch;
      begin
         while M.Has_Next (Cursor) loop
            M.Advance (Cursor, Batch);
            declare
               T : constant Minute_Timing := M.Information (Batch);
            begin
               if T.Stage = Replay.Evaluation then
                  Count := Count + 1;
                  if Count > N then
                     raise R.Incompatible;
                  end if;
                  R.Check (P.Valuation_At (Strategy, Count).Timing, T);
                  if Count = 1 or else T.Day /= Prior then
                     Days := Days + 1;
                     Prior := T.Day;
                  end if;
               end if;
            end;
         end loop;
      end;
      if Count /= N then
         raise R.Incompatible;
      end if;
      R.Admit (N, Days, Limits.Rows);
      declare
         Self : Passive (Choice.Mode) := (I.Strategy with Choice.Mode, Choice, Settings, Slot, False, 0);
         Admitted : constant Time := Clock;
         Ledger : constant P.Result := P.Run (Input, Self, Settings);
         Ran : constant Time := Clock;
         Log : Evidence;
         Times : aliased R.Timings;
         Hash : H.Context := H.Initial_Context;
         Encoded : Time;
      begin
         Log.Passive_Runs := Self.Starts;
         Log.Strategy_Settings := Active;
         Log.Benchmark_Settings := Settings;
         Log.Account := P.Summary (Ledger);
         if Slot /= 0 then
            declare
               Position : constant P.Position := P.Position_At (Ledger, Slot);
            begin
               Log.Held := Position.Shares;
               Log.Desired := Position.Desired;
               Log.Unresolved := Position.Unresolved;
            end;
         end if;
         if Log.Account.Buys > 0 then
            for J in 1 .. P.Event_Count (Ledger) loop
               declare
                  use type P.Disposition;
                  E : constant P.Opening_Event := P.Event_At (Ledger, J);
               begin
                  if E.Outcome = P.Filled then
                     Log.Fill := (True, E, P.Minute_At (Ledger, E.Sequence));
                     exit;
                  end if;
               end;
            end loop;
         end if;
         Encoded := Clock;
         Log.Strategy_Trace := Trace (Strategy);
         Log.Benchmark_Trace := Trace (Ledger);
         Log.Benchmark_ID := Benchmark_Identity (Choice, Log.Benchmark_Trace);
         return Item : Result :=
           (Ada.Finalization.Limited_Controlled with Choice.Mode, Choice, Log, null) do
            Item.Curve := new R.Result'
              (R.Analyze (Strategy, Ledger, Strategy_Rate, Benchmark_Rate, Limits.Rows, Times'Access));
            Frame (Hash, "market-benchmark-comparison-minute-v1");
            Frame (Hash, Log.Strategy_Trace);
            Frame (Hash, Log.Benchmark_ID);
            Frame (Hash, R.Summary_Of (Item.Curve.all).Identity);
            Item.Log.Comparison_ID := H.Digest (Hash);
            Times.Identity := To_Duration (Clock - Encoded) - Times.Construction - Times.Analytics;
            --  Borrowed ledger, complete evidence; failure discards Item and
            --  leaves Profile untouched. Its time is excluded from Profile.
            if Inspect /= null then
               Inspect (Ledger);
            end if;
            if Profile /= null then
               Profile.all := (To_Duration (Admitted - Started), To_Duration (Ran - Admitted), Times);
            end if;
         end return;
      end;
   end Compare;

   procedure Free is new Ada.Unchecked_Deallocation (R.Result, Handle);
   overriding procedure Finalize (Item : in out Result) is
   begin
      Free (Item.Curve);
   end Finalize;

   function Execution (Item : Result) return Evidence is (Item.Log);
   function Policy_Of (Item : Result) return Definition is (Item.Choice);
   function Summary_Of (Item : Result) return R.Comparison is (R.Summary_Of (Item.Curve.all));
   function Release_At (Item : Result; Index : Positive) return R.Pair is (R.Release_At (Item.Curve.all, Index));
   function Session_At (Item : Result; Index : Positive) return R.Pair is (R.Session_At (Item.Curve.all, Index));
   function Retained_Bytes (Item : Result) return Long_Long_Integer is
     (R.Retained_Bytes (Item.Curve.all) + Long_Long_Integer (Item'Size) / 8);
end Market.Backtest.Intraday.Benchmarks;
