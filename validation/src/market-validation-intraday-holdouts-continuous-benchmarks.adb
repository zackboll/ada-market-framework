--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers;
with Ada.Real_Time;
with Ada.Strings.Fixed;
with Ada.Unchecked_Deallocation;
with GNAT.SHA256;
with Market.Backtest.Costs;
with Market.Storage;
with Market.Validation.Training; use Market.Validation.Training;

package body Market.Validation.Intraday.Holdouts.Continuous.Benchmarks is
   package M renames Replay.Intraday;
   package P renames Backtest.Intraday.Portfolios;
   package H renames GNAT.SHA256;
   package Money renames Backtest.Money;
   use Ada.Real_Time;
   use type Money.Amount, Exact_Change, P.Disposition, P.Execution_Model, Replay.Phase, Market.Storage.Series;
   use type Passive.Kind, Backtest.Performance.Ratio;
   subtype Minute_Timing is Backtest.Intraday.Minute_Timing;
   use type Backtest.Costs.Commission, Strategies.Target_Quantity, Collection.Date, Backtest.Side;

   procedure Free is new Ada.Unchecked_Deallocation (Passive.Result, Benchmark_Access);
   overriding procedure Finalize (Item : in out Comparison) is
   begin
      Free (Item.Financial);
   end Finalize;

   --  Passive starts, shared by all tasks using this instance.
   protected Starts is
      procedure Add;
      function Total return Work_Count;
   private
      Value : Work_Count := 0;
   end Starts;
   protected body Starts is
      procedure Add is
      begin
         Value := Value + 1;
      end Add;
      function Total return Work_Count is (Value);
   end Starts;
   function Passive_Executions return Work_Count is (Starts.Total);

   Overflow : constant String := "minute_benchmark_overflow";
   function Mul (Left, Right : Work_Count) return Work_Count is
   begin
      if Left /= 0 and then Right > Work_Count'Last / Left then
         raise Limit_Exceeded with Overflow;
      end if;
      return Left * Right;
   end Mul;
   function Add (Left, Right : Work_Count) return Work_Count is
   begin
      if Right > Work_Count'Last - Left then
         raise Limit_Exceeded with Overflow;
      end if;
      return Left + Right;
   end Add;

   function Report_Size return Work_Count is (Work_Count (Fold_Report'Max_Size_In_Storage_Elements));

   function Reserve (Item : Shape; Bounds : Limits) return Charge is
      Result : Charge;
      procedure Within (Value, Limit : Work_Count; Name : String) is
      begin
         if Value > Limit then
            raise Limit_Exceeded with "minute_benchmark_" & Name;
         end if;
      end Within;
   begin
      --  Every product and sum is computed (checked) before any comparison.
      Result := (Folds => Item.Folds, Scheduled => Item.Scheduled,
                 Slots => Mul (Item.Scheduled, Item.Instruments), Evaluations => Item.Evaluations,
                 Sessions => Item.Sessions, Pairs => Add (Item.Evaluations, Item.Sessions),
                 Report_Bytes => Mul (Item.Folds, Report_Size));
      Within (Result.Folds, Bounds.Folds, "folds");
      Within (Result.Scheduled, Bounds.Scheduled, "scheduled");
      Within (Result.Slots, Bounds.Slots, "slots");
      Within (Result.Evaluations, Bounds.Evaluations, "evaluations");
      Within (Result.Sessions, Bounds.Sessions, "sessions");
      Within (Result.Pairs, Bounds.Pairs, "pairs");
      Within (Result.Report_Bytes, Bounds.Report_Bytes, "report_bytes");
      return Result;
   end Reserve;

   function Wide (Value : Money.Amount) return Exact_Change is (Exact_Change (Value));
   function Image (Value : Exact_Change) return String is
     (Ada.Strings.Fixed.Trim (Value'Image, Ada.Strings.Left));
   function Flag (Value : Boolean) return String is (if Value then "1" else "0");
   function Amount_Image (Value : Exact_Change) return String is
      Magnitude : constant Exact_Change := abs Value;
      Whole : constant String := Image (Magnitude / Money.Scale);
      Fraction : constant String := Image (Magnitude rem Money.Scale);
   begin
      return (if Value < 0 then "-" else "") & Whole & "." & (1 .. 8 - Fraction'Length => '0') & Fraction;
   end Amount_Image;

   procedure Fail (Check : String) is
   begin
      raise Backtest.Execution_Failure with "minute_benchmark_" & Check;
   end Fail;

   --  Exact framing documented in docs/intraday-continuous-benchmarks.md.
   procedure Frame_Side (Hash : in out H.Context; S : Side) is
   begin
      Frame (Hash, Money.Image (S.Entry_Equity));
      Frame (Hash, Money.Image (S.Exit_Equity));
      Frame (Hash, Amount_Image (Wide (S.Net_Profit)));
      Frame (Hash, Money.Image (S.Commissions));
      Frame (Hash, Money.Image (S.Slippage));
      Number (Hash, Long_Long_Integer (S.Buys));
      Number (Hash, Long_Long_Integer (S.Sells));
      Number (Hash, Long_Long_Integer (S.Cash_Deferrals));
      Number (Hash, Long_Long_Integer (S.Missing_Openings));
      Number (Hash, Long_Long_Integer (S.Stale_Held));
      Number (Hash, Long_Long_Integer (S.Stale_Flat));
   end Frame_Side;

   function Digest_Of (Item : Comparison) return Optimization.Digest is
      Hash : H.Context := H.Initial_Context;
      Log : constant Passive.Evidence := Passive.Execution (Item.Financial.all);
   begin
      Frame (Hash, "market-validation-minute-benchmark-comparison-v1");
      Frame (Hash, Item.Validation);
      Frame (Hash, Item.Schedule);
      Frame (Hash, Log.Comparison_ID);
      Frame (Hash, Log.Benchmark_ID);
      Number (Hash, Long_Long_Integer (Item.Rate));
      Number (Hash, Long_Long_Integer (Item.Folds.Last_Index));
      for R of Item.Folds loop
         Number (Hash, Long_Long_Integer (R.Ordinal));
         Number (Hash, Long_Long_Integer (R.Candidate));
         Frame (Hash, R.Training_ID);
         Frame (Hash, R.Selection_ID);
         Frame (Hash, R.Parameter_ID);
         Frame (Hash, R.Configuration_ID);
         Frame (Hash, R.Lifecycle_ID);
         Number (Hash, Long_Long_Integer (R.First_Evaluation));
         Number (Hash, Long_Long_Integer (R.Last_Evaluation));
         Frame (Hash, R.First_Day);
         Frame (Hash, R.Last_Day);
         Number (Hash, Long_Long_Integer (R.Sessions));
         Frame_Side (Hash, R.Active);
         Frame_Side (Hash, R.Passive);
         Frame (Hash, Amount_Image (R.Excess_Profit));
         Number (Hash, Long_Long_Integer (R.Cancelled));
         Frame (Hash, Flag (R.Passive_Decided) & Flag (R.Passive_Acquired) &
                      Flag (R.Pending_At_Entry) & Flag (R.Pending_At_Exit));
      end loop;
      Number (Hash, Long_Long_Integer (Item.Notes.Warm_Up_Releases));
      Number (Hash, Long_Long_Integer (Item.Notes.Warm_Up_Missing));
      Number (Hash, Long_Long_Integer (Item.Notes.Decision_Fold));
      Number (Hash, Long_Long_Integer (Item.Notes.Acquisition_Fold));
      return H.Digest (Hash);
   end Digest_Of;
   --  Admission only: never starts a portfolio. Returns the reservation,
   --  the passive slot (zero for cash) and the evaluated trading days.
   procedure Admit
     (Run : Result; Input : not null access constant M.Snapshot; Choice : Passive.Definition;
      Settings : P.Configuration; Rate : Backtest.Intraday.Performance.Frequency; Bounds : Limits;
      Used : out Charge; Slot : out Natural)
   is
      Active : P.Result renames Run.Ledger.all;
      A : constant P.Configuration := P.Settings_Of (Active);
      N : constant Natural := P.Valuation_Count (Active);
      Total : constant M.Coverage := M.Totals (Input.all);
      Width : constant Positive := M.Series_Count (Input.all);
      Days : Work_Count := 0;
      Prior : Collection.Date := [others => ' '];
   begin
      if A.Starting_Capital /= Settings.Starting_Capital or else A.Commission /= Settings.Commission
        or else A.Slippage /= Settings.Slippage or else A.Model /= Settings.Model
      then
         raise Relative.Incompatible with "minute_benchmark_finance";
      elsif Rate /= Run.Rate then
         raise Relative.Incompatible with "minute_benchmark_frequency";
      end if;
      for E in 1 .. N loop
         declare
            Day : constant Collection.Date := P.Valuation_At (Active, E).Timing.Day;
         begin
            if E = 1 or else Day /= Prior then
               Days := Days + 1;
               Prior := Day;
            end if;
         end;
      end loop;
      Used := Reserve ((Work_Count (Count (Run)), Work_Count (Total.Releases), Work_Count (Width),
                        Work_Count (N), Days), Bounds);
      if Used.Slots > Replay.Intraday.Max_Slots or else Used.Pairs > Replay.Intraday.Max_Releases + Replay.Max_Sessions
      then
         raise Limit_Exceeded with "minute_benchmark_slots";
      end if;
      P.Check_Configuration (Input.all, Settings);
      Slot := 0;
      if Choice.Mode /= Passive.Cash then
         for J in 1 .. Width loop
            if M.Key_At (Input.all, J) = Choice.Key then
               Slot := J;
            end if;
         end loop;
         if Slot = 0 or else (Choice.Mode = Passive.Fixed_Shares and then Choice.Shares > Settings.Ceiling) then
            raise Passive.Invalid_Definition with "minute_benchmark_definition";
         end if;
      end if;
      --  The complete evaluation clock, including all-missing releases, in order.
      declare
         Cursor : M.Session := M.Initialize (Input);
         Batch : M.Batch;
         Seen : Natural := 0;
      begin
         while M.Has_Next (Cursor) loop
            M.Advance (Cursor, Batch);
            declare
               T : constant Minute_Timing := M.Information (Batch);
            begin
               if T.Stage = Replay.Evaluation then
                  Seen := Seen + 1;
                  if Seen > N then
                     raise Relative.Incompatible with "minute_benchmark_clock";
                  end if;
                  declare
                     S : constant Minute_Timing := P.Valuation_At (Active, Seen).Timing;
                  begin
                     if S.Day /= T.Day or else S.Label /= T.Label or else S.Available_At /= T.Available_At then
                        raise Relative.Incompatible with "minute_benchmark_clock";
                     end if;
                  end;
               end if;
            end;
         end loop;
         if Seen /= N then
            raise Relative.Incompatible with "minute_benchmark_clock";
         end if;
      end;
   end Admit;
   --  Attribute one evaluation range of a ledger. Offset is the ledger's
   --  warm-up release count; Next is the event cursor, advanced past this
   --  range's openings (owned by opening sequence, not publication time).
   procedure Scan
     (Ledger : P.Result; Offset : Natural; First, Last : Positive; Capital : Money.Amount;
      Next : in out Positive; Result : out Side; Days : out Positive; Acquired : in out Natural)
   is
      Prior : constant P.Balances :=
        (if First = 1 then P.Initial_Balances (Ledger) else P.Valuation_At (Ledger, First - 1).Account);
      Final : constant P.Balances := P.Valuation_At (Ledger, Last).Account;
      Day : Collection.Date := P.Valuation_At (Ledger, First).Timing.Day;
   begin
      Result := (Entry_Equity => (if First = 1 then Capital else Prior.Equity), Exit_Equity => Final.Equity,
                 others => <>);
      Result.Net_Profit := Result.Exit_Equity - Result.Entry_Equity;
      while Next <= P.Event_Count (Ledger) and then P.Event_At (Ledger, Next).Sequence <= Offset + Last loop
         declare
            E : constant P.Opening_Event := P.Event_At (Ledger, Next);
         begin
            if E.Sequence <= Offset + First - 1 then
               Fail ("event_order");
            end if;
            case E.Outcome is
               when P.Missing_Opening =>
                  Result.Missing_Openings := Result.Missing_Openings + 1;
               when P.Insufficient_Cash =>
                  Result.Cash_Deferrals := Result.Cash_Deferrals + 1;
               when P.Filled =>
                  Result.Commissions := Result.Commissions + E.Commission;
                  Result.Slippage := Result.Slippage + E.Slippage;
                  if E.Direction = Backtest.Buy then
                     Result.Buys := Result.Buys + 1;
                     if Acquired = 0 then
                        Acquired := E.Sequence - Offset;
                     end if;
                  else
                     Result.Sells := Result.Sells + 1;
                  end if;
            end case;
         end;
         Next := Next + 1;
      end loop;
      --  Event costs must reconcile with the carried cumulative balances.
      if Final.Commissions - Prior.Commissions /= Result.Commissions
        or else Final.Slippage - Prior.Slippage /= Result.Slippage
      then
         Fail ("fold_costs");
      end if;
      Days := 1;
      for E in First .. Last loop
         declare
            V : constant P.Valuation := P.Valuation_At (Ledger, E);
         begin
            Result.Stale_Held := Result.Stale_Held + V.Stale_Held;
            Result.Stale_Flat := Result.Stale_Flat + V.Stale_Flat;
            if V.Timing.Day /= Day then
               Days := Days + 1;
               Day := V.Timing.Day;
            end if;
         end;
      end loop;
      Result.Period_Return := Backtest.Performance.Period_Return (Result.Entry_Equity, Result.Exit_Equity);
   end Scan;

   --  Skip warm-up openings, counting absent ones; no warm-up decision can fill.
   procedure Skip_Warm_Up (Ledger : P.Result; Offset : Natural; Next : in out Positive; Missing : out Natural) is
   begin
      Missing := 0;
      while Next <= P.Event_Count (Ledger) and then P.Event_At (Ledger, Next).Sequence <= Offset loop
         if P.Event_At (Ledger, Next).Outcome /= P.Missing_Opening then
            Fail ("warm_up_fill");
         end if;
         Missing := Missing + 1;
         Next := Next + 1;
      end loop;
   end Skip_Warm_Up;
   --  Fold of an evaluation index; folds are contiguous and ordered.
   function Locate (Bounds : Reports.Vector; Evaluation : Natural) return Natural is
   begin
      for R of Bounds loop
         if Evaluation in R.First_Evaluation .. R.Last_Evaluation then
            return R.Ordinal;
         end if;
      end loop;
      return 0;
   end Locate;

   --  The active side must equal the original lifecycle evidence.
   function Matches (R : Fold_Report; L : Lifecycle) return Boolean is
     (R.Active.Entry_Equity = L.Opening.Equity and R.Active.Exit_Equity = L.Closing.Equity
      and R.Active.Net_Profit = L.Changes.Net_Profit and R.Active.Commissions = L.Changes.Commissions
      and R.Active.Slippage = L.Changes.Slippage and R.Active.Buys = L.Changes.Buys
      and R.Active.Sells = L.Changes.Sells and R.Active.Cash_Deferrals = L.Changes.Cash_Deferrals
      and R.Active.Missing_Openings = L.Changes.Missing_Openings
      and R.Active.Stale_Held = L.Changes.Stale_Held and R.Active.Stale_Flat = L.Changes.Stale_Flat);
   --  One forward pass over each ledger, then reconciliation of every fold
   --  with the original lifecycles and the unchanged whole-run analysis.
   --  Excess sums the stored Excess_Profit values, never the two sides.
   type Totals is record
      Active, Passive, Excess : Exact_Change := 0;
      Bought : Natural := 0;
   end record;

   procedure Attribute (Run : Result; Ledger : P.Result; Slot : Natural; Item : in out Comparison;
                        Sums : out Totals)
   is
      Log : constant P.Statistics := P.Summary (Ledger);
      Desired : constant Backtest.Intraday.Target_Intent :=
        (if Slot = 0 then (Present => False) else P.Position_At (Ledger, Slot).Desired);
      Active : P.Result renames Run.Ledger.all;
      Capital : constant Money.Amount := P.Settings_Of (Active).Starting_Capital;
      Warm : constant Natural := P.Release_Count (Ledger, Replay.Warm_Up);
      Origin : constant Positive := Run.Frozen.Data (1).Geometry.Bounds.Holdout_First;
      Next_A, Next_P : Positive := 1;
      Bought_A, Bought_P : Natural := 0;
      Decided : constant Natural := (if Desired.Present then Desired.Origin.Sequence - Warm else 0);
      Wanted : constant Boolean := Desired.Present and then Desired.Target /= 0.0;
      Total_A, Total_P, Total_X : Exact_Change := 0;
      Covered, Cancelled, Buys, Sells, Deferrals, Missing, Held, Flat : Natural := 0;
      Fees, Slips : Money.Amount := 0;
   begin
      Skip_Warm_Up (Ledger, Warm, Next_P, Item.Notes.Warm_Up_Missing);
      Item.Notes.Warm_Up_Releases := Warm;
      for K in 1 .. Count (Run) loop
         declare
            S : Selection renames Run.Frozen.Data (K);
            R : Fold_Report;
            Days_A, Days_P : Positive;
         begin
            R := (Ordinal => K, Candidate => S.Winner.Ordinal, Training_ID => S.Training_ID,
                  Selection_ID => S.Selection_ID, Parameter_ID => S.Winner.Parameter_ID,
                  Configuration_ID => S.Winner.Configuration_ID, Lifecycle_ID => Run.Data (K).Lifecycle_ID,
                  First_Evaluation => S.Geometry.Bounds.Holdout_First - Origin + 1,
                  Last_Evaluation => S.Geometry.Bounds.Holdout_Last - Origin + 1,
                  Cancelled => Run.Data (K).Cancelled, others => <>);
            if R.First_Evaluation /= Covered + 1 or else R.Last_Evaluation < R.First_Evaluation then
               Fail ("fold_partition");
            end if;
            R.First_Day := P.Valuation_At (Active, R.First_Evaluation).Timing.Day;
            R.Last_Day := P.Valuation_At (Active, R.Last_Evaluation).Timing.Day;
            Scan (Active, 0, R.First_Evaluation, R.Last_Evaluation, Capital, Next_A, R.Active, Days_A, Bought_A);
            Scan (Ledger, Warm, R.First_Evaluation, R.Last_Evaluation, Capital, Next_P, R.Passive, Days_P, Bought_P);
            R.Sessions := Days_A;
            if Days_A /= Days_P or else not Matches (R, Run.Data (K)) then
               Fail ("active_fold");
            end if;
            R.Excess_Profit := Wide (R.Active.Net_Profit) - Wide (R.Passive.Net_Profit);
            R.Excess_Return :=
              (if R.Active.Period_Return.Available and R.Passive.Period_Return.Available
               then (True, R.Active.Period_Return.Value - R.Passive.Period_Return.Value)
               else (Available => False));
            R.Passive_Decided := Decided in R.First_Evaluation .. R.Last_Evaluation;
            R.Passive_Acquired := Bought_P in R.First_Evaluation .. R.Last_Evaluation;
            R.Pending_At_Entry := Wanted and then Decided in 1 .. R.First_Evaluation - 1
              and then (Bought_P = 0 or else Bought_P >= R.First_Evaluation);
            R.Pending_At_Exit := Wanted and then Decided in 1 .. R.Last_Evaluation
              and then (Bought_P = 0 or else Bought_P > R.Last_Evaluation);
            Covered := R.Last_Evaluation;
            Total_A := Total_A + Wide (R.Active.Net_Profit);
            Total_P := Total_P + Wide (R.Passive.Net_Profit);
            Cancelled := Cancelled + R.Cancelled;
            Buys := Buys + R.Passive.Buys;
            Sells := Sells + R.Passive.Sells;
            Deferrals := Deferrals + R.Passive.Cash_Deferrals;
            Missing := Missing + R.Passive.Missing_Openings;
            Held := Held + R.Passive.Stale_Held;
            Flat := Flat + R.Passive.Stale_Flat;
            Fees := Fees + R.Passive.Commissions;
            Slips := Slips + R.Passive.Slippage;
            Item.Folds.Append (R);
         end;
      end loop;
      --  Read back the stored reports, so the published values themselves are
      --  reconciled. Checking each one before adding it bounds every partial
      --  sum by the difference of two equity changes, within Exact_Change.
      for R of Item.Folds loop
         if R.Excess_Profit /= Wide (R.Active.Net_Profit) - Wide (R.Passive.Net_Profit) then
            Fail ("fold_excess");
         end if;
         Total_X := Total_X + R.Excess_Profit;
      end loop;
      if Total_X /= Total_A - Total_P then
         Fail ("excess_sum");
      end if;
      if Covered /= P.Valuation_Count (Active) or else Covered /= P.Valuation_Count (Ledger)
        or else Next_A /= P.Event_Count (Active) + 1 or else Next_P /= P.Event_Count (Ledger) + 1
        or else Total_A /= Wide (P.Summary (Active).Net_Profit) or else Total_P /= Wide (Log.Net_Profit)
        or else Cancelled /= Run.Cancelled or else Buys /= Log.Buys or else Sells /= Log.Sells
        or else Deferrals /= Log.Cash_Deferrals or else Missing + Item.Notes.Warm_Up_Missing /= Log.Missing_Openings
        or else Held /= Log.Stale_Held or else Flat /= Log.Stale_Flat
        or else Fees /= Log.Final.Commissions or else Slips /= Log.Final.Slippage
      then
         Fail ("reconciliation");
      end if;
      Item.Notes.Decision_Fold := (if Decided = 0 then 0 else Locate (Item.Folds, Decided));
      Item.Notes.Acquisition_Fold := Locate (Item.Folds, Bought_P);
      Sums := (Total_A, Total_P, Total_X, Bought_P);
   end Attribute;
   function Compare
     (Run : Result; Input : not null access constant Replay.Intraday.Snapshot;
      Choice : Passive.Definition; Settings : Backtest.Intraday.Portfolios.Configuration;
      Rate : Backtest.Intraday.Performance.Frequency; Bounds : Limits := (others => <>);
      Measure : Boolean := False) return Comparison
   is
      Started : constant Time := Clock;
      Used : Charge;
      Slot : Natural := 0;
   begin
      if Run.Ledger = null or else Run.Frozen = null or else Count (Run) = 0
        or else (for some L of Run.Data => not L.Completed)
      then
         raise Backtest.Execution_Failure with "minute_benchmark_incomplete_validation";
      end if;
      Admit (Run, Input, Choice, Settings, Rate, Bounds, Used, Slot);
      return Item : Comparison do
         declare
            Admitted : constant Time := Clock;
            Ran : Time := Admitted;
            Profile : aliased Passive.Timings;
            Sums : Totals;
            --  Synchronous: the passive ledger exists only during this call.
            procedure Inspect (Ledger : P.Result) is
            begin
               Ran := Clock;
               Attribute (Run, Ledger, Slot, Item, Sums);
            end Inspect;
            function Execute return Passive.Result is
            begin
               Starts.Add;
               return Passive.Compare
                 (Run.Ledger.all, Input, Choice, Settings, Run.Rate, Rate,
                  (Natural (Used.Scheduled), Natural (Used.Slots),
                   (Natural (Used.Evaluations), Natural (Used.Sessions), Natural (Used.Pairs))),
                  Profile'Access, Inspect'Access);
            end Execute;
         begin
            Item.Validation := Run.ID;
            Item.Schedule := Schedule_Digest (Run);
            Item.Rate := Run.Rate;
            Item.Reserved := Used;
            Item.Folds.Reserve_Capacity (Ada.Containers.Count_Type (Used.Folds));
            Item.Financial := new Passive.Result'(Execute);
            --  Fold increments reconcile with the unchanged whole-run analysis.
            declare
               Whole : constant Relative.Comparison := Passive.Summary_Of (Item.Financial.all);
               Log : constant Passive.Evidence := Passive.Execution (Item.Financial.all);
               Capital : constant Exact_Change := Wide (Settings.Starting_Capital);
            begin
               if Sums.Active /= Wide (Whole.Strategy.Ending_Equity) - Capital
                 or else Sums.Passive /= Wide (Whole.Benchmark.Ending_Equity) - Capital
                 or else Sums.Active - Sums.Passive /= Wide (Whole.Excess_Profit)
                 or else Sums.Excess /= Wide (Whole.Excess_Profit)
                 or else Log.Passive_Runs /= 1
                 or else Log.Fill.Present /= (Sums.Bought /= 0)
                 or else (Log.Fill.Present and then
                          Log.Fill.Event.Sequence /= Sums.Bought + Item.Notes.Warm_Up_Releases)
               then
                  Fail ("whole_run");
               end if;
            end;
            Item.ID := Digest_Of (Item);
            if Measure then
               Item.Times := (True, To_Duration (Admitted - Started), Profile.Admission + Profile.Execution,
                              Profile.Analysis.Construction + Profile.Analysis.Analytics + Profile.Analysis.Identity,
                              To_Duration (Clock - Ran));
            end if;
         end;
      end return;
   end Compare;

   function Validation_ID (Item : Comparison) return Optimization.Digest is (Item.Validation);
   function Schedule_ID (Item : Comparison) return Optimization.Digest is (Item.Schedule);
   function Benchmark_ID (Item : Comparison) return Optimization.Digest is
     (Passive.Execution (Item.Financial.all).Benchmark_ID);
   function Financial_ID (Item : Comparison) return Optimization.Digest is
     (Passive.Execution (Item.Financial.all).Comparison_ID);
   function Identity (Item : Comparison) return Optimization.Digest is (Item.ID);
   function Execution (Item : Comparison) return Passive.Evidence is (Passive.Execution (Item.Financial.all));
   function Policy_Of (Item : Comparison) return Passive.Definition is (Passive.Policy_Of (Item.Financial.all));
   function Rate_Of (Item : Comparison) return Backtest.Intraday.Performance.Frequency is (Item.Rate);
   function Summary_Of (Item : Comparison) return Relative.Comparison is (Passive.Summary_Of (Item.Financial.all));
   function Release_At (Item : Comparison; Index : Positive) return Relative.Pair is
     (Passive.Release_At (Item.Financial.all, Index));
   function Session_At (Item : Comparison; Index : Positive) return Relative.Pair is
     (Passive.Session_At (Item.Financial.all, Index));
   function Count (Item : Comparison) return Positive is (Item.Folds.Last_Index);
   function Fold_At (Item : Comparison; Ordinal : Positive) return Fold_Report is
     (if Ordinal > Item.Folds.Last_Index then raise Constraint_Error else Item.Folds (Ordinal));
   function Diagnostics_Of (Item : Comparison) return Diagnostics is (Item.Notes);
   function Charge_Of (Item : Comparison) return Charge is (Item.Reserved);
   function Retained_Bytes (Item : Comparison) return Long_Long_Integer is
     (Passive.Retained_Bytes (Item.Financial.all) + Long_Long_Integer (Item'Size) / 8
      + Long_Long_Integer (Item.Folds.Capacity) * Long_Long_Integer (Report_Size));
   function Timings_Of (Item : Comparison) return Timings is (Item.Times);
end Market.Validation.Intraday.Holdouts.Continuous.Benchmarks;
