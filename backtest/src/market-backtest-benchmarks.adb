--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Fixed;
with Ada.Real_Time; use Ada.Real_Time;
with Ada.Strings.Unbounded;
with GNAT.SHA256;
with Market.Backtest.Costs;
with Market.Backtest.Money;

package body Market.Backtest.Benchmarks is
   function Scheduled_Count (Item : Result) return Natural is
     (Performance.Relative.Summary_Of (Item.Curve.Constant_Reference.Element.all).Scheduled);

   package P renames Portfolios;
   package F renames Performance;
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

   type Passive (Mode : Kind) is new Strategies.Strategy with record
      Choice : Definition (Mode);
      Settings : P.Configuration;
      Slot : Natural;
      Chosen : Boolean := False;
   end record;
   overriding procedure Start (Self : in out Passive);
   overriding procedure Finish (Self : in out Passive; Outcome : Strategies.Run_Outcome);
   overriding procedure On_Release
     (Self : in out Passive; Batch : Replay.Batch; Decisions : in out Strategies.Decision_Set);

   overriding procedure Start (Self : in out Passive) is
   begin
      Self.Chosen := False;
   end Start;

   overriding procedure Finish (Self : in out Passive; Outcome : Strategies.Run_Outcome) is null;

   overriding procedure On_Release
     (Self : in out Passive; Batch : Replay.Batch; Decisions : in out Strategies.Decision_Set)
   is
      Target : Strategies.Target_Quantity;
   begin
      if Self.Mode = Cash or else Self.Chosen or else Replay.Information (Batch).Stage /= Replay.Evaluation
        or else not Replay.Available (Batch, Self.Slot)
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
              (Bars.Close_Price (Replay.Observation (Batch, Self.Slot)), Buy, Self.Settings.Slippage);
         begin
            Target := Sizing.Cash_Budget (Budget, Price, Self.Settings.Commission, Self.Settings.Ceiling);
         end;
      end if;
      Strategies.Set_Target (Decisions, Self.Slot, Self.Choice.Key, Target);
      --  Omitting all later decisions preserves the pending target as well as
      --  completed holdings. Neither EOF nor an active fold is a sell signal.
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
      Frame (Hash, "market-passive-benchmark-v1");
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
         Frame (Hash, (if Choice.Mode = Fixed_Shares then Choice.Shares'Image else Choice.Allocation'Image));
      end if;
      return H.Digest (Hash);
   end Benchmark_Identity;

   function Compare
     (Strategy : P.Result; Input : not null access constant Replay.Snapshot;
      Schedule : Execution_Schedule; Choice : Definition; Settings : P.Configuration;
      Limits : Budget; Inspect : access procedure (Ledger : P.Result) := null;
      Profile : access Timings := null) return Result
   is
      Active : constant P.Configuration := P.Settings_Of (Strategy);
      N : constant Natural := P.Release_Count (Strategy, Replay.Evaluation);
      Warm : constant Natural := P.Release_Count (Strategy, Replay.Warm_Up);
      Releases : constant Natural := Replay.Release_Count (Input.all);
      Slots : constant Positive := Replay.Series_Count (Input.all);
      Slot : Natural := 0;
      --  Funding instant: the first evaluation opening, set below. This
      --  canonical sentinel remains only when no release is evaluated, where
      --  it satisfies Relative.Analyze and labels the empty drawdown.
      Baseline : Collection.Timestamp := "0001-01-01T00:00:00Z";
      Compared : Natural := 0;

      function Capture (Ledger : P.Result) return F.Observations is
      begin
         return Items : F.Observations (1 .. N) do
            for I in Items'Range loop
               declare
                  V : constant P.Valuation := P.Valuation_At (Ledger, I);
               begin
                  Items (I) := (V.Day, V.At_Time, V.Account.Equity, V.Stale_Holdings /= 0);
               end;
            end loop;
         end return;
      end Capture;
   begin
      if N > Limits.Sessions or else N > Limits.Rows or else Slots * Releases > Limits.Slot_Releases then
         raise Limit_Exceeded with "benchmark_admission";
      elsif Active.Starting_Capital /= Settings.Starting_Capital or else Active.Periods /= Settings.Periods
        or else Active.Commission /= Settings.Commission or else Active.Slippage /= Settings.Slippage
        or else Active.Model /= Settings.Model
      then
         raise Incompatible_Portfolios with "benchmark_financial_assumptions";
      end if;
      P.Check_Configuration (Input.all, Schedule, Settings);
      --  Compare metadata only, before creating or invoking the passive strategy.
      for I in 1 .. Releases loop
         if Replay.Scheduled_Phase (Input.all, I) = Replay.Evaluation then
            Compared := Compared + 1;
            if Compared > N then
               raise Incompatible_Portfolios with "benchmark_evaluation_count";
            end if;
            declare
               S : constant Session_Timing := P.Session_At (Strategy, Warm + Compared);
               B : constant Collection.Session := Replay.Scheduled_Session (Input.all, I);
               Opening : constant Session_Opening := Schedule (Schedule'First + (I - 1));
            begin
               if S.Opening /= Opening or else S.Completed_Bar.Day /= B.Day
                 or else S.Completed_Bar.Eligible_UTC /= B.Eligible_UTC
               then
                  raise Incompatible_Portfolios with "benchmark_evaluation_schedule";
               end if;
               if Compared = 1 then
                  Baseline := Opening.Opens_At;
               end if;
            end;
         end if;
      end loop;
      if Compared /= N then
         raise Incompatible_Portfolios with "benchmark_evaluation_count";
      end if;
      if Choice.Mode /= Cash then
         for I in 1 .. Slots loop
            if Replay.Key_At (Input.all, I) = Choice.Key then
               Slot := I;
               exit;
            end if;
         end loop;
         if Slot = 0 or else (Choice.Mode = Fixed_Shares and then Choice.Shares > Settings.Ceiling) then
            raise Invalid_Definition with "benchmark_key_or_target";
         end if;
      end if;
      declare
         function Stamp return Time is (if Profile = null then Time_First else Clock);
         Self : Passive (Choice.Mode) := (Strategies.Strategy with Choice.Mode, Choice, Settings, Slot, False);
         Before_Run : constant Time := Stamp;
         Ledger : constant P.Result := P.Run (Input, Self, Schedule, Settings);
         After_Run : constant Time := Stamp;
         S_Items : constant F.Observations := Capture (Strategy);
         B_Items : constant F.Observations := Capture (Ledger);
         After_Capture : constant Time := Stamp;
         Alignment : aliased Duration := 0.0;
         Curve : constant R.Result := R.Analyze
           (Active.Starting_Capital, Settings.Starting_Capital, Baseline,
            S_Items, B_Items, Active.Periods, Settings.Periods, (if Profile = null then null else Alignment'Access));
         After_Analytics : constant Time := Stamp;
         ST : constant R.Digest := Trace (Strategy);
         BT : constant R.Digest := Trace (Ledger);
         BI : constant R.Digest := Benchmark_Identity (Choice, BT);
         Hash : H.Context := H.Initial_Context;
         Desired : Target_Intent;
         Held : Strategies.Target_Quantity := 0.0;
      begin
         Frame (Hash, "market-benchmark-comparison-v1");
         Frame (Hash, ST);
         Frame (Hash, BI);
         Frame (Hash, R.Identity (Curve));
         if Slot /= 0 then
            declare
               Position : constant P.Position := P.Position_At (Ledger, Slot);
            begin
               Desired := Position.Desired;
               Held := Position.Shares;
            end;
         end if;
         if Inspect /= null then
            Inspect (Ledger);
         end if;
         return Output : Result :=
           (Choice.Mode, Choice, Curves.To_Holder (Curve),
            (Strategy_Settings => Active, Benchmark_Settings => Settings,
             Strategy_Replay => P.Replay_Digest (Strategy), Benchmark_Replay => P.Replay_Digest (Ledger),
             Strategy_Trace => ST, Benchmark_Trace => BT, Benchmark_ID => BI, Comparison_ID => H.Digest (Hash),
             Strategy_Report => P.Summary (Strategy), Benchmark_Report => P.Summary (Ledger),
             Desired => Desired, Held => Held), Openings.Empty_Vector)
         do
            for I in 1 .. N loop
               Output.Clock.Append (P.Session_At (Strategy, Warm + I).Opening);
            end loop;
            if Profile /= null then
               Profile.all := (To_Duration (After_Run - Before_Run), To_Duration (After_Capture - After_Run),
                               Alignment, To_Duration (After_Analytics - After_Capture) - Alignment);
            end if;
         end return;
      end;
   end Compare;

   function Analytics (Item : Result) return R.Result is (Item.Curve.Element);
   function Opening_At (Item : Result; Index : Positive) return Session_Opening is
     (Item.Clock.Element (Index));
   function Execution (Item : Result) return Evidence is (Item.Logs);
   function Policy_Of (Item : Result) return Definition is (Item.Choice);
end Market.Backtest.Benchmarks;