--  SPDX-License-Identifier: Apache-2.0
with Ada.Unchecked_Deallocation;
with Market.Validation.Windows;
with Ada.Containers.Ordered_Maps;
with Market.Backtest.Money;
with Ada.Real_Time;
with Ada.Containers;

with GNAT.SHA256;
with Market.Validation.Training; use Market.Validation.Training;

package body Market.Validation.Intraday.Holdouts.Continuous is
   package M renames Replay.Intraday;
   package O renames Optimization;
   package A renames O.Intraday_Analysis;
   package P renames Backtest.Intraday.Portfolios;
   package Perf renames Backtest.Intraday.Performance;
   package H renames GNAT.SHA256;

   use type Backtest.Money.Amount, P.Balances;
   use Ada.Real_Time;
   procedure Free is new Ada.Unchecked_Deallocation (P.Result, Ledger_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Frozen_Schedule, Schedule_Access);
   overriding procedure Finalize (Item : in out Result) is
   begin
      Free (Item.Ledger);
      if Item.Frozen /= null then
         if Item.Frozen.Owners = 1 then
            Free (Item.Frozen);
         else
            Item.Frozen.Owners := Item.Frozen.Owners - 1;
            Item.Frozen := null;
         end if;
      end if;
   end Finalize;

   function Count (Item : Result) return Positive is (Item.Data.Last_Index);
   function Workload (Item : Result) return Ceilings is (Item.Charge);
   function Identity (Item : Result) return O.Digest is (Item.ID);
   function Trace_ID (Item : Result) return O.Digest is (Item.Trace);
   function Cancellations (Item : Result) return Natural is (Item.Cancelled);

   --  Compose the unchanged public row from shared training and owned financial evidence.
   function Fold_At (Item : Result; Ordinal : Positive) return Fold is
      L : Lifecycle renames Item.Data (Ordinal);
      S : Selection renames Item.Frozen.Data (Ordinal);
   begin
      return (Ordinal, S.Geometry, S.Ranking, S.Winner, S.Raw, S.Executed, S.Excluded, S.Eligible, S.Workers,
              S.Training_ID, L.Lifecycle_ID, S.Selection_ID, L.Entry_Stats, L.Exit_Stats, L.Opening, L.Closing,
              L.Incoming, L.Outgoing, L.Changes, L.Period_Return, L.Cancelled, L.Completed);
   end Fold_At;
   function Raw_Count (Item : Result; Ordinal : Positive) return Natural is
     (if Ordinal > Count (Item) then raise Constraint_Error else Item.Frozen.Data (Ordinal).Raw);
   function Cancelled_At (Item : Result; Ordinal : Positive; Slot : Positive) return Boolean is
     (Item.Data (Ordinal).Outgoing (Slot).Holding.Unresolved.Present and Ordinal < Count (Item));

   function Fold_Of (Item : Result; Sequence : Positive) return Positive is
      L : Positive := 1;
      R : Positive := Count (Item);
      Origin : constant Positive := Item.Frozen.Data (1).Geometry.Bounds.Holdout_First;
   begin
      if Sequence > P.Valuation_Count (Item.Ledger.all) then
         raise Constraint_Error;
      end if;
      while L < R loop
         declare
            Mid : constant Positive := (L + R) / 2;
         begin
            if Item.Frozen.Data (Mid).Geometry.Bounds.Holdout_Last < Origin + Sequence - 1 then
               L := Mid + 1;
            else
               R := Mid;
            end if;
         end;
      end loop;
      return L;
   end Fold_Of;

   procedure Visit_Portfolio (Item : Result; Process : not null access procedure (Ledger : P.Result)) is
   begin
      Process (Item.Ledger.all);
   end Visit_Portfolio;

   procedure Write_Trace (Item : Result; Write : not null access procedure (Bytes : String)) is
      procedure Field (Value : String) is
      begin
         Write (Trim (Value'Length'Image) & ":" & Value);
      end Field;
   begin
      Field ("market-continuous-minute-trace-v1");
      Field ("fund-once/retire-before-replacement/isolated-warm-up/keep-eof");
      Field (Count (Item)'Image);
      for I in 1 .. Count (Item) loop
         declare
            F : Lifecycle renames Item.Data (I);
            S : Selection renames Item.Frozen.Data (I);
         begin
         Field (I'Image);
         Field (S.Geometry.Bounds.Holdout_First'Image);
         Field (S.Geometry.Bounds.Holdout_Last'Image);
         Field (F.Lifecycle_ID);
         Field (S.Selection_ID);
         Field (S.Winner.Ordinal'Image);
         Field (S.Winner.Parameter_ID);
         Field (S.Winner.Configuration_ID);
         Field (F.Cancelled'Image);
         for K in 1 .. F.Outgoing.Last_Index loop
            if Cancelled_At (Item, I, K) then
               declare
                  X : State renames F.Outgoing (K);
                  T : Backtest.Intraday.Pending_Target renames X.Holding.Unresolved;
               begin
                  Field (K'Image);
                  Field (T.Origin.Sequence'Image);
                  Field (T.Origin.Label);
                  Field (T.Origin.Available_At);
                  Field (T.Target'Image);
                  Field (X.Holding.Shares'Image);
                  Field (X.Deferred'Image);
               end;
            end if;
         end loop;
         end;
      end loop;
      P.Write_Trace (Item.Ledger.all, Write);
   end Write_Trace;

   function Admit (Input : M.Snapshot; Split : Windows.Configuration; Schedule : Windows.Plan;
                   Cap : Ceilings; Finance : P.Configuration; N : Natural; Policy : O.Execution_Policy;
                   Training : Boolean := True) return Ceilings is
      use type Validation.Windows.Mode, Validation.Windows.Session_Count;
      Width : constant Positive := M.Series_Count (Input);
      --  A frozen replay trains nothing: no candidates, rows or training slots.
      Raw : constant Natural := (if Training then N else 0);
      Used : Ceilings := (Per_Fold => (others => 0), others => 0);
      procedure Charge (Total : in out Natural; Limit, Units : Natural; Copies : Natural := 1) is
      begin
         if Copies > 0 and then Units > (Limit - Total) / Copies then
            raise Limit_Exceeded;
         end if;
         Total := Total + Units * Copies;
      end Charge;
   begin
      if Split.Gap /= 0 or else (Split.Kind /= Validation.Windows.Fixed_Holdout and Split.Step /= Split.Testing) then
         raise Invalid_Plan;
      end if;
      P.Check_Configuration (Input, Settings => Finance);
      for I in Schedule'Range loop
         declare
            F : Windows.Fold renames Schedule (I);
            W : Window renames F.Bounds;
            Cost : constant Natural := (if Training then Width * (W.Training_Last - F.First + 1) else 0);
            Warm : constant Natural := Width * (W.Holdout_First - W.Replay_First);
            Length : constant Positive := W.Holdout_Last - W.Holdout_First + 1;
            Live : constant Positive := Width * Length;
            Local : Natural := Live + Warm;
         begin
            if I > 1 and then (Schedule (I - 1).Bounds.Holdout_Last + 1 /= W.Holdout_First or else
              M.Scheduled (Input, W.Holdout_First - 1).Available_At >= M.Scheduled (Input, W.Holdout_First).Label)
            then
               raise Invalid_Plan;
            end if;
            if Raw >= Cap.Per_Fold.Evaluations or else Raw >= Cap.Per_Fold.Retained_Rows or else
              Local > Cap.Per_Fold.Slot_Releases
            then
               raise Limit_Exceeded;
            end if;
            Charge (Local, Cap.Per_Fold.Slot_Releases, Cost, Positive'Max (1, N));
            Used.Per_Fold := (Raw + 1, Raw + 1, Natural'Max (Local, Used.Per_Fold.Slot_Releases));
            Charge (Used.Folds, Cap.Folds, 1);
            Charge (Used.Candidates, Cap.Candidates, Raw);
            Charge (Used.Evaluations, Cap.Evaluations, Raw + 1);
            Charge (Used.Retained_Rows, Cap.Retained_Rows, Raw + 1);
            Charge (Used.Training, Cap.Training, Local - Live - Warm);
            Charge (Used.Warm_Up, Cap.Warm_Up, Warm);
            Charge (Used.Live, Cap.Live, Live);
            Charge (Used.Valuations, Cap.Valuations, Length);
            Charge (Used.Records, Cap.Records, Live, 2);
            Charge (Used.Records, Cap.Records, Width, (if I = 1 then 2 else 3));
            Charge (Used.Slot_Releases, Cap.Slot_Releases, Local);
            if Training and then N > 0 then
               O.Check_Capacity (Policy, Cost);
            end if;
         end;
      end loop;
      return Used;
   end Admit;

   function Difference (Before, After : P.Boundary) return Activity is
     (After.Final.Equity - Before.Final.Equity,
      After.Final.Commissions - Before.Final.Commissions,
      After.Final.Slippage - Before.Final.Slippage,
      After.Final.Buy_Notional - Before.Final.Buy_Notional,
      After.Final.Sell_Notional - Before.Final.Sell_Notional,
      After.Buys - Before.Buys,
      After.Sells - Before.Sells,
      After.Cash_Deferrals - Before.Cash_Deferrals,
      After.Missing_Openings - Before.Missing_Openings,
      After.Intentions - Before.Intentions,
      After.Stale_Held - Before.Stale_Held,
      After.Stale_Flat - Before.Stale_Flat);

   function Frequency (Item : Result; Parameter_ID : O.Digest) return Natural is
      Total : Natural := 0;
   begin
      for F of Item.Frozen.Data loop
         if F.Winner.Parameter_ID = Parameter_ID then
            Total := Total + 1;
         end if;
      end loop;
      return Total;
   end Frequency;

   function Describe (Item : Result) return Summary is
      package Counts is new Ada.Containers.Ordered_Maps (O.Digest, Natural);
      Seen : Counts.Map;
      Prior : O.Digest := Item.Frozen.Data (1).Winner.Parameter_ID;
      Balance : P.Balances := P.Initial_Balances (Item.Ledger.all);
      Total : Activity;
      Final : constant P.Statistics := P.Summary (Item.Ledger.all);
      Expected : constant Activity :=
        (Final.Net_Profit, Final.Final.Commissions, Final.Final.Slippage,
         Final.Final.Buy_Notional, Final.Final.Sell_Notional, Final.Buys, Final.Sells,
         Final.Cash_Deferrals, Final.Missing_Openings, Final.Intentions, Final.Stale_Held, Final.Stale_Flat);
   begin
      return Info : Summary (Count (Item)) do
         Info.Performance := Perf.Summarize (Item.Ledger.all, Item.Rate);
         Info.Financial := Final;
         Info.Cancelled := Item.Cancelled;
         for I in 1 .. Count (Item) loop
            declare
               F : Lifecycle renames Item.Data (I);
               Pick : O.Digest renames Item.Frozen.Data (I).Winner.Parameter_ID;
            begin
            if F.Opening /= Balance or not F.Completed then
               raise Backtest.Execution_Failure with "boundary";
            end if;
            Balance := F.Closing;
            if Pick /= Prior then
               Info.Parameter_Changes := Info.Parameter_Changes + 1;
            end if;
            Prior := Pick;
            Seen.Include (Prior, 1);
            if F.Period_Return.Available then
               Info.Return_Coverage := Info.Return_Coverage + 1;
            end if;
            if F.Changes.Net_Profit > 0 then
               Info.Profitable := Info.Profitable + 1;
            elsif F.Changes.Net_Profit < 0 then
               Info.Losing := Info.Losing + 1;
            else
               Info.Unchanged := Info.Unchanged + 1;
            end if;
            Total.Net_Profit := Total.Net_Profit + F.Changes.Net_Profit;
            Total.Commissions := Total.Commissions + F.Changes.Commissions;
            Total.Slippage := Total.Slippage + F.Changes.Slippage;
            Total.Buy_Notional := Total.Buy_Notional + F.Changes.Buy_Notional;
            Total.Sell_Notional := Total.Sell_Notional + F.Changes.Sell_Notional;
            Total.Buys := Total.Buys + F.Changes.Buys;
            Total.Sells := Total.Sells + F.Changes.Sells;
            Total.Cash_Deferrals := Total.Cash_Deferrals + F.Changes.Cash_Deferrals;
            Total.Missing_Openings := Total.Missing_Openings + F.Changes.Missing_Openings;
            Total.Intentions := Total.Intentions + F.Changes.Intentions;
            Total.Stale_Held := Total.Stale_Held + F.Changes.Stale_Held;
            Total.Stale_Flat := Total.Stale_Flat + F.Changes.Stale_Flat;
            end;
         end loop;
         Info.Distinct := Natural (Seen.Length);
         if Total /= Expected or Balance /= Final.Final or
           Total.Net_Profit /= Balance.Equity - P.Initial_Balances (Item.Ledger.all).Equity
         then
            raise Backtest.Execution_Failure with "unreconciled totals";
         end if;
      end return;
   end Describe;

   function Run
     (Input : M.Snapshot; Split : Windows.Configuration; Values : Sweep.Axes; Settings : P.Configuration;
      Rate : Perf.Frequency; Rules : A.Filters; By : A.Objectives; Limits : Ceilings; Policy : O.Execution_Policy;
      Train : access function
        (Data : not null access constant M.Snapshot; Cap : O.Budget) return Sweep.Experiment;
      Fixed : access function (Item : Sweep.Parameters; Finance : P.Configuration) return Strategies.Intraday.Strategy'Class;
      Aware : access function (Item : Sweep.Parameters; Finance : P.Configuration) return P.Account_Strategy'Class;
      Frozen : Schedule_Access := null; Measure : Boolean := False) return Result
   is
      Criteria : constant A.Filters := Rules;
      Goals : constant A.Objectives := By;
      Cap : constant Ceilings := Limits;
      Geometry : constant Windows.Configuration := Split;
      Started : constant Time := (if Measure then Clock else Time_First);
      function Validated_Policy return Boolean is
         Empty : A.Summary_Set;
      begin
         if Frozen = null then
            declare
               Checked : constant A.Selection := A.Rank (A.Evaluate (Empty, Criteria), Goals);
               pragma Unreferenced (Checked);
            begin
               null;
            end;
         end if;
         return True;
      end Validated_Policy;
      Checked : constant Boolean := Validated_Policy;
      pragma Unreferenced (Checked);
      function Chronology return Windows.Plan is
      begin
         if Frozen = null then
            return Windows.Generate (Input, Geometry, Cap.Folds);
         end if;
         return Plan : Windows.Plan (1 .. Frozen.Data.Last_Index) do
            for I in Plan'Range loop
               Plan (I) := Frozen.Data (I).Geometry;
            end loop;
         end return;
      end Chronology;
      Schedule : constant Windows.Plan := Chronology;
      N : constant Natural := (if Frozen = null then Sweep.Candidate_Count (Values) else Frozen.Data (1).Raw);
      Width : constant Positive := M.Series_Count (Input);
      --  A frozen replay reports its own live work only; the sensitivity
      --  driver has already admitted the aggregate before any factory.
      Used : constant Ceilings := Admit (Input, Geometry, Schedule, Cap, Settings, N, Policy, Frozen = null);
      Plan : P.Segments (Schedule'Range);
      Hash, Trace : H.Context := H.Initial_Context;
      procedure Feed (Bytes : String) is
      begin
         H.Update (Trace, Bytes);
      end Feed;
   begin
      if Frozen /= null and then Frozen.Replay_ID /= M.Digest (Input) then
         --  Only the sensitivity driver supplies Frozen, with exactly one factory.
         raise Program_Error with "frozen_schedule_misuse";
      end if;
      for I in Schedule'Range loop
         declare
            W : Window renames Schedule (I).Bounds;
         begin
            Plan (I) := (W.Replay_First, W.Holdout_First, W.Holdout_Last);
         end;
      end loop;
      return Output : Result do
         Output.Rate := Rate;
         Output.Charge := Used;
         Output.Data.Reserve_Capacity (Ada.Containers.Count_Type (Schedule'Length));
         if Frozen = null then
            Output.Frozen := new Frozen_Schedule;
            Output.Frozen.Data.Reserve_Capacity (Ada.Containers.Count_Type (Schedule'Length));
            Output.Frozen.Replay_ID := M.Digest (Input);
            Output.Frozen.Plan_ID := Windows.Identity (Geometry, Schedule);
         else
            Frozen.Owners := Frozen.Owners + 1;
            Output.Frozen := Frozen;
         end if;
         declare
            procedure Prepare (Ordinal : Positive) is
               F : Windows.Fold renames Schedule (Ordinal);
               W : Window renames F.Bounds;
               procedure Reject (Reason : String; Excluded : Natural) is
               begin
                  raise Selection_Failure with Reason & " fold" & Ordinal'Image & " training" &
                    F.First'Image & " .." & W.Training_Last'Image & " raw" & N'Image & " excluded" & Excluded'Image;
               end Reject;
            begin
               Output.Data.Append (Lifecycle'(others => <>));
               if Frozen /= null then
                  return;
               end if;
               if N = 0 then
                  Reject ("empty", 0);
               end if;
               declare
                  Begun : constant Time := (if Measure then Clock else Time_First);
                  History : aliased constant M.Snapshot := M.Slice (Input, F.First, W.Training_First, W.Training_Last);
                  E : constant Sweep.Experiment := Train (History'Access, (N, N * M.Totals (History).Expected));
                  Ranked : constant A.Selection := Training_Rank (E, Criteria, Goals);
                  Excluded : constant Natural := Sweep.Excluded (E);
               begin
                  if Sweep.Count (E) /= N then
                     raise Sweep.Invalid_Definition;
                  elsif A.Count (Ranked) = 0 then
                     Reject ((if Excluded = N then "all-excluded" else "no-eligible"), Excluded);
                  end if;
                  Output.Frozen.Data.Append (Selection'
                    (F, Ranked, Sweep.Candidate_At (E, A.Ordinal_At (Ranked, 1)),
                     N, N - Excluded, Excluded, A.Count (Ranked), Sweep.Worker_Statistics (E).Effective_Workers,
                     M.Digest (History), Selected_ID (Ranked)));
                  if Measure then
                     Output.Training_Time := Output.Training_Time + To_Duration (Clock - Begun);
                  end if;
               end;
            exception
               when Selection_Failure => raise;
               when others => raise Backtest.Execution_Failure with "training fold" & Ordinal'Image;
            end Prepare;

            function New_Fixed (Ordinal : Positive) return Strategies.Intraday.Strategy'Class is
            begin
               return Fixed (Output.Frozen.Data (Ordinal).Winner.Settings, Settings);
            end New_Fixed;
            function New_Account (Ordinal : Positive) return P.Account_Strategy'Class is
            begin
               return Aware (Output.Frozen.Data (Ordinal).Winner.Settings, Settings);
            end New_Account;

            procedure Inspect (Ordinal, Slot : Positive; Entering : Boolean; Replay_ID : String; Totals : P.Boundary;
                               Holding : P.Position; Mark : P.Closing_Mark; Deferred : Boolean) is
               F : Lifecycle renames Output.Data (Ordinal);
               X : constant State := (Holding, Mark, Deferred);
            begin
               if Entering then
                  if Ordinal > 1 then
                     declare
                        Previous : State renames Output.Data (Ordinal - 1).Outgoing (Slot);
                        Expected : State := Previous;
                     begin
                        Expected.Holding.Desired := (Present => False);
                        Expected.Holding.Unresolved := (Present => False);
                        Expected.Deferred := False;
                        if X /= Expected or Totals.Final /= Output.Data (Ordinal - 1).Closing then
                           raise Backtest.Execution_Failure with "boundary fold" & Ordinal'Image;
                        end if;
                     end;
                  end if;
                  F.Incoming.Append (X);
                  if Slot = 1 then
                     F.Entry_Stats := Totals;
                     F.Opening := Totals.Final;
                  end if;
               else
                  F.Outgoing.Append (X);
                  if Ordinal < Schedule'Last and Holding.Unresolved.Present then
                     F.Cancelled := F.Cancelled + 1;
                     Output.Cancelled := Output.Cancelled + 1;
                  end if;
                  if Slot = Width then
                     F.Lifecycle_ID := Replay_ID;
                     F.Completed := True;
                     F.Closing := Totals.Final;
                     F.Exit_Stats := Totals;
                     F.Changes := Difference (F.Entry_Stats, Totals);
                     F.Period_Return := Backtest.Performance.Period_Return (F.Opening.Equity, F.Closing.Equity);
                  end if;
               end if;
            end Inspect;
         begin
            if Fixed /= null then
               Output.Ledger := new P.Result'(P.Run_Segmented
                 (Input, Plan, Settings, Prepare'Access, New_Fixed'Access, null, Inspect'Access));
            else
               Output.Ledger := new P.Result'(P.Run_Segmented
                 (Input, Plan, Settings, Prepare'Access, null, New_Account'Access, Inspect'Access));
            end if;
         end;
         Write_Trace (Output, Feed'Access);
         Output.Trace := H.Digest (Trace);
         Frame (Hash, "market-validation-minute-continuous-v1");
         Frame (Hash, Output.Frozen.Replay_ID);
         Frame (Hash, Output.Frozen.Plan_ID);
         Frame (Hash, Output.Trace);
         Output.ID := H.Digest (Hash);
         if Measure then
            Output.Total_Time := To_Duration (Clock - Started);
         end if;
      end return;
   end Run;

   function Schedule_Digest (Item : Result) return O.Digest is
      Hash : H.Context := H.Initial_Context;
   begin
      Frame (Hash, "market-validation-minute-frozen-schedule-v1");
      Frame (Hash, Item.Frozen.Replay_ID);
      Frame (Hash, Item.Frozen.Plan_ID);
      Frame (Hash, Item.Frozen.Data.Last_Index'Image);
      for I in 1 .. Item.Frozen.Data.Last_Index loop
         declare
            S : Selection renames Item.Frozen.Data (I);
            W : Window renames S.Geometry.Bounds;
         begin
            Frame (Hash, I'Image);
            Frame (Hash, S.Geometry.First'Image);
            Frame (Hash, W.Training_First'Image);
            Frame (Hash, W.Training_Last'Image);
            Frame (Hash, W.Replay_First'Image);
            Frame (Hash, W.Holdout_First'Image);
            Frame (Hash, W.Holdout_Last'Image);
            Frame (Hash, S.Training_ID);
            Frame (Hash, S.Selection_ID);
            Frame (Hash, S.Raw'Image);
            Frame (Hash, S.Excluded'Image);
            Frame (Hash, S.Winner.Ordinal'Image);
            Frame (Hash, S.Winner.Parameter_ID);
            Frame (Hash, S.Winner.Configuration_ID);
         end;
      end loop;
      return H.Digest (Hash);
   end Schedule_Digest;

   function Run_Fixed
     (Input : Replay.Intraday.Snapshot; Split : Windows.Configuration;
      Values : Sweep.Axes; Source : Sweep.Provenance;
      Settings : Backtest.Intraday.Portfolios.Configuration;
      Rate : Backtest.Intraday.Performance.Frequency;
      Rules : Optimization.Intraday_Analysis.Filters;
      By : Optimization.Intraday_Analysis.Objectives;
      Create : not null access function
        (Item : Sweep.Parameters; Finance : Backtest.Intraday.Portfolios.Configuration)
         return Strategies.Intraday.Strategy'Class;
      Limits : Ceilings := (others => <>);
      Execution : Optimization.Execution_Policy := Optimization.Sequential) return Result
   is
      Finance : constant P.Configuration := Settings;
      Version : constant Sweep.Provenance := Source;
      Policy : constant O.Execution_Policy := Execution;
      function Train (Data : not null access constant M.Snapshot; Cap : O.Budget) return Sweep.Experiment is
        (Sweep.Run_Fixed (Values, Version, Cap, Data, Finance, Rate, Create, Policy));
   begin
      return Run (Input, Split, Values, Finance, Rate, Rules, By, Limits, Policy, Train'Access, Create, null);
   end Run_Fixed;

   function Run_Account
     (Input : Replay.Intraday.Snapshot; Split : Windows.Configuration;
      Values : Sweep.Axes; Source : Sweep.Provenance;
      Settings : Backtest.Intraday.Portfolios.Configuration;
      Rate : Backtest.Intraday.Performance.Frequency;
      Rules : Optimization.Intraday_Analysis.Filters;
      By : Optimization.Intraday_Analysis.Objectives;
      Create : not null access function
        (Item : Sweep.Parameters; Finance : Backtest.Intraday.Portfolios.Configuration)
         return Backtest.Intraday.Portfolios.Account_Strategy'Class;
      Limits : Ceilings := (others => <>);
      Execution : Optimization.Execution_Policy := Optimization.Sequential) return Result
   is
      Finance : constant P.Configuration := Settings;
      Version : constant Sweep.Provenance := Source;
      Policy : constant O.Execution_Policy := Execution;
      function Train (Data : not null access constant M.Snapshot; Cap : O.Budget) return Sweep.Experiment is
        (Sweep.Run_Account (Values, Version, Cap, Data, Finance, Rate, Create, Policy));
   begin
      return Run (Input, Split, Values, Finance, Rate, Rules, By, Limits, Policy, Train'Access, null, Create);
   end Run_Account;

end Market.Validation.Intraday.Holdouts.Continuous;
