--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Exceptions;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Continuous_Data;
with Market.Backtest;
with Market.Backtest.Money;
with Market.Backtest.Performance;
with Market.Backtest.Portfolios;
with Market.Bars;
with Market.Optimization.Analysis;
with Market.Optimization.Sweeps;
with Market.Replay;
with Market.Strategies;
with Market.Validation.Continuous.Analysis;
with Market.Validation.Walk_Forward;
with Market.Validation.Windows;

procedure Test_Continuous is
   package BT renames Market.Backtest;
   package P renames BT.Portfolios;
   package M renames BT.Money;
   package F renames BT.Performance;
   package O renames Market.Optimization;
   package A renames O.Analysis;
   package R renames Market.Replay;
   package S renames Market.Strategies;
   package V renames Market.Validation;
   package W renames V.Windows;
   use type M.Amount, F.Ratio, P.Balances, P.Configuration, P.Disposition, R.Phase, R.Release, S.Quantity, S.Run_Outcome;
   use type Market.Bars.Price;

   function Shape (N : Natural) return O.Extents is ([N]);
   function Field (N : Natural; Axis : Positive; Index : Natural) return String is
     (if Index = 0 then "synthetic-rule" else Index'Image);
   function Build (N : Natural; Index : O.Coordinates) return Positive is (Index (1));
   function Canonical (Item : Positive) return String is (Item'Image);
   function Admit (Item : Positive; Finance : P.Configuration) return Boolean is (Item /= 3);

   package Sweep is new O.Sweeps (Positive, Natural, Shape, Field, Build, Canonical, Admit);
   package C is new V.Continuous (Sweep);
   package Decoded is new C.Analysis;
   package Independent is new V.Walk_Forward (Sweep);
   Source : constant Sweep.Provenance :=
     (To_Unbounded_String ("synthetic-tests"), To_Unbounded_String ("1"), To_Unbounded_String ("exclude-3"));
   Limits : constant C.Budget := (2, 6, 8, 56, 16, 8, 24, 8);
   Settings : constant P.Configuration := (M.Parse ("100"), 20.0, (M.Parse ("1"), 0), 100,
                                            P.Cash_Constrained_Next_Open, 252);
   Filters : constant A.Filters := (others => <>);
   By : constant A.Objectives := [(A.Net_Profit, A.Maximize)];
   Plan : constant W.Configuration := (W.Rolling, 1, 12, 4, 4, 4, 0, 2, W.Reject);
   Data : constant Continuous_Data.Quotes :=
     [ [(10.0, 10.0), (10.0, 10.0)], [(10.0, 10.0), (10.0, 10.0)],
       [(10.0, 15.0), (10.0, 10.0)], [(15.0, 16.0), (10.0, 10.0)],
       [(10.0, 10.0), (10.0, 10.0)], [(10.0, 12.0), (10.0, 10.0)],
       [(12.0, 20.0), (10.0, 10.0)], [(20.0, 18.0), (10.0, 10.0)],
       [(0.0, 0.0), (10.0, 10.0)],   [(10.0, 10.0), (10.0, 10.0)],
       [(12.0, 8.0), (10.0, 10.0)],  [(8.0, 9.0), (10.0, 10.0)] ];
   Schedule : BT.Execution_Schedule (6 .. 17);
   Input : R.Snapshot;

   procedure Check (Good : Boolean; Reason : String) is
   begin
      if not Good then
         raise Program_Error with Reason;
      end if;
   end Check;

   type Fault_Mode is (Normal, Factory_Fault, Start_Fault, Warm_Fault, Warm_Order, Evaluation_Fault, Finish_Fault,
                       Training_Fault);
   Fault : Fault_Mode := Normal;
   Monitor : Boolean := False;
   Constructions, Starts, Finishes, Failed : Natural := 0;
   Synthetic_Error : exception;

   type Rule is limited new P.Account_Strategy with record
      Item : Positive;
      Instance : Natural;
      Live, Started : Boolean := False;
   end record;
   overriding procedure Start (Self : in out Rule);
   overriding procedure On_Account_Release
     (Self : in out Rule; Batch : R.Batch; Account : P.Account_Snapshot; Decisions : in out S.Decision_Set);
   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome);

   overriding procedure Start (Self : in out Rule) is
   begin
      Check (not Self.Started, "fresh instance required");
      Self.Started := True;
      if Monitor then
         Starts := Starts + 1;
      end if;
      if (Self.Instance = 6 and then Fault = Start_Fault) or else
        (Self.Instance = 4 and then Fault = Training_Fault)
      then
         raise Synthetic_Error with "private-start";
      end if;
   end Start;

   overriding procedure On_Account_Release
     (Self : in out Rule; Batch : R.Batch; Account : P.Account_Snapshot; Decisions : in out S.Decision_Set)
   is
      Info : constant R.Release := R.Information (Batch);
      Balance : constant P.Balances := P.Balances_Of (Account);
      Holding : constant P.Position := P.Position_At (Account, 1);
      Day : constant String := Info.Day;
      procedure Target (Slot : Positive; Shares : S.Target_Quantity) is
      begin
         S.Set_Target (Decisions, Slot, R.Key_At (Batch, Slot), Shares);
      end Target;
   begin
      Check (Self.Started and then P.Information (Account) = Info, "callback lifecycle clock");
      if Info.Stage = R.Warm_Up then
         Check (Balance.Cash = M.Parse ("100") and then Balance.Equity = Balance.Cash and then
                  Holding.Shares = 0.0 and then Holding.Basis = 0 and then not Holding.Desired.Present,
                "warm-up cash-only isolation");
         if Self.Instance = 6 and then Day = Schedule (13).Day then
            Check (Holding.Mark.Present and then not Holding.Mark.Stale and then Holding.Mark.Price = 18.0,
                   "isolated warm-up may mark an instrument without modifying the live ledger");
         end if;
         if Self.Instance = 6 and then Fault = Warm_Fault then
            raise Synthetic_Error with "private-warm";
         elsif Self.Instance = 6 and then Fault = Warm_Order then
            Target (1, 1.0);
         end if;
         return;
      end if;
      if Self.Instance = 6 and then Fault = Evaluation_Fault then
         raise Synthetic_Error with "private-evaluation";
      end if;
      --  Training-only candidates: choose the larger profitable position on the
      --  first four releases. Both training intervals start with original cash.
      if Info.Sequence = 1 then
         Check (Balance.Equity = M.Parse ("100") and then Holding.Shares = 0.0,
                "training must start from original research capital");
      end if;
      if Self.Item /= 1 then
         return;
      end if;
      if Day = Schedule (10).Day then -- source 5
         Target (1, 4.0);
      elsif Day = Schedule (13).Day then -- source 8, last decision of fold one
         Target (1, 0.0);
         Target (2, 1.0);
      elsif Day = Schedule (15).Day then -- source 10, first possible new sell decision
         Target (1, 2.0);
      elsif Day = Schedule (6).Day then -- source 1
         Target (1, 2.0);
      end if;
      if Self.Instance = 6 and then not Self.Live then
         Check (Holding.Shares = 4.0 and then Holding.Basis = M.Parse ("41.4") and then
                  Balance.Cash = M.Parse ("58.6") and then Balance.Equity = M.Parse ("130.6") and then
                  Holding.Mark.Stale and then not Holding.Desired.Present and then not Holding.Unresolved.Present,
                "first callback sees carried cash, basis, stale marks and no active target");
         Self.Live := True;
      end if;
   end On_Account_Release;

   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome) is
   begin
      if Monitor then
         Finishes := Finishes + 1;
         if Outcome = S.Failed then
            Failed := Failed + 1;
         end if;
      end if;
      if (Self.Instance = 3 and then Fault = Finish_Fault) or else
        (Self.Instance = 6 and then Fault = Evaluation_Fault)
      then
         raise Constraint_Error with "private-cleanup";
      end if;
   end Finish;

   function Factory (Item : Positive; Finance : P.Configuration) return P.Account_Strategy'Class is
   begin
      Check (Finance = Settings, "unchanged assumptions");
      if Monitor then
         Constructions := Constructions + 1;
         if Constructions = 6 and then Fault = Factory_Fault then
            raise Synthetic_Error with "private-factory";
         end if;
      end if;
      return Self : Rule do
         Self.Item := Item;
         Self.Instance := (if Monitor then Constructions else 0);
      end return;
   end Factory;

   function Execute (History : R.Snapshot; Geometry : W.Configuration := Plan; Cap : C.Budget := Limits;
                     Policy : O.Execution_Policy := O.Sequential; Axis_Size : Natural := 3;
                     Bounds : A.Filters := Filters) return C.Result is
     (C.Run_Account (History, Schedule, Geometry, Axis_Size, Source, Settings, Bounds, By, Cap, Factory'Access, Policy));

   procedure Exact (Ledger : P.Result) is
      Summary : constant P.Report := P.Summary (Ledger);
      type Expected_Curve is array (Positive range <>) of M.Amount;
      Expected : constant Expected_Curve :=
        [M.Parse ("100"), M.Parse ("106.6"), M.Parse ("138.6"), M.Parse ("130.6"), M.Parse ("130.6"),
         M.Parse ("98.6"), M.Parse ("97.36"), M.Parse ("99.36")];
   begin
      Check (P.Initial_Balances (Ledger).Cash = M.Parse ("100") and then
             P.Release_Count (Ledger, R.Evaluation) = 8 and then P.Release_Count (Ledger, R.Warm_Up) = 0,
             "funded once; warm-up never enters equity curve");
      for Index in Expected'Range loop
         declare
            Valuation : constant P.Valuation := P.Valuation_At (Ledger, Index);
            Account : P.Balances renames Valuation.Account;
         begin
            Check (Valuation.Sequence = Index and then Valuation.Day = Schedule (9 + Index).Day and then
                   Account.Equity = Expected (Index) and then Account.Cash >= 0 and then
                   Account.Cash + Account.Market_Value = Account.Equity and then
                   M.Parse ("100") + Account.Realized + Account.Unrealized = Account.Equity,
                   "exact scheduled continuous valuation" & Index'Image);
         end;
      end loop;
      Check (Summary.Buys = 1 and then Summary.Sells = 1 and then Summary.Missing_Openings = 1 and then
             Summary.Cash_Deferrals = 0 and then Summary.Unresolved_Targets = 0 and then P.Event_Count (Ledger) = 3,
             "no obsolete buy or sell executes after the boundary");
      Check (P.Event_At (Ledger, 1).Intent.Origin.Sequence = 1 and then P.Event_At (Ledger, 1).Sequence = 2 and then
             P.Event_At (Ledger, 2).Outcome = P.Missing_Opening and then not P.Event_At (Ledger, 2).Intent.Present and then
             P.Event_At (Ledger, 3).Intent.Origin.Sequence = 6 and then P.Event_At (Ledger, 3).Sequence = 7,
             "accepted intentions use global next-open order");
      Check (P.Event_At (Ledger, 3).Released_Basis = M.Parse ("20.7") and then
             P.Position_At (Ledger, 1).Shares = 2.0 and then P.Position_At (Ledger, 1).Basis = M.Parse ("20.7"),
             "partial sale preserves weighted-average basis and final holdings");
      Check (Summary.Final.Cash = M.Parse ("81.36") and then Summary.Final.Realized = M.Parse ("2.06") and then
             Summary.Final.Unrealized = M.Parse ("-2.7") and then Summary.Final.Commissions = M.Parse ("2") and then
             Summary.Final.Slippage = M.Parse ("0.64") and then Summary.Final.Buy_Notional = M.Parse ("40.4") and then
             Summary.Final.Sell_Notional = M.Parse ("23.76") and then Summary.Metrics.Net_Profit = M.Parse ("-0.64"),
             "exact cumulative realized and unrealized accounting and costs");
      Check (P.Mark_At (Ledger, 5, 1).Stale and then P.Mark_At (Ledger, 5, 1).At_Time =
             P.Valuation_At (Ledger, 4).At_Time and then Summary.Metrics.Stale_Valuations = 1,
             "stale mark retains original availability");
      Check (Summary.Metrics.Maximum_Drawdown.Has_Loss and then
             abs (Summary.Metrics.Maximum_Drawdown.Magnitude - 41.24 / 138.6) < 1.0E-15 and then
             Summary.Metrics.Maximum_Drawdown.Peak_At = P.Valuation_At (Ledger, 3).At_Time and then
             Summary.Metrics.Maximum_Drawdown.Trough_At = P.Valuation_At (Ledger, 7).At_Time and then
             abs (Summary.Metrics.Total_Return + 0.0064) < 1.0E-15,
             "drawdown spans two folds and total return uses original capital");
   end Exact;

   procedure Reset is
   begin
      Constructions := 0;
      Starts := 0;
      Finishes := 0;
      Failed := 0;
   end Reset;

   type Idle is limited new S.Strategy with null record;
   overriding procedure Start (Self : in out Idle) is null;
   overriding procedure Finish (Self : in out Idle; Outcome : S.Run_Outcome) is null;
   overriding procedure On_Release (Self : in out Idle; Batch : R.Batch; Decisions : in out S.Decision_Set) is null;

   function Cash (Item : Positive; Finance : P.Configuration) return S.Strategy'Class is
   begin
      return Self : Idle;
   end Cash;

   procedure Equivalence is
      Whole : constant C.Result := C.Run_Fixed
        (Input, Schedule, Plan, 3, Source, Settings, Filters, By, Limits, Cash'Access);
      function Single return C.Result is
         Local : R.Snapshot;
         Local_Schedule : BT.Execution_Schedule (1 .. 12);
      begin
         Continuous_Data.Generate (Local, Local_Schedule, Data);
         return C.Run_Fixed (Local, Local_Schedule, (W.Fixed_Holdout, 1, 12, 4, 8, 1, 0, 0, W.Reject),
                             3, Source, Settings, Filters, By, Limits, Cash'Access);
      end Single;
      Owned : constant C.Result := Single;
      Independent_Test : constant Independent.Result := Independent.Run_Fixed (Input, Schedule,
        (W.Fixed_Holdout, 1, 12, 4, 8, 1, 0, 0, W.Reject), 3, Source, Settings, Filters, By, (1, 4, 56, 4), Cash'Access);
      Scope : aliased constant R.Snapshot := R.Slice (Input, 5, 5, 12);
      Self : Idle;
      Direct : constant P.Result := P.Run (Scope'Access, Self, Schedule (10 .. 17), Settings);
      procedure Compare (Ledger : P.Result) is
         Stats : constant P.Report := P.Summary (Ledger);
      begin
         Check (Stats.Final = P.Summary (Direct).Final and then Stats.Buys = 0 and then Stats.Sells = 0 and then
                Stats.Missing_Openings = 1 and then not Stats.Metrics.Maximum_Drawdown.Has_Loss and then
                not Stats.Metrics.Sharpe.Available, "reset-insensitive direct equivalence and optional risk");
         for I in 1 .. 8 loop
            Check (P.Valuation_At (Ledger, I).Account = P.Valuation_At (Direct, I).Account and then
                   P.Valuation_At (Ledger, I).At_Time = P.Valuation_At (Direct, I).At_Time,
                   "direct valuation equals continuous valuation");
         end loop;
      end Compare;
   begin
      C.Visit_Portfolio (Whole, Compare'Access);
      C.Visit_Portfolio (Owned, Compare'Access);
      Check (C.Fold_At (Owned, 1).Exit_State.Account = Independent.Fold_At (Independent_Test, 1).Runs.Testing.Report.Final
             and then C.Fold_At (Owned, 1).Selection_ID = Independent.Fold_At (Independent_Test, 1).Selection_ID,
             "owned single-fold result equals independent evaluation after replay finalization");
   end Equivalence;

   procedure Isolated_First_Mark is
      --  Source release 4 is visible in isolated warm-up. Release 5 is
      --  missing, and no source release before 5 has touched the live ledger.
      History : R.Snapshot;
      Opens : BT.Execution_Schedule (1 .. 6);
      Seen_Warm, Seen_Live : Boolean := False;
      type Observe is limited new P.Account_Strategy with null record;
      overriding procedure Start (Self : in out Observe) is null;
      overriding procedure Finish (Self : in out Observe; Outcome : S.Run_Outcome) is null;
      overriding procedure On_Account_Release
        (Self : in out Observe; Batch : R.Batch; Account : P.Account_Snapshot; Decisions : in out S.Decision_Set);
      overriding procedure On_Account_Release
        (Self : in out Observe; Batch : R.Batch; Account : P.Account_Snapshot; Decisions : in out S.Decision_Set)
      is
         Info : constant R.Release := R.Information (Batch);
         Mark : constant P.Closing_Mark := P.Position_At (Account, 1).Mark;
      begin
         if Info.Stage = R.Warm_Up then
            Check (Mark.Present and then Mark.Price = 99.0 and then not Mark.Stale, "isolated warm-up mark");
            Seen_Warm := True;
         elsif Info.Day = Opens (5).Day then
            Check (Seen_Warm and then not R.Available (Batch, 1) and then not Mark.Present,
                   "missing first live release does not import its isolated warm-up mark");
            Seen_Live := True;
         end if;
      end On_Account_Release;
      function Build_Probe (Item : Positive; Finance : P.Configuration) return P.Account_Strategy'Class is
      begin
         return Self : Observe;
      end Build_Probe;
   begin
      Continuous_Data.Generate (History, Opens,
        [[(10.0, 10.0)], [(10.0, 10.0)], [(10.0, 10.0)], [(10.0, 99.0)], [(0.0, 0.0)], [(10.0, 10.0)]]);
      declare
         Item : constant C.Result := C.Run_Account (History, Opens,
           (W.Fixed_Holdout, 1, 6, 4, 2, 1, 0, 1, W.Reject), 1, Source, Settings, Filters, By,
           (1, 1, 2, 5, 2, 2, 4, 2), Build_Probe'Access);
      begin
         Check (C.Count (Item) = 1 and Seen_Live, "observed first missing evaluation release");
      end;
   end Isolated_First_Mark;

   procedure Zero_Entry is
      --  0.01 shares at $0.000001 cost one quantum. Their $0.00000001
      --  close rounds to no market value, leaving exact zero entry equity.
      type Tiny is limited new S.Strategy with null record;
      overriding procedure Start (Self : in out Tiny) is null;
      overriding procedure Finish (Self : in out Tiny; Outcome : S.Run_Outcome) is null;
      overriding procedure On_Release (Self : in out Tiny; Batch : R.Batch; Decisions : in out S.Decision_Set);
      overriding procedure On_Release (Self : in out Tiny; Batch : R.Batch; Decisions : in out S.Decision_Set) is
      begin
         if R.Information (Batch).Sequence = 1 then
            S.Set_Target (Decisions, 1, R.Key_At (Batch, 1), 0.01);
         end if;
      end On_Release;
      function Buy (Item : Positive; Finance : P.Configuration) return S.Strategy'Class is
      begin
         return Self : Tiny;
      end Buy;
      History : R.Snapshot;
      Opens : BT.Execution_Schedule (1 .. 6);
      Funding : constant P.Configuration := (1, 0.01, (0, 0), 0, P.Cash_Constrained_Next_Open, 252);
   begin
      Continuous_Data.Generate (History, Opens,
        [[(0.000001, 0.000001)], [(0.000001, 0.000001)], [(0.000001, 0.000001)],
         [(0.000001, 0.00000001)], [(0.00000001, 0.00000001)], [(0.00000001, 0.000001)]]);
      declare
         Item : constant C.Result := C.Run_Fixed (History, Opens, (W.Rolling, 1, 6, 2, 2, 2, 0, 0, W.Reject),
           1, Source, Funding, Filters, By, (2, 2, 4, 4, 4, 4, 8, 4), Buy'Access);
         Second : constant C.Fold_Report := C.Fold_At (Item, 2);
         procedure Check_Performance (Ledger : P.Result) is
            Metrics : constant F.Summary := P.Summary (Ledger).Metrics;
         begin
            Check (Metrics.Undefined_Returns = 2 and then not Metrics.Sharpe.Available and then
                   not Metrics.Annualized_Volatility.Available and then Metrics.Maximum_Drawdown.Magnitude = 1.0,
                   "zero equity periods do not disappear from whole-run risk analytics");
         end Check_Performance;
      begin
         Check (Second.Entry_State.Account.Equity = 0 and then Second.Exit_State.Account.Equity = 1 and then
                Second.Equity_Change = 1 and then not Second.Period_Return.Available,
                "fold return unavailable at zero entry despite recovery");
         C.Visit_Portfolio (Item, Check_Performance'Access);
      end;
   end Zero_Entry;

   procedure Selection_Isolation is
      --  This probe has no lifecycle counters. Reversing the last held-out
      --  close would reverse a held-out ranking but cannot affect training.
      type Probe is limited new S.Strategy with record
         Item : Positive;
      end record;
      overriding procedure Start (Self : in out Probe) is null;
      overriding procedure Finish (Self : in out Probe; Outcome : S.Run_Outcome) is null;
      overriding procedure On_Release (Self : in out Probe; Batch : R.Batch; Decisions : in out S.Decision_Set);
      overriding procedure On_Release (Self : in out Probe; Batch : R.Batch; Decisions : in out S.Decision_Set) is
      begin
         if Self.Item = 1 and then R.Information (Batch).Sequence = 1 then
            S.Set_Target (Decisions, 1, R.Key_At (Batch, 1), 1.0);
         end if;
      end On_Release;
      function Create (Item : Positive; Finance : P.Configuration) return S.Strategy'Class is
      begin
         return Self : Probe do
            Self.Item := Item;
         end return;
      end Create;
      function Run (Last_Close : Market.Bars.Price) return C.Result is
         History : R.Snapshot;
         Opens : BT.Execution_Schedule (1 .. 4);
      begin
         Continuous_Data.Generate (History, Opens,
           [[(10.0, 10.0)], [(10.0, 20.0)], [(10.0, 10.0)], [(10.0, Last_Close)]]);
         return C.Run_Fixed (History, Opens, (W.Fixed_Holdout, 1, 4, 2, 2, 2, 0, 0, W.Reject),
                             2, Source, Settings, Filters, By, (1, 2, 3, 4, 2, 3, 4, 2), Create'Access);
      end Run;
      Rising : constant C.Result := Run (20.0);
      Falling : constant C.Result := Run (5.0);
   begin
      Check (C.Fold_At (Rising, 1).Selection_ID = C.Fold_At (Falling, 1).Selection_ID and then
             C.Fold_At (Falling, 1).Selected.Ordinal = 1, "later bars and opens cannot change earlier evidence");
   end Selection_Isolation;
begin
   Continuous_Data.Generate (Input, Schedule, Data);
   if Ada.Command_Line.Argument_Count /= 0 then
      Selection_Isolation;
      return;
   end if;
   Monitor := True;
   declare
      Item : constant C.Result := Execute (Input);
      Desc : constant Decoded.Summary := Decoded.Describe (Item);
      Before : constant C.Fold_Report := C.Fold_At (Item, 1);
      After : constant C.Fold_Report := C.Fold_At (Item, 2);
   begin
      Check (Starts = 6 and then Finishes = 6 and then Constructions = 6 and then Failed = 0,
             "one fresh lifecycle per admitted training row and evaluation fold");
      Monitor := False;
      C.Visit_Portfolio (Item, Exact'Access);
      Check (Before.Selected.Ordinal = 1 and then After.Selected.Ordinal = 1 and then Desc.Parameter_Changes = 0 and then
             Before.Equity_Change = M.Parse ("30.6") and then After.Equity_Change = M.Parse ("-31.24") and then
             Desc.Net_Profit = M.Parse ("-0.64") and then Desc.Warm_Up_Releases = 4,
             "exact fold reconciliation; identical settings still replace strategy");
      Check (C.Cancellations (Item) = 2 and then After.Executions.Cancellations = 2 and then
             C.Cancelled_At (Item, 2, 1).Target = 0.0 and then C.Cancelled_At (Item, 2, 2).Target = 1.0 and then
             C.Fold_Of (Item, C.Cancelled_At (Item, 2, 1).Origin.Sequence) = 1 and then C.Fold_Of (Item, 5) = 2,
             "canceled buy and zero-share sell retain provenance");
      declare
         Parallel : constant C.Result := Execute (Input, Policy => O.Parallel (2));
         Reset_Run : constant Independent.Result := Independent.Run_Account
           (Input, Schedule, Plan, 3, Source, Settings, Filters, By, (2, 8, 72, 8), Factory'Access);
         Mutant_Data : Continuous_Data.Quotes := Data;
         Changed : R.Snapshot;
      begin
         Check (C.Identity (Item) = C.Identity (Parallel) and then C.Trace_ID (Item) = C.Trace_ID (Parallel),
                "parallel training preserves all evidence");
         Check (Before.Selection_ID = Independent.Fold_At (Reset_Run, 1).Selection_ID and then
                After.Selection_ID = Independent.Fold_At (Reset_Run, 2).Selection_ID,
                "shared canonical training selection matches independent mode");
         Mutant_Data (9, 1) := (19.0, 20.0);
         Mutant_Data (11, 1) := (3.0, 5.0);
         Continuous_Data.Generate (Changed, Schedule, Mutant_Data);
         declare
            Future : constant C.Result := Execute (Changed);
         begin
            Check (C.Fold_At (Future, 1).Selection_ID = Before.Selection_ID and then
                   C.Fold_At (Future, 2).Selection_ID = After.Selection_ID and then
                   C.Fold_At (Future, 1).Exit_State.Account = Before.Exit_State.Account and then
                   C.Trace_ID (Future) /= C.Trace_ID (Item), "later bars and opens cannot change earlier evidence");
         end;
      end;
      Put_Line ("continuous identity " & C.Identity (Item));
      Put_Line ("continuous exact trace " & C.Trace_ID (Item));
   end;

   Equivalence;
   Isolated_First_Mark;
   Selection_Isolation;
   Zero_Entry;
   Monitor := True;
   for Mode in Factory_Fault .. Training_Fault loop
      Reset;
      Fault := Mode;
      begin
         declare
            Not_Returned : constant C.Result := Execute (Input);
         begin
            raise Program_Error with "failure returned a result";
         end;
      exception
         when E : C.Run_Failure =>
            declare
               Message : constant String := Ada.Exceptions.Exception_Message (E);
            begin
               Check (Ada.Strings.Fixed.Index (Message, "private-") = 0 and then Starts = Finishes,
                      "cleanup exactly once; no private exception message");
               if Mode = Evaluation_Fault then
                  Check (Ada.Strings.Fixed.Index (Message, "SYNTHETIC_ERROR") > 0 and then Failed = 1,
                         "cleanup failure cannot mask evaluation failure");
               elsif Mode = Finish_Fault then
                  Check (Constructions = 3 and then Failed = 0, "failed Finish prevents next boundary");
               elsif Mode = Training_Fault then
                  Check (Constructions = 4 and then Failed = 1, "failed training stops replacement");
               end if;
            end;
      end;
   end loop;
   Fault := Normal;
   Reset;
   declare
      Too_Small : C.Budget := Limits;
      Disjoint : W.Configuration := Plan;
      No_Held_Out_Winner : A.Filters := Filters;
   begin
      Too_Small.Financial_Records := 23;
      Disjoint.Step := 5;
      begin
         declare
            Not_Returned : constant C.Result := Execute (Input, Cap => Too_Small);
         begin
            raise Program_Error with "limit accepted";
         end;
      exception
         when V.Limit_Exceeded => Check (Constructions = 0, "resource rejection before factories");
      end;
      begin
         declare
            Not_Returned : constant C.Result := Execute (Input, Geometry => Disjoint);
         begin
            raise Program_Error with "discontinuous plan accepted";
         end;
      exception
         when V.Invalid_Plan => Check (Constructions = 0, "plan rejection before factories");
      end;
      begin
         declare
            Not_Returned : constant C.Result := Execute (Input, Axis_Size => 0);
         begin
            raise Program_Error with "empty grid accepted";
         end;
      exception
         when E : C.Selection_Failure =>
            Check (Constructions = 0 and then Ada.Strings.Fixed.Index
                     (Ada.Exceptions.Exception_Message (E), "fold=1 training=1..4") > 0, "fail closed on empty grid");
      end;
      --  Fold one net profit is 10.8 USD; fold two training nets 30.6 USD.
      --  Require <= $20 so the second scheduled selection fails after a valid fold.
      No_Held_Out_Winner (A.Net_Profit) := (A.Minimize, (A.Monetary, M.Parse ("20")));
      No_Held_Out_Winner (A.Buy_Fills) := (A.Maximize, (A.Counter, 1));
      Reset;
      begin
         declare
            Not_Returned : constant C.Result := Execute (Input, Bounds => No_Held_Out_Winner);
         begin
            raise Program_Error with "no-winner fold returned a report";
         end;
      exception
         when E : C.Selection_Failure =>
            Check (Constructions = 5 and then Finishes = 5 and then Ada.Strings.Fixed.Index
                     (Ada.Exceptions.Exception_Message (E), "fold=2 training=5..8") > 0,
                   "late no-winner failure does not reuse or liquidate the old strategy");
      end;
   end;
   Put_Line ("continuous exact, chronological and lifecycle checks passed");
end Test_Continuous;