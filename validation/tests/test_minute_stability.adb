--  SPDX-License-Identifier: Apache-2.0
--  VALIDATION-015: parameter stability of completed minute validations.
--  Synthetic data only. The fixtures reproduce the VALIDATION-010 round-trip
--  bars and the VALIDATION-011 Case A bars; their existing identities are
--  asserted. Nonzero exit on failure.
with Ada.Command_Line;
with Ada.Integer_Text_IO;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Backtest.Intraday.Performance;
with Market.Backtest.Intraday.Portfolios;
with Market.Backtest.Money;
with Market.Bars;
with Market.Collection.Intraday;
with Market.Optimization.Intraday_Analysis;
with Market.Optimization.Intraday_Sweeps;
with Market.Replay.Intraday;
with Market.Storage;
with Market.Strategies.Intraday;
with Market.Validation.Intraday.Holdouts.Continuous.Sensitivity;
with Market.Validation.Intraday.Holdouts.Continuous.Stability;
with Market.Validation.Intraday.Holdouts.Walk_Forward.Stability;
with Market.Validation.Intraday.Stability;
with Market.Validation.Sensitivity.Scenarios;
with Market.Validation.Windows;

procedure Test_Minute_Stability is
   package M renames Market.Replay.Intraday;
   package C renames Market.Collection.Intraday;
   package O renames Market.Optimization;
   package P renames Market.Backtest.Intraday.Portfolios;
   package Money renames Market.Backtest.Money;
   package S renames Market.Strategies;
   package St renames Market.Validation.Intraday.Stability;
   package SC renames Market.Validation.Sensitivity.Scenarios;
   use Market.Validation.Windows, O.Intraday_Analysis;
   use type Market.Replay.Phase, Money.Amount, Market.Bars.Price, Ratio, O.Extents, P.Balances;
   use type St.Availability, St.Work_Count, St.Money_Change, St.Limits, St.Outcome, St.Funding_Mode, St.Value_Count;

   type Event is (Factories, Starts, Finishes, Built, Shapes, Fields, Encoded, Admitted, Reads);
   type Counts is array (Event) of Natural;
   protected Monitor is
      procedure Add (Kind : Event);
      function Snapshot return Counts;
   private
      Total : Counts := [others => 0];
   end Monitor;
   protected body Monitor is
      procedure Add (Kind : Event) is
      begin
         Total (Kind) := Total (Kind) + 1;
      end Add;
      function Snapshot return Counts is (Total);
   end Monitor;

   function USD (Dollars : Integer) return Money.Amount is (Money.Amount (Dollars) * Money.Scale);
   function Near (X, Y : Ratio) return Boolean is (abs (X - Y) < 1.0E-15);

   --  Fixture switches, written by the main task only between runs.
   type Style is (Round_Trip, Ownership, Table, Tick, Overnight, Carry);
   Mode : Style := Round_Trip;
   Blocked : Natural := 0;
   Shares : array (1 .. 100, 1 .. 9) of Natural := [others => [others => 0]];
   type Bar_Data is record
      Present : Boolean := True;
      Open, Close : Market.Bars.Price := 10.0;
   end record;
   Bars : array (1 .. 9, 30 .. 34) of Bar_Data;
   Days : Positive := 6;
   Calendar : Unbounded_String;

   function Date (D : Positive) return String is ("2024-01-0" & D'Image (2 .. 2));
   function Stamp (D, I : Positive) return Market.Collection.Timestamp is
     (Date (D) & "T14:" & I'Image (2 .. 3) & ":00Z");
   Key : constant Market.Storage.Series :=
     (Market.Bars.Synthetic, To_Unbounded_String ("A"), Market.Bars.Synthetic_Feed, Market.Bars.Raw,
      To_Unbounded_String ("1Min"), To_Unbounded_String ("USD"), To_Unbounded_String (Date (1)));

   procedure Read
     (Series : Market.Storage.Series; First, Last : Market.Collection.Timestamp; Limit : Positive;
      Visit : not null access procedure (Actual : Market.Storage.Series; Item : Market.Bars.Bar))
   is
      D : constant Positive := Positive'Value (First (9 .. 10));
      Sent : Natural := 0;
   begin
      Monitor.Add (Reads);
      for I in 30 .. 34 loop
         if Bars (D, I).Present and then Stamp (D, I) >= First and then Stamp (D, I) <= Last then
            declare
               X : Bar_Data renames Bars (D, I);
            begin
               Visit (Series, Market.Bars.Create
                 ("A", Stamp (D, I), X.Open, Market.Bars.Price'Max (X.Open, X.Close),
                  Market.Bars.Price'Min (X.Open, X.Close), X.Close, 1.0, Series.Provider, Series.Feed,
                  Series.Adjustment));
            end;
            Sent := Sent + 1;
            exit when Sent = Limit;
         end if;
      end loop;
   end Read;

   function Fixture return M.Snapshot is
      Spans : C.Interval_Lists.Vector;
   begin
      for D in 1 .. Days loop
         Spans.Append (C.Interval'(Date (D), Stamp (D, 30), Stamp (D, 35)));
      end loop;
      return Input : M.Snapshot do
         M.Admit (Input, (Stamp (1, 30), Stamp (1, 30), Stamp (Days, 34), 0, Stamp (Days, 35),
                          Market.Replay.Allow_Missing),
                  C.Create (To_String (Calendar), "UTC", Date (1), Date (Days), Spans), [Key], Read'Access);
      end return;
   end Fixture;

   --  Ordinal I resolves to parameter Code (I); Names shifts the axis names.
   type Code_List is array (1 .. 81) of Positive;
   type Space is record
      Shape : O.Extents (1 .. 4) := [others => 1];
      Rank : Positive := 1;
      Names : Natural := 0;
      Code : Code_List := [for I in 1 .. 81 => I];
   end record;
   function Line (Size : Natural) return Space is ((Shape => [1 => Size, others => 1], others => <>));
   function Shape (Item : Space) return O.Extents is
   begin
      Monitor.Add (Shapes);
      return Item.Shape (1 .. Item.Rank);
   end Shape;
   function Field (Item : Space; Axis : Positive; Index : Natural) return String is
   begin
      Monitor.Add (Fields);
      return (if Index > 0 then Index'Image elsif Item.Rank = 1 and Item.Names = 0 then "rule"
              else "axis" & Integer'Image (Axis + Item.Names));
   end Field;
   function Build (Item : Space; Indices : O.Coordinates) return Positive is
      Offset : Natural := 0;
   begin
      Monitor.Add (Built);
      for Axis in Indices'Range loop
         Offset := Offset * Item.Shape (Axis) + Indices (Axis) - 1;
      end loop;
      return Item.Code (Offset + 1);
   end Build;
   function Encode (Item : Positive) return String is
   begin
      Monitor.Add (Encoded);
      return Item'Image;
   end Encode;
   function Admit (Item : Positive; Settings : P.Configuration) return Boolean is
      pragma Unreferenced (Settings);
   begin
      Monitor.Add (Admitted);
      return Item /= Blocked;
   end Admit;
   package Sweep is new O.Intraday_Sweeps (Positive, Space, Shape, Field, Build, Encode, Admit);
   package Validation is new Market.Validation.Intraday.Holdouts (Sweep);
   package Walk is new Validation.Walk_Forward;
   package Live is new Validation.Continuous;
   package Cost is new Live.Sensitivity;
   package Walk_St is new Walk.Stability;
   package Live_St is new Live.Stability;

   procedure Propose (Item : Positive; Batch : M.Batch; Decisions : in out S.Intraday.Decision_Set) is
      Clock : constant M.Release := M.Information (Batch);
      Minute : constant Natural := Natural'Value (Clock.Label (15 .. 16));
      Size : constant S.Quantity :=
        (case Mode is
            when Round_Trip => (if Item = 1 then 1.0 else 0.0),
            when Ownership | Carry => (if Item = 1 then 10.0 else 0.0),
            when Table => S.Quantity (Shares (Item, Positive'Value (Clock.Day (9 .. 10)))),
            when Tick => 0.00000001,
            when Overnight => (if Item = 1 then 1.0 else 0.0));
      use type S.Quantity;
   begin
      if Clock.Stage /= Market.Replay.Evaluation or else Size = 0.0 or else not M.Available (Batch, 1) then
         return;
      elsif Minute = (if Mode = Overnight then 50 else 30) then
         S.Intraday.Set_Target (Decisions, 1, M.Key_At (Batch, 1), Size);
      elsif Mode = Carry and Clock.Day = Date (3) and Minute = 32 then
         S.Intraday.Set_Target (Decisions, 1, M.Key_At (Batch, 1), 0.0);
      elsif (Mode in Round_Trip | Table and Minute = 32) or (Mode = Ownership and Minute = 34) or
        (Mode = Overnight and Minute = 58)
      then
         S.Intraday.Set_Target (Decisions, 1, M.Key_At (Batch, 1), 0.0);
      end if;
   end Propose;

   type Rule is limited new S.Intraday.Strategy with record
      Item : Positive;
   end record;
   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome);
   overriding procedure On_Release (Self : in out Rule; Batch : M.Batch; Decisions : in out S.Intraday.Decision_Set);
   overriding procedure Start (Self : in out Rule) is
   begin
      Monitor.Add (Starts);
   end Start;
   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome) is
   begin
      Monitor.Add (Finishes);
   end Finish;
   overriding procedure On_Release (Self : in out Rule; Batch : M.Batch; Decisions : in out S.Intraday.Decision_Set) is
   begin
      Propose (Self.Item, Batch, Decisions);
   end On_Release;
   function Create (Item : Positive; Finance : P.Configuration) return S.Intraday.Strategy'Class is
   begin
      Monitor.Add (Factories);
      return Self : Rule do
         Self.Item := Item;
      end return;
   end Create;

   type Planner is new P.Account_Strategy with record
      Item : Positive;
   end record;
   overriding procedure Finish (Self : in out Planner; Outcome : S.Run_Outcome);
   overriding procedure On_Account_Release
     (Self : in out Planner; Batch : M.Batch; Account : P.Account_Snapshot; Decisions : in out S.Intraday.Decision_Set);
   overriding procedure Start (Self : in out Planner) is
   begin
      Monitor.Add (Starts);
   end Start;
   overriding procedure Finish (Self : in out Planner; Outcome : S.Run_Outcome) is
   begin
      Monitor.Add (Finishes);
   end Finish;
   overriding procedure On_Account_Release
     (Self : in out Planner; Batch : M.Batch; Account : P.Account_Snapshot; Decisions : in out S.Intraday.Decision_Set) is
   begin
      pragma Assert (P.Balances_Of (Account).Cash >= 0);
      Propose (Self.Item, Batch, Decisions);
   end On_Account_Release;
   function Create_Aware (Item : Positive; Finance : P.Configuration) return P.Account_Strategy'Class is
   begin
      Monitor.Add (Factories);
      return Self : Planner do
         Self.Item := Item;
      end return;
   end Create_Aware;

   Source : Sweep.Provenance;
   Config : P.Configuration :=
     (USD (100), 10.0, (0, 0), 0, P.Cash_Constrained_Next_Eligible_Minute_Open);
   Goals : constant Objectives := [(Final_Equity, Maximize)];
   No_Filter : constant Filters := [others => <>];
   Split : Configuration := (Rolling, 1, 30, 2, 1, 1, 0, 0, Reject);
   Profit : constant Objective := (Net_Profit, Maximize);
   function Policy (K : Positive; Bound : Integer := 0; Axis, Second : Natural := 0) return St.Policy is
     (K, Profit, (Monetary, Exact_Money (USD (Bound))), Axis, Second);
   function At_Least (Dollars : Integer) return Filters is
     ([Net_Profit => (Maximize, (Monetary, Exact_Money (USD (Dollars)))), others => <>]);

   procedure Use_Round_Trip is
      Change : constant array (1 .. 6) of Integer := [6, 2, -5, 1, 3, -2];
   begin
      Mode := Round_Trip;
      Bars := [others => [others => <>]];
      for D in Change'Range loop
         Bars (D, 34).Open := Market.Bars.Price (10 + Change (D));
         Bars (D, 34).Close := Bars (D, 34).Open;
      end loop;
      Days := 6;
      Calendar := To_Unbounded_String ("walk");
      Source := (To_Unbounded_String ("round-trip"), To_Unbounded_String ("1"), To_Unbounded_String ("all"));
      Config.Starting_Capital := USD (100);
      Split := (Rolling, 1, 30, 2, 1, 1, 0, 0, Reject);
   end Use_Round_Trip;

   procedure Use_Ownership is
   begin
      Mode := Ownership;
      Bars := [others => [others => <>]];
      Bars (1, 34).Close := 11.0;
      Bars (2, 34).Close := 11.0;
      for I in 30 .. 34 loop
         Bars (3, I) := (True, 11.0, (if I = 34 then 12.10 else 11.0));
      end loop;
      Days := 3;
      Calendar := To_Unbounded_String ("continuous");
      Source := (To_Unbounded_String ("ownership"), To_Unbounded_String ("1"), To_Unbounded_String ("all"));
      Config.Starting_Capital := USD (100);
      Split := (Rolling, 1, 15, 1, 1, 1, 0, 0, Reject);
   end Use_Ownership;

   --  Every day gains $1 per share bought, so training profit is Shares.
   procedure Use_Table is
   begin
      Use_Ownership;
      Mode := Table;
      Bars := [others => [others => <>]];
      for D in 1 .. 9 loop
         Bars (D, 34) := (True, 11.0, 11.0);
      end loop;
      Shares := [others => [others => 0]];
      Config.Starting_Capital := USD (1_000);
   end Use_Table;

   --  Every input is finalized before the analysis is returned.
   function Walked (Grid : Space; Rules : St.Policy; Filter : Filters := No_Filter; Golden : String := "";
                    Aware : Boolean := False; Execution : O.Execution_Policy := O.Sequential) return Walk_St.Analysis is
      Input : constant M.Snapshot := Fixture;
      R : constant Walk.Result :=
        (if Aware then Walk.Run_Account (Input, Split, Grid, Source, Config, 250, Filter, Goals, Create_Aware'Access,
                                         Execution => Execution)
         else Walk.Run_Fixed (Input, Split, Grid, Source, Config, 250, Filter, Goals, Create'Access,
                              Execution => Execution));
      Stats : constant Walk.Summary := Walk.Describe (R);
      Before : constant Counts := Monitor.Snapshot;
   begin
      pragma Assert (Golden = "" or else Walk.Identity (R) = Golden, "walk golden");
      return X : constant Walk_St.Analysis := Walk_St.Describe (R, Rules) do
         pragma Assert (Monitor.Snapshot = Before, "analysis executes nothing");
         pragma Assert (X.Report.Parent = Walk.Identity (R) and X.Report.Funding = St.Independent, "walk parent");
         pragma Assert (X.Report.Scheduled = Stats.Scheduled and X.Report.Selected = Stats.Evaluated and
                        X.Report.Missing = Stats.Unevaluable and X.Report.Distinct = Stats.Distinct and
                        X.Report.Adjacent = Stats.Comparable_Pairs and
                        X.Report.Changes = Stats.Parameter_Changes, "reconcile walk");
         pragma Assert ((for all F of Stats.Selections => X.Report.Frequency (F.Parameter_ID) = F.Folds),
                        "reconcile frequencies");
      end return;
   end Walked;

   function Funded (Grid : Space; Rules : St.Policy; Golden : String := ""; Aware : Boolean := False;
                    Filter : Filters := No_Filter) return Live_St.Analysis is
      Input : constant M.Snapshot := Fixture;
      R : constant Live.Result :=
        (if Aware then Live.Run_Account (Input, Split, Grid, Source, Config, 250, Filter, Goals, Create_Aware'Access)
         else Live.Run_Fixed (Input, Split, Grid, Source, Config, 250, Filter, Goals, Create'Access));
      Stats : constant Live.Summary := Live.Describe (R);
      Before : constant Counts := Monitor.Snapshot;
   begin
      pragma Assert (Golden = "" or else Live.Identity (R) = Golden, "continuous golden");
      return X : constant Live_St.Analysis := Live_St.Describe (R, Rules) do
         pragma Assert (Monitor.Snapshot = Before, "analysis executes nothing");
         pragma Assert (X.Report.Parent = Live.Identity (R) and X.Report.Scheduled = Stats.Folds and
                        X.Report.Distinct = Stats.Distinct and X.Report.Changes = Stats.Parameter_Changes,
                        "reconcile continuous");
      end return;
   end Funded;

   Rolling_Golden : constant String := "6c02759eaf6c7dc9edd960ba86fda1e5be91c71a47188514c75a279912314f74";
   Expanding_Golden : constant String := "06b2ef8ab1005847e5721b4677197f1b21fdd4ccf2c4ac979933fa8db6b7b9e1";
   Ownership_Golden : constant String := "8d8ed29635093b4a0d31a22b57d2b8bb1dc5c7b265e7b431bfe0f9552239f38f";
   type Dollars is array (1 .. 4) of Integer;
   type Winners is array (1 .. 4) of Natural;

   procedure Check_Folds (R : St.Report; Expected : Winners; Equity : Dollars; Name : String) is
   begin
      for I in 1 .. 4 loop
         declare
            F : St.Fold renames R.Rows (I);
         begin
            pragma Assert (F.Ordinal = I and F.Selected = (Expected (I) /= 0), Name & " selection" & I'Image);
            pragma Assert (F.Raw = 2 and F.Executed = 2 and F.Excluded = 0, Name & " counts" & I'Image);
            if F.Selected then
               pragma Assert (F.Winner = Expected (I) and F.Top.First_Element = F.Winner, Name & " winner" & I'Image);
               pragma Assert (F.Held_Out.Closing_Equity = USD (Equity (I)) and
                              F.Held_Out.Profit = USD (Equity (I) - 100) and
                              Near (F.Held_Out.Change.Value, Ratio (Equity (I) - 100) / 100.0),
                              Name & " held-out" & I'Image);
            end if;
         end;
      end loop;
   end Check_Folds;

   procedure Show (Name : String; R : St.Report) is
   begin
      Put_Line (Name & " " & R.Evidence_ID & " " & R.ID);
   end Show;

   procedure Selection_Histories is
   begin
      Use_Round_Trip;
      declare
         X : constant Walk_St.Analysis := Walked (Line (2), Policy (1), Golden => Rolling_Golden);
         Two : constant Walk_St.Analysis := Walked (Line (2), Policy (2));
         R : St.Report renames X.Report;
      begin
         Check_Folds (R, [1, 2, 2, 1], [95, 100, 100, 98], "A");
         Show ("A", R);
         pragma Assert (R.Scheduled = 4 and R.Selected = 4 and R.Distinct = 2 and R.Mode_Count = 2, "A frequencies");
         pragma Assert ((for all F of R.Rows => R.Frequency (F.Parameter_ID) = 2 and St.Is_Mode (R, F.Parameter_ID)),
                        "A modes");
         pragma Assert (R.Adjacent = 3 and R.Changes = 2 and Near (R.Change_Rate.Value, 2.0 / 3.0), "A change rate");
         pragma Assert (R.Longest = 2, "A longest run");
         for I in 1 .. 3 loop
            pragma Assert (R.Edges (I).Status = St.Comparable and R.Edges (I).Overlap = (if I = 2 then 1 else 0),
                           "A top one" & I'Image);
            pragma Assert (Two.Report.Edges (I).Overlap = 2 and Two.Report.Edges (I).Jaccard.Value = 1.0,
                           "A top two" & I'Image);
         end loop;
         pragma Assert (R.Rows (1).Lead.Amount = St.Money_Change (USD (8)) and
                        R.Rows (1).Local.Maximum_Adverse.Amount = Money_Difference (USD (8)), "A local surface");
         pragma Assert (R.ID /= Two.Report.ID, "identity binds K");
         for Workers in 1 .. 3 loop
            pragma Assert (Walked (Line (2), Policy (1), Execution => O.Parallel (Workers)).Report.ID = R.ID,
                           "worker equivalence");
         end loop;
         Split.Kind := Expanding;
         declare
            Y : constant Walk_St.Analysis := Walked (Line (2), Policy (1), Golden => Expanding_Golden);
         begin
            Check_Folds (Y.Report, [1, 1, 1, 1], [95, 101, 103, 98], "B");
            Show ("B", Y.Report);
            pragma Assert (Y.Report.Distinct = 1 and Y.Report.Mode_Count = 4 and Y.Report.Adjacent = 3 and
                           Y.Report.Changes = 0 and Y.Report.Change_Rate.Value = 0.0 and Y.Report.Longest = 4, "B");
         end;
         Split.Kind := Rolling;
         declare
            Z : constant Walk_St.Analysis := Walked (Line (2), Policy (1), At_Least (1));
         begin
            Check_Folds (Z.Report, [1, 0, 0, 1], [95, 0, 0, 98], "C");
            Show ("C", Z.Report);
            pragma Assert (Z.Report.Selected = 2 and Z.Report.Missing = 2 and Z.Report.Adjacent = 0 and
                           not Z.Report.Change_Rate.Available, "C coverage");
            pragma Assert (Z.Report.Longest = 1 and Z.Report.Mode_Count = 2, "C longest run");
            pragma Assert ((for all T of Z.Report.Edges => T.Status = St.Gap and not T.Jaccard.Available), "C gaps");
            pragma Assert (not Z.Winners (2).Selected and Z.Winners (4).Candidate.Settings = 1, "C typed winners");
         end;
      end;
   end Selection_Histories;

   procedure Continuous_Funding is
   begin
      Use_Ownership;
      declare
         X : constant Live_St.Analysis := Funded (Line (2), Policy (1), Ownership_Golden);
         Y : constant Walk_St.Analysis := Walked (Line (2), Policy (1));
         First : St.Fold renames X.Report.Rows (1);
         Last : St.Fold renames X.Report.Rows (2);
      begin
         pragma Assert (First.Winner = 1 and Last.Winner = 1 and X.Report.Longest = 2, "D winners");
         Show ("D-continuous", X.Report);
         Show ("D-independent", Y.Report);
         pragma Assert (First.Held_Out.Opening_Equity = USD (100) and First.Held_Out.Closing_Equity = USD (110) and
                        Last.Held_Out.Opening_Equity = USD (110) and Last.Held_Out.Closing_Equity = USD (121),
                        "D uninterrupted equity");
         pragma Assert (Near (First.Held_Out.Change.Value, 0.1) and Near (Last.Held_Out.Change.Value, 0.1), "D returns");
         pragma Assert (Last.Held_Out.Incoming (1).Holding.Shares in 10.0 and Last.Held_Out.Opening.Basis = USD (100) and
                        First.Held_Out.Cancelled = 1, "D inherited position");
         pragma Assert (Y.Report.Rows (2).Held_Out.Closing_Equity = USD (100) and
                        Y.Report.Rows (2).Held_Out.Cash_Deferrals = 3, "D independent reset");
         pragma Assert (X.Report.Evidence_ID = Y.Report.Evidence_ID and X.Report.ID /= Y.Report.ID,
                        "D shared training, distinct funding");
         pragma Assert (Funded (Line (2), Policy (1), Aware => True).Report.Rows (2).Held_Out.Closing_Equity = USD (121)
                        and Walked (Line (2), Policy (1), Aware => True).Report.Rows (2).Winner = 1, "account-aware");
      end;
      --  A missing final bar leaves a stale mark and a lower actual outcome.
      Bars (3, 34).Present := False;
      declare
         X : constant Live_St.Analysis := Funded (Line (2), Policy (1));
      begin
         pragma Assert (X.Report.Rows (2).Held_Out.Stale_Held = 1 and X.Report.Rows (2).Held_Out.Missing_Openings = 1
                        and X.Report.Rows (2).Held_Out.Profit = 0, "stale held-out");
      end;
      --  One tick buys one share quantum; its mark rounds to zero for one day.
      Mode := Tick;
      for D in 1 .. 3 loop
         for I in 30 .. 34 loop
            Bars (D, I) := (True, 1.0, (if D = 2 then 0.00000001 else 1.0));
         end loop;
      end loop;
      Config.Starting_Capital := 1;
      declare
         X : constant Live_St.Analysis := Funded (Line (1), Policy (1));
      begin
         pragma Assert (X.Report.Rows (2).Held_Out.Opening_Equity = 0 and X.Report.Rows (2).Held_Out.Profit = 1 and
                        not X.Report.Rows (2).Held_Out.Change.Available, "zero entry equity");
      end;
   end Continuous_Funding;

   type Row_Shares is array (1 .. 9) of Natural;
   procedure Set_Day (Day : Positive; Values : Row_Shares) is
   begin
      for I in Values'Range loop
         Shares (I, Day) := Values (I);
      end loop;
   end Set_Day;

   procedure Grid_Movement is
      Square : constant Space := (Shape => [3, 3, 1, 1], Rank => 2, others => <>);
      function Pair (Left, Right : St.Report; K : Positive := 3) return St.Transition is
        (St.Compare (Left.Rows (1).Ranking, Right.Rows (1).Ranking, K, 200));
   begin
      Use_Table;
      Set_Day (1, [9, 8, 1, 7, 2, 3, 4, 5, 6]);
      Set_Day (2, [6, 8, 1, 7, 2, 9, 3, 4, 5]);
      declare
         X : constant Walk_St.Analysis := Walked (Square, Policy (3, 2, 2, 1));
         T : St.Transition renames X.Report.Edges.Constant_Reference (1).Element.all;
         F : St.Fold renames X.Report.Rows.Constant_Reference (2).Element.all;
         Above : St.Policy := Policy (3, 2);
         Fewer : St.Policy := Policy (3, 1);
      begin
         Show ("E", X.Report);
         pragma Assert (T.Status = St.Comparable and T.Changed and T.Axes = 2, "E movement");
         pragma Assert (T.Manhattan = 3, "E total distance");
         pragma Assert (T.Maximum = 2, "E largest step");
         pragma Assert (T.Overlap = 2 and Near (T.Fraction.Value, 2.0 / 3.0) and Near (T.Jaccard.Value, 0.5) and
                        T.Rank = 4 and T.Shared = 9, "E top sets");
         pragma Assert (F.Winner = 6 and F.Local.Potential = 3 and F.Local.Usable = 3 and F.Local.Meeting = 2 and
                        F.Local.Minimum.Amount = Exact_Money (USD (1)) and
                        F.Local.Maximum_Adverse.Amount = Money_Difference (USD (8)) and
                        Near (F.Local.Mean.Value / Ratio (Money.Scale), 8.0 / 3.0), "E neighborhood");
         pragma Assert (F.Runner_Up.Amount = Exact_Money (USD (8)) and F.Lead.Amount = St.Money_Change (USD (1)),
                        "E lead");
         pragma Assert (F.Line.Element.Data (1).Ordinal = 4 and F.Line.Element.Length = 3 and
                        F.Plane.Element.Data (3, 1).Ordinal = 3 and F.Plane.Element.Data (1, 3).Ordinal = 7, "E slices");
         Above.Threshold.Amount := Above.Threshold.Amount + 1;
         pragma Assert (Walked (Square, Above).Report.Rows (2).Local.Meeting = 1, "one quantum above");
         Fewer.Target.Prefer := Minimize;
         --  Neighbors 1, 2 and 5: one is at most 1, all are at least 1; none exceeds the center 9.
         pragma Assert (Walked (Square, Fewer).Report.Rows (2).Local.Meeting = 1, "minimize threshold");
         pragma Assert (Walked (Square, Fewer).Report.Rows (2).Local.Maximum_Adverse.Amount = 0, "minimize adverse movement");
         Blocked := 9;
         declare
            Y : constant Walk_St.Analysis := Walked (Square, Policy (3, 2));
            G : St.Fold renames Y.Report.Rows (2);
         begin
            pragma Assert (G.Excluded = 1 and G.Local.Potential = 3 and G.Local.Executed = 2 and G.Local.Usable = 2 and
                           G.Local.Meeting = 1, "excluded neighbor");
         end;
         Blocked := 1;
         declare
            Q : constant St.Transition := Pair (X.Report, Walked (Square, Policy (3)).Report);
         begin
            pragma Assert (Q.Status = St.Comparable and not Q.Decision.Executed, "excluded previous winner");
            pragma Assert (Q.Rank = 0, "rank of an excluded previous winner");
         end;
         Blocked := 0;
         declare
            Moved : Space := Square;
            Renamed : Space := Square;
            Wide : constant Space := (Shape => [9, 1, 1, 1], Rank => 2, others => <>);
            Swapped : Space := Square;
            Q, N, W, Z : St.Transition;
         begin
            Moved.Code (1) := 9;
            Moved.Code (9) := 1;
            Renamed.Names := 1;
            Q := Pair (X.Report, Walked (Moved, Policy (3)).Report);
            N := Pair (X.Report, Walked (Renamed, Policy (3)).Report);
            W := Pair (X.Report, Walked (Wide, Policy (3)).Report);
            pragma Assert (Q.Status = St.Incompatible and Q.Manhattan = 0 and not Q.Jaccard.Available, "changed mapping");
            pragma Assert (Q.Known and not Q.Changed, "same parameter at another ordinal");
            pragma Assert (N.Status = St.Incompatible and not N.Changed, "changed axis names");
            pragma Assert (W.Status = St.Incompatible and not W.Changed, "changed extents");
            --  Ordinal 1 wins both times but resolves to another parameter.
            Swapped.Code (1) := 2;
            Swapped.Code (2) := 1;
            Shares (2, 1) := 9;
            Z := Pair (X.Report, Walked (Swapped, Policy (3)).Report);
            pragma Assert (Z.Status = St.Incompatible and Z.Changed, "other parameter at the same ordinal");
            Shares (2, 1) := 8;
         end;
      end;
      declare
         Eight : constant Walk_St.Analysis := Walked (Square, Policy (3), At_Least (8));
         Nine : constant Walk_St.Analysis := Walked (Square, Policy (3), At_Least (9));
         T : St.Transition renames Eight.Report.Edges.Constant_Reference (1).Element.all;
      begin
         pragma Assert (T.Left_Top = 2 and T.Overlap = 1 and T.Fraction.Value = 0.5 and Near (T.Jaccard.Value, 1.0 / 3.0),
                        "actual top sizes");
         pragma Assert (T.Rank = 0 and T.Decision.Executed and T.Decision.Rejected (Net_Profit), "filtered previous winner");
         pragma Assert (Nine.Report.Edges (1).Overlap = 0 and Nine.Report.Edges (1).Jaccard.Value = 0.0, "disjoint");
      end;
      Shares (4, 2) := 6;
      pragma Assert (Near (Walked (Square, Policy (5), At_Least (7)).Report.Edges (1).Jaccard.Value, 0.25), "unequal sizes");
      Set_Day (1, [4, 3, 2, 1, others => 0]);
      Set_Day (2, [1, 2, 3, 4, others => 0]);
      declare
         T : constant St.Transition := Walked
           ((Shape => [1, 4, 1, 1], Rank => 3, others => <>), Policy (1)).Report.Edges (1);
      begin
         pragma Assert (T.Axes = 1 and T.Manhattan = 3 and T.Maximum = 3, "singleton axes and endpoints");
      end;
      Set_Day (1, [5, 5, 5, 1, others => 0]);
      pragma Assert (Walked (Line (4), Policy (2)).Report.Rows (1).Tied = 3 and
                     Walked (Line (4), Policy (2)).Report.Rows (1).Winner = 1, "ties before ordinal");
   end Grid_Movement;

   --  Exchanging two axes keeps the count and the parameters, not the grid.
   procedure Axis_Permutation is
      Wide : constant Space := (Shape => [2, 3, 1, 1], Rank => 2, others => <>);
      Tall : constant Space := (Shape => [3, 2, 1, 1], Rank => 2, others => <>);
   begin
      Use_Table;
      Set_Day (1, [1, 2, 3, 4, 9, 6, others => 0]);
      Set_Day (2, [1, 2, 3, 4, 9, 6, others => 0]);
      declare
         X : constant Walk_St.Analysis := Walked (Wide, Policy (2));
         Y : constant Walk_St.Analysis := Walked (Tall, Policy (2));
         T : constant St.Transition := St.Compare (X.Report.Rows (1).Ranking, Y.Report.Rows (1).Ranking, 2, 12);
         Middle : constant St.Value_Count := St.Frequency_At (X.Report, 1, 2, 2);
         Final : constant St.Value_Count := St.Frequency_At (X.Report, 1, 1, 2);
      begin
         pragma Assert (T.Status = St.Incompatible and T.Known and not T.Changed and T.Overlap = 0, "axis permutation");
         pragma Assert (Middle = (2, 2, 0) and Final = (2, 2, 2), "axis value frequencies");
      end;
   end Axis_Permutation;

   --  Validations keep one grid, so a mixed history is assembled from detached
   --  folds of separate completed runs. Every fold keeps its genuine ranking.
   procedure Mixed_Grids is
      Row : constant Space := (Shape => [1, 4, 1, 1], Rank => 2, others => <>);
      Moved : Space := Row;
      Mixed : St.Report;
      procedure Take (Grid : Space; Day_1, Day_2 : Row_Shares) is
      begin
         Set_Day (1, Day_1);
         Set_Day (2, Day_2);
         declare
            R : constant St.Report := Walked (Grid, Policy (1)).Report;
         begin
            for F of R.Rows loop
               Mixed.Rows.Append (F);
            end loop;
         end;
      end Take;
      function At_Position (Index, Axis, Value : Positive) return St.Value_Count is
        (St.Frequency_At (Mixed, Index, Axis, Value));
   begin
      Use_Table;
      --  Equal shape and count, but ordinals 2 and 3 exchange their parameters.
      Moved.Code (2) := 3;
      Moved.Code (3) := 2;
      Take (Row, [1, 9, 2, 3, others => 0], [9, 1, 2, 3, others => 0]);
      Take (Moved, [1, 2, 9, 3, others => 0], [1, 2, 3, 9, others => 0]);
      Take (Row, [1, 2, 9, 3, others => 0], [1, 2, 3, 9, others => 0]);
      Take ((Shape => [2, 2, 1, 1], Rank => 2, others => <>), [1, 9, 2, 3, others => 0], [9, 1, 2, 3, others => 0]);
      pragma Assert (([for F of Mixed.Rows => F.Winner] = O.Extents'[2, 1, 2, 4, 3, 4, 2, 1]) and
                     (for all F of Mixed.Rows => F.Raw = 4), "mixed winners");
      pragma Assert (Mixed.Rows (1).Grid_ID = Mixed.Rows (5).Grid_ID and Mixed.Rows (3).Grid_ID = Mixed.Rows (4).Grid_ID and
                     Mixed.Rows (1).Grid_ID /= Mixed.Rows (3).Grid_ID and Mixed.Rows (7).Grid_ID /= Mixed.Rows (1).Grid_ID and
                     Mixed.Rows (7).Grid_ID /= Mixed.Rows (3).Grid_ID, "mixed grids");
      pragma Assert ((for all Value in 1 .. 4 => At_Position (1, 2, Value).Selections = 4 and
                        At_Position (1, 2, Value).Matches = 1), "selections of other grids");
      pragma Assert (At_Position (4, 2, 2).Selections = 2 and At_Position (4, 2, 2).Matches = 1 and
                     At_Position (4, 2, 3).Matches = 0 and At_Position (8, 1, 1).Selections = 2 and
                     At_Position (8, 1, 1).Matches = 2, "counts of the other grids");
      --  Winners 2 and 3 are interior, 1 and 4 are the ends; one position is both ends once.
      pragma Assert (At_Position (1, 2, 1).Endpoints = 2, "interior and end positions");
      pragma Assert (At_Position (1, 1, 1) = (4, 4, 4), "singleton axis endpoints");
   end Mixed_Grids;

   --  Each session has a break and ends after UTC midnight: seven releases,
   --  bought at opening 23:52 and sold at opening 00:00 of the next date.
   procedure Overnight_Sessions is
      Change : constant array (1 .. 3) of Integer := [4, -3, 2];
      Labels : constant array (1 .. 7) of String (1 .. 8) :=
        ["23:50:00", "23:51:00", "23:52:00", "23:58:00", "23:59:00", "00:00:00", "00:01:00"];
      function Label (D, I : Positive) return Market.Collection.Timestamp is
        (Date (if I < 6 then D else D + 1) & "T" & Labels (I) & "Z");
      procedure Read_Night
        (Series : Market.Storage.Series; First, Last : Market.Collection.Timestamp; Limit : Positive;
         Visit : not null access procedure (Actual : Market.Storage.Series; Item : Market.Bars.Bar))
      is
         Sent : Natural := 0;
      begin
         for D in Change'Range loop
            for I in Labels'Range loop
               if Label (D, I) >= First and then Label (D, I) <= Last and then Sent < Limit then
                  declare
                     X : constant Market.Bars.Price := Market.Bars.Price (10 + (if I < 6 then 0 else Change (D)));
                  begin
                     Visit (Series, Market.Bars.Create ("A", Label (D, I), X, X, X, X, 1.0, Series.Provider,
                                                        Series.Feed, Series.Adjustment));
                     Sent := Sent + 1;
                  end;
               end if;
            end loop;
         end loop;
      end Read_Night;
      Spans : C.Interval_Lists.Vector;
      Input : M.Snapshot;
   begin
      Use_Ownership;
      Mode := Overnight;
      for D in Change'Range loop
         Spans.Append (C.Interval'(Date (D), Label (D, 1), Date (D) & "T23:53:00Z"));
         Spans.Append (C.Interval'(Date (D), Label (D, 4), Date (D + 1) & "T00:02:00Z"));
      end loop;
      M.Admit (Input, (Label (1, 1), Label (1, 1), Label (3, 7), 0, Date (4) & "T00:02:00Z", Market.Replay.Allow_Missing),
               C.Create ("overnight", "UTC", Date (1), Date (3), Spans), [Key], Read_Night'Access);
      declare
         R : constant Walk.Result := Walk.Run_Fixed
           (Input, (Rolling, 1, 21, 1, 1, 1, 0, 0, Reject), Line (2), Source, Config, 250, No_Filter, Goals, Create'Access);
         X : constant Walk_St.Analysis := Walk_St.Describe (R, Policy (1));
         First : St.Fold renames X.Report.Rows (1);
         Last : St.Fold renames X.Report.Rows (2);
      begin
         pragma Assert (First.Window.Bounds.Training_Last = 7 and First.Window.Bounds.Holdout_First = 8 and
                        Last.Window.Bounds.Holdout_Last = 21 and X.Report.Scheduled = 2, "overnight boundaries");
         pragma Assert (First.Winner = 1 and Last.Winner = 2 and X.Report.Changes = 1, "overnight winners");
         pragma Assert (First.Held_Out.Closing_Equity = USD (97) and Last.Held_Out.Closing_Equity = USD (100),
                        "overnight held-out");
      end;
   end Overnight_Sessions;

   --  The position is bought at opening 32 and sold at opening 34. Its mark of
   --  9 at release 32 is an intraday loss only. Without bar 31, release 31 marks
   --  the held position with an older close, and the session endpoint is fresh.
   procedure Metric_Categories is
      Names : constant array (1 .. 13) of Metric_Name :=
        [Final_Equity, Total_Fills, Total_Return, Release_Maximum_Drawdown, Session_Maximum_Drawdown,
         Missing_Openings, Release_Stale_Valuations, CAGR,
         Session_Stale_Endpoints, Sessions_With_Stale, Stale_Held_Observations, Session_Sharpe, Annualized_Sharpe];
   begin
      Use_Table;
      Set_Day (1, [9, 5, others => 0]);
      Set_Day (2, [9, 5, others => 0]);
      Bars (1, 32).Close := 9.0;
      Bars (1, 31).Present := False;
      for Name of Names loop
         declare
            Bound : constant Metric_Value := (case Kind_Of (Name) is
               when Monetary => (Monetary, 0), when Counter => (Counter, 0), when others => (Approximate, 0.0));
            X : constant Walk_St.Analysis := Walked (Line (2), (1, (Name, Maximize), Bound, 0, 0));
            F : St.Fold renames X.Report.Rows (1);
         begin
            pragma Assert (F.Local.Center_Cell.Value = F.Training (Name) and
                           F.Training (Name) = Value_At (F.Ranking, F.Winner, Name), "metric " & Name'Image);
            case Name is
               when Total_Fills => pragma Assert (F.Training (Name).Number = 2 and F.Lead.Number = 0, "fills");
               when Release_Maximum_Drawdown =>
                  pragma Assert (Near (F.Training (Name).Value, 0.009) and Near (F.Lead.Value, 0.004), "release clock");
               when Session_Maximum_Drawdown =>
                  pragma Assert (F.Training (Name).Value = 0.0 and F.Lead.Value = 0.0, "session clock");
               when Missing_Openings => pragma Assert (F.Training (Name).Number = 1, "missing openings");
               when Release_Stale_Valuations => pragma Assert (F.Training (Name).Number = 1, "stale releases");
               when Session_Stale_Endpoints => pragma Assert (F.Training (Name).Number = 0, "fresh session endpoint");
               when Sessions_With_Stale | Stale_Held_Observations =>
                  pragma Assert (F.Training (Name).Number = 1, "stale held observation");
               when CAGR | Session_Sharpe | Annualized_Sharpe => pragma Assert (F.Lead.Kind = Absent and F.Local.Usable = 0 and
                                           not F.Local.Fraction_Meeting.Available, "unavailable metric");
               when others => null;
            end case;
         end;
      end loop;
      begin
         declare
            Bad : constant Walk_St.Analysis := Walked (Line (2), (1, (CAGR, Maximize), (Monetary, 0), 0, 0));
            pragma Unreferenced (Bad);
         begin
            raise Program_Error with "wrong threshold kind accepted";
         end;
      exception
         when Invalid_Configuration => null;
      end;
   end Metric_Categories;

   --  Six training sessions with changing gains and losses. Candidate 2 trades
   --  most, 3 never. Expected values were computed apart from this program with
   --  60 decimal digits from the equity path: each session marks the position
   --  by the close of bar 32. The sale at opening 34 settles before bar 33 is
   --  released at the same instant, so releases 33 and 34 both show the result.
   --  Candidate order is 2, 1, 3 in both folds, so the center 2 has both
   --  neighbors and 1 is the runner-up.
   procedure Available_Metrics is
      Gain : constant array (1 .. 8) of Integer := [6, 2, -5, 1, 3, -2, 4, 1];
      Mark : constant array (1 .. 8) of Integer := [1, -1, -2, 0, 1, 1, -1, 0];
      Held : constant array (1 .. 2, 1 .. 8) of Natural := [[1, 3, 0, 4, 3, 0, 2, 0], [5, 5, 2, 5, 5, 1, 3, 3]];
      type Pair is array (1 .. 2) of Ratio;
      type Row is record
         Name : Metric_Name;
         Winner, Runner : Pair;
         Flat : Boolean;   --  Whether the candidate that never trades has a value, which is zero.
      end record;
      type Table is array (Positive range <>) of Row;
      Expected : constant Table :=
        [(CAGR, [29.6459884299142917212, 7.65201778456704872948], [5.06515876377015543563, 5.99265952168549388113], True),
         (Release_Deviation, [5.88195212637333891441E-3, 4.76402543163291468323E-3],
          [2.30369623780103513854E-3, 2.79690543736247607831E-3], True),
         (Session_Deviation, [1.37647432676578505606E-2, 9.38164022790932783634E-3],
          [3.55986058227823695283E-3, 3.83919323693572351989E-3], True),
         (Release_Sharpe, [0.268711059752617325320, 0.209209261631869431474],
          [0.358545955829353114492, 0.319003224035371358620], False),
         (Session_Sharpe, [0.575573320122020976364, 0.530316256891953345011],
          [1.15992611815385620036, 1.16074162509602101451], False),
         (Annualized_Volatility, [0.217639700666337598140, 0.148336756542273251186],
          [5.62863379632623378348E-2, 6.07029750311568306777E-2], True),
         (Annualized_Sharpe, [9.10061326005405029383, 8.38503625996769696887],
          [18.3400422544188374510, 18.3529365513434375427], False)];
      function Close (X, Y : Ratio) return Boolean is (abs (X - Y) <= 1.0E-14 * Ratio'Max (1.0, abs Y));
   begin
      Use_Table;
      Days := 8;
      Split := (Rolling, 1, 40, 6, 1, 1, 0, 0, Reject);
      for D in 1 .. 8 loop
         Bars (D, 32).Close := Market.Bars.Price (10 + Mark (D));
         Bars (D, 34) := (True, Market.Bars.Price (10 + Gain (D)), Market.Bars.Price (10 + Gain (D)));
         Shares (1, D) := Held (1, D);
         Shares (2, D) := Held (2, D);
      end loop;
      for X of Expected loop
         declare
            Name : constant String := X.Name'Image;
            Best : constant Walk_St.Analysis := Walked (Line (3), (3, (X.Name, Maximize), (Approximate, X.Runner (1)), 1, 0));
         begin
            for I in 1 .. 2 loop
               declare
                  F : St.Fold renames Best.Report.Rows (I);
                  Lead : constant Ratio := X.Winner (I) - X.Runner (I);
                  Low : constant Ratio := (if X.Flat then 0.0 else X.Runner (I));
               begin
                  pragma Assert (F.Winner = 2 and F.Top.Element (2) = 1 and F.Top.Element (3) = 3, "ranking " & Name);
                  pragma Assert (Close (F.Training (X.Name).Value, X.Winner (I)) and Close (F.Runner_Up.Value, X.Runner (I)) and
                                 F.Local.Center_Cell.Value = F.Training (X.Name), "available " & Name);
                  pragma Assert (F.Lead.Kind = Approximate and then
                                   (Close (F.Lead.Value, Lead) and ((F.Lead.Value > 0.0) = (Lead > 0.0))), "lead " & Name);
                  pragma Assert (F.Local.Potential = 2 and F.Local.Eligible = 2 and
                                 F.Local.Available = (if X.Flat then 2 else 1) and F.Local.Usable = F.Local.Available and
                                 Close (F.Local.Minimum.Value, Low) and Close (F.Local.Maximum.Value, X.Runner (I)) and
                                 Close (F.Local.Mean.Value, (Low + X.Runner (I)) / 2.0) and
                                 Close (F.Local.Maximum_Adverse.Value, Ratio'Max (0.0, X.Winner (I) - Low)),
                                 "neighborhood " & Name);
                  pragma Assert ((F.Line.Element.Data (3).Value.Kind /= Absent) = X.Flat, "flat candidate " & Name);
               end;
            end loop;
            --  The first neighbor's own value is an inclusive bound; its machine neighbors are not equal to it.
            declare
               Exact : constant Ratio := Best.Report.Rows (1).Runner_Up.Value;
               function Meeting (Prefer : Direction; Bound : Ratio) return Natural is
                 (Walked (Line (3), (1, (X.Name, Prefer), (Approximate, Bound), 0, 0)).Report.Rows (1).Local.Meeting);
               Zero : constant Natural := Boolean'Pos (X.Flat);
            begin
               pragma Assert (Meeting (Maximize, Exact) = 1 and Meeting (Maximize, Ratio'Succ (Exact)) = 0 and
                              Meeting (Minimize, Exact) = 1 + Zero and Meeting (Minimize, Ratio'Pred (Exact)) = Zero,
                              "inclusive " & Name);
            end;
         end;
      end loop;
   end Available_Metrics;

   procedure Invalid_Policies is
      Zero : Ratio := 0.0;
      pragma Volatile (Zero);
      type Case_List is array (1 .. 6) of St.Policy;
      Wrong : constant Case_List :=
        [(1, Profit, (Kind => Absent), 0, 0), (1, (Total_Fills, Maximize), (Approximate, 1.0), 0, 0),
         Policy (1, 0, 0, 1), Policy (1, 0, 1, 1), Policy (1, 0, 2), Policy (1, 0, 1, 2)];
   begin
      Use_Round_Trip;
      declare
         Input : constant M.Snapshot := Fixture;
         R : constant Walk.Result := Walk.Run_Fixed
           (Input, Split, Line (2), Source, Config, 250, No_Filter, Goals, Create'Access);
         Ranking : constant Selection := Walk_St.Describe (R, Policy (1)).Report.Rows (1).Ranking;
         procedure Refuse (Rules : St.Policy; Name : String) is
         begin
            declare
               X : constant Walk_St.Analysis := Walk_St.Describe (R, Rules);
               pragma Unreferenced (X);
            begin
               raise Program_Error with "policy accepted " & Name;
            end;
         exception
            when Invalid_Configuration => pragma Assert (Name /= "nonfinite");
            when Invalid_Metric => pragma Assert (Name = "nonfinite");
         end Refuse;
      begin
         for I in Wrong'Range loop
            Refuse (Wrong (I), Integer'Image (I));
         end loop;
         Refuse ((1, (Total_Return, Maximize), (Approximate, 1.0 / Zero), 0, 0), "nonfinite");
         begin
            declare
               Bad : constant St.Transition := St.Compare (Pareto (Assessed (Ranking), Goals), Ranking, 1, 4);
               pragma Unreferenced (Bad);
            begin
               raise Program_Error with "frontier compared";
            end;
         exception
            when Invalid_Configuration => null;
         end;
      end;
   end Invalid_Policies;

   procedure Cost_Scenarios is
      function Scenario (Fixed : Integer; Slip : Natural) return SC.Scenario is
        (SC.Create (((USD (Fixed), 0), Slip), "", ""));
   begin
      Use_Ownership;
      declare
         Input : constant M.Snapshot := Fixture;
         E : constant Cost.Experiment := Cost.Run_Fixed
           (Input, Split, Line (2), Source, Config, 250, No_Filter, Goals,
            SC.Create_Set ([Scenario (1, 0), Scenario (0, 0), Scenario (0, 100)], Baseline => 2, Limit => 3),
            Create'Access);
         Before : constant Counts := Monitor.Snapshot;
         Base : Live_St.Analysis;
         procedure Analyze (Run : Live.Result) is
         begin
            Base := Live_St.Describe (Run, Policy (1));
         end Analyze;
         procedure Attach (Run : Live.Result) is
            Whole : constant Live_St.Analysis := Live_St.Describe (Run, Policy (1));
            Part : constant Live_St.Scenario_Evidence := Live_St.Scenario (Base, Run);
            Other : Live_St.Analysis := Base;
            procedure Refuse (Bounds : St.Limits; Name : String) is
            begin
               declare
                  Bad : constant Live_St.Scenario_Evidence := Live_St.Scenario (Base, Run, Bounds);
                  pragma Unreferenced (Bad);
               begin
                  raise Program_Error with "scenario admitted " & Name;
               end;
            exception
               when Market.Validation.Limit_Exceeded => null;
            end Refuse;
         begin
            pragma Assert (Live_St.Scenario (Base, Run, Part.Used).ID = Part.ID, "scenario exact limits");
            Refuse ((Part.Used with delta Folds => 1), "folds");
            Refuse ((Part.Used with delta Cells => 3), "cells");
            pragma Assert (Whole.Report.Evidence_ID = Base.Report.Evidence_ID and Whole.Schedule_ID = Base.Schedule_ID,
                           "scenario training");
            pragma Assert (Part.ID = Whole.Report.ID and Part.ID /= Base.Report.ID and Part.Parent = Live.Identity (Run),
                           "scenario provenance");
            pragma Assert ((for all I in 1 .. 2 => Part.Folds (I) = Whole.Report.Rows (I).Held_Out), "scenario outcomes");
            pragma Assert (Part.Folds (2).Closing_Equity = USD (100) and Part.Folds (2).Cash_Deferrals = 3,
                           "scenario ledger");
            pragma Assert (Part.Used.Candidates = 0 and Part.Used.Folds = 2 and Part.Used.Cells = 4, "scenario charge");
            Other.Schedule_ID := [others => '0'];
            begin
               declare
                  Bad : constant Live_St.Scenario_Evidence := Live_St.Scenario (Other, Run);
                  pragma Unreferenced (Bad);
               begin
                  raise Program_Error with "foreign schedule accepted";
               end;
            exception
               when Live_St.Schedule_Mismatch => null;
            end;
         end Attach;
      begin
         Cost.Visit (E, 2, Analyze'Access);
         pragma Assert (Base.Report.Parent = Ownership_Golden and
                        Base.Report.Rows (2).Held_Out.Closing_Equity = USD (121), "scenario baseline");
         Cost.Visit (E, 1, Attach'Access);
         Cost.Visit (E, 3, Attach'Access);
         pragma Assert (Monitor.Snapshot = Before, "scenarios execute nothing");
      end;
   end Cost_Scenarios;

   --  Funded with $200, both sessions buy ten shares at $10 and only the second
   --  sells them, at $12. $1 plus 25 bps per fill and 100 bps of slippage:
   --    fold 1  buy  10 x 10.10 = 101.00; fee 1.2525; slippage 1.00; cash 97.7475; marked at 11: 207.7475
   --    fold 2  sell 10 x 11.88 = 118.80; fee 1.2970; slippage 1.20; cash 215.2505, all of the equity
   procedure Charged_Costs is
      Free : constant SC.Scenario := SC.Create (((0, 0), 0));
      Paid : constant SC.Scenario := SC.Create (((USD (1), 25), 100));
      function Amount (Text : String) return Money.Amount renames Money.Parse;
   begin
      Use_Ownership;
      Mode := Carry;
      Bars (2, 34).Close := 11.0;
      for I in 30 .. 34 loop
         Bars (3, I) := (True, 12.0, 12.0);
      end loop;
      Config.Starting_Capital := USD (200);
      declare
         Input : constant M.Snapshot := Fixture;
         E : constant Cost.Experiment := Cost.Run_Fixed
           (Input, Split, Line (2), Source, Config, 250, No_Filter, Goals,
            SC.Create_Set ([Free, Paid], Baseline => 1, Limit => 2), Create'Access);
         Base : Live_St.Analysis;
         procedure Analyze (Run : Live.Result) is
         begin
            Base := Live_St.Describe (Run, Policy (1));
         end Analyze;
         procedure Check (One, Two : St.Outcome) is
         begin
            pragma Assert (One.Cash_Deferrals = 0 and Two.Cash_Deferrals = 0, "costs are affordable");
            pragma Assert (One.Commissions = Amount ("1.2525") and Two.Commissions = Amount ("1.2970"), "charged commissions");
            pragma Assert (One.Slippage = USD (1) and Two.Slippage = Amount ("1.2"), "charged slippage");
            pragma Assert (One.Opening_Equity = USD (200) and One.Closing.Cash = Amount ("97.7475") and
                           One.Closing.Basis = Amount ("102.2525") and One.Closing.Market_Value = USD (110) and
                           One.Closing_Equity = Amount ("207.7475") and One.Profit = Amount ("7.7475"), "charged entry");
            pragma Assert (Two.Opening = One.Closing and Two.Opening_Equity = One.Closing_Equity and
                           Two.Incoming (1).Holding.Shares in 10.0 and Two.Incoming (1).Holding.Basis = Amount ("102.2525"),
                           "carried balances");
            pragma Assert (Two.Closing.Cash = Amount ("215.2505") and Two.Closing.Market_Value = 0 and
                           Two.Closing_Equity = Amount ("215.2505") and Two.Profit = Amount ("7.5030") and
                           Two.Closing.Realized = Amount ("15.2505") and Two.Outgoing (1).Holding.Shares in 0.0, "charged exit");
            pragma Assert (Two.Closing.Commissions = Amount ("2.5495") and Two.Closing.Slippage = Amount ("2.2") and
                           Two.Closing.Buy_Notional = USD (101) and Two.Closing.Sell_Notional = Amount ("118.8"),
                           "cumulative costs");
            pragma Assert (Near (Two.Change.Value, 7.5030 / 207.7475), "return after costs");
         end Check;
         procedure Attach (Run : Live.Result) is
            Whole : constant Live_St.Analysis := Live_St.Describe (Run, Policy (1));
            Part : constant Live_St.Scenario_Evidence := Live_St.Scenario (Base, Run);
         begin
            Check (Whole.Report.Rows (1).Held_Out, Whole.Report.Rows (2).Held_Out);
            Check (Part.Folds (1), Part.Folds (2));
            pragma Assert (Part.ID = Whole.Report.ID and Part.Evidence_ID = Base.Report.Evidence_ID, "charged provenance");
         end Attach;
      begin
         Cost.Visit (E, 1, Analyze'Access);
         pragma Assert ([for F of Base.Report.Rows => F.Winner] = O.Extents'[1, 1] and
                        Base.Report.Rows (1).Held_Out.Closing_Equity = USD (210) and
                        Base.Report.Rows (2).Held_Out.Closing_Equity = USD (220) and
                        Base.Report.Rows (2).Held_Out.Closing.Commissions = 0, "free baseline");
         Cost.Visit (E, 2, Attach'Access);
      end;
   end Charged_Costs;

   procedure Admission is
      Rules : constant St.Policy := Policy (3, 2, 2, 1);
      Grid : constant O.Grid := O.Create_Grid ([3, 3]);
      Huge : constant St.Limits := (others => St.Work_Count'Last);
      procedure Refuse (Run : Live.Result; Bounds : St.Limits; Name : String) is
         Before : constant Counts := Monitor.Snapshot;
      begin
         declare
            X : constant Live_St.Analysis := Live_St.Describe (Run, Rules, Bounds);
            pragma Unreferenced (X);
         begin
            raise Program_Error with "admitted " & Name;
         end;
      exception
         when Market.Validation.Limit_Exceeded => pragma Assert (Monitor.Snapshot = Before);
      end Refuse;
   begin
      Use_Table;
      Set_Day (1, [9, 8, 1, 7, 2, 3, 4, 5, 6]);
      Set_Day (2, [6, 8, 1, 7, 2, 9, 3, 4, 5]);
      declare
         Input : constant M.Snapshot := Fixture;
         Run : constant Live.Result := Live.Run_Fixed
           (Input, Split, (Shape => [3, 3, 1, 1], Rank => 2, others => <>), Source, Config, 250, No_Filter, Goals,
            Create'Access);
         Exact : constant St.Limits := Live_St.Describe (Run, Rules).Report.Used;
         Bad : St.Limits;
      begin
         --  Per fold: 3 members, 4 neighbors, a line of 3, a plane of 9, 2 states.
         pragma Assert (Exact = (2, 18, 1, 6, 42), "exact charges");
         pragma Assert (St.Reserve (2, Grid, 1, Rules, Exact) = Exact, "reservation");
         pragma Assert (Live_St.Describe (Run, Rules, Exact).Report.Used = Exact, "exact limits");
         Bad := Exact; Bad.Folds := 1; Refuse (Run, Bad, "folds");
         Bad := Exact; Bad.Candidates := 17; Refuse (Run, Bad, "candidates");
         Bad := Exact; Bad.Transitions := 0; Refuse (Run, Bad, "transitions");
         Bad := Exact; Bad.Queries := 5; Refuse (Run, Bad, "queries");
         Bad := Exact; Bad.Cells := 41; Refuse (Run, Bad, "cells");
         begin
            pragma Assert (St.Reserve (St.Work_Count'Last, Grid, 1, Rules, Huge).Folds = 0);
            raise Program_Error with "overflow admitted";
         exception
            when Market.Validation.Limit_Exceeded => null;
            when Constraint_Error => raise Program_Error with "unchecked overflow";
         end;
      end;
   end Admission;

   procedure Imported_Rankings is
   begin
      Use_Round_Trip;
      declare
         X : constant Walk_St.Analysis := Walked (Line (2), Policy (1));
         function Row (Ordinal : Positive) return Summary is
           (True, X.Winners (1).Candidate.Result.Report, X.Winners (1).Candidate.Result.Performance);
         function Text (Axis : Positive; Index : Natural) return String is (Index'Image);
         Hand : constant Selection := Rank (Evaluate (Import (O.Create_Grid ([2]), (others => <>), Row'Access,
                                                              Text'Access), No_Filter), Goals);
         T : constant St.Transition := St.Compare (Hand, Hand, 1, 4);
      begin
         pragma Assert (T.Status = St.Incompatible and not T.Known and not T.Changed, "unverified import");
         begin
            pragma Assert (St.Compare (Hand, Hand, 1, 3).Rank = 0);
            raise Program_Error with "comparison admitted";
         exception
            when Market.Validation.Limit_Exceeded => null;
         end;
      end;
   end Imported_Rankings;

   --  One generated experiment per input line, for the independent oracle.
   --  Ratios are printed without loss as a 64-bit mantissa and an exponent.
   procedure Generated is
      subtype Wide is Long_Long_Long_Integer;
      function Next return Integer is
         Value : Integer;
      begin
         Ada.Integer_Text_IO.Get (Value);
         return Value;
      end Next;
      function Next_Space return Space is
         Total : Positive := 1;
         Turn : Natural;
      begin
         return Item : Space do
            Item.Rank := Next;
            for Extent of Item.Shape loop
               Extent := Next;
               Total := Total * Extent;
            end loop;
            Item.Names := Next;
            Turn := Next;
            for I in 1 .. Total loop
               Item.Code (I) := (I - 1 + Turn) mod Total + 1;
            end loop;
         end return;
      end Next_Space;
      Metrics : constant array (0 .. 9) of Metric_Name :=
        [Net_Profit, Final_Equity, Total_Fills, Missing_Openings, Release_Stale_Valuations, Session_Stale_Endpoints,
         Total_Return, Release_Maximum_Drawdown, Session_Maximum_Drawdown, CAGR];

      procedure Int (Value : Wide) is
      begin
         Put (" " & Value'Image);
      end Int;
      procedure Flag (Value : Boolean) is
      begin
         Int (Boolean'Pos (Value));
      end Flag;
      procedure Real (Value : Ratio) is
      begin
         Int (Wide (Ratio'Scaling (Ratio'Fraction (Value), 64)));
         Int (Wide (Ratio'Exponent (Value)));
      end Real;
      procedure Maybe (Value : Market.Backtest.Intraday.Performance.Metric) is
      begin
         if Value.Available then
            Real (Value.Value);
         else
            Put (" -");
         end if;
      end Maybe;
      procedure Cell (Value : Metric_Value) is
      begin
         case Value.Kind is
            when Absent => Put (" -");
            when Monetary => Int (Wide (Value.Amount));
            when Counter => Int (Wide (Value.Number));
            when Approximate => Real (Value.Value);
         end case;
      end Cell;

      procedure Move (Tag : String; T : St.Transition) is
      begin
         Put (Tag);
         Int (Wide (St.Availability'Pos (T.Status)));
         Flag (T.Known);
         Flag (T.Changed);
         for N of O.Extents'(T.Axes, T.Manhattan, T.Maximum, T.Shared, T.Left_Top, T.Right_Top, T.Overlap) loop
            Int (Wide (N));
         end loop;
         Maybe (T.Fraction);
         Maybe (T.Jaccard);
         Int (Wide (T.Rank));
         Flag (T.Decision.Executed);
         Flag (T.Decision.Rejected (Net_Profit));
         New_Line;
      end Move;

      procedure Surface (F : St.Fold) is
         L : Local_Statistics renames F.Local;
      begin
         Put ("W" & F.Winner'Image & " " & F.Parameter_ID & " " & F.Configuration_ID & F.Top.Length'Image);
         for Ordinal of F.Top loop
            Int (Wide (Ordinal));
         end loop;
         New_Line;
         Put ("H");
         Int (Wide (F.Held_Out.Opening_Equity));
         Int (Wide (F.Held_Out.Closing_Equity));
         Int (Wide (F.Held_Out.Profit));
         Maybe (F.Held_Out.Change);
         New_Line;
         Put ("L");
         for N of O.Extents'(L.Potential, L.Executed, L.Eligible, L.Available, L.Usable, L.Meeting) loop
            Int (Wide (N));
         end loop;
         Cell (L.Minimum);
         Cell (L.Maximum);
         Maybe (L.Mean);
         case L.Maximum_Adverse.Kind is
            when Absent => Put (" -");
            when Monetary => Int (Wide (L.Maximum_Adverse.Amount));
            when Counter => Int (Wide (L.Maximum_Adverse.Number));
            when Approximate => Real (L.Maximum_Adverse.Value);
         end case;
         Maybe (L.Fraction_Meeting);
         New_Line;
         Put ("D");
         Cell (F.Runner_Up);
         case F.Lead.Kind is
            when Absent => Put (" -");
            when Monetary => Int (Wide (F.Lead.Amount));
            when Counter => Int (Wide (F.Lead.Number));
            when Approximate => Real (F.Lead.Value);
         end case;
         New_Line;
         Put ("S");
         if F.Line.Is_Empty then
            Put (" 0");
         else
            Int (Wide (F.Line.Element.Length));
            for X of F.Line.Element.Data loop
               Int (Wide (X.Ordinal));
            end loop;
         end if;
         if F.Plane.Is_Empty then
            Put (" 0 0");
         else
            Int (Wide (F.Plane.Element.First_Length));
            Int (Wide (F.Plane.Element.Second_Length));
            for X of F.Plane.Element.Data loop
               Int (Wide (X.Ordinal));
            end loop;
         end if;
         New_Line;
      end Surface;

      procedure Emit (R : St.Report) is
      begin
         Put ("R " & R.Parent & " " & R.Evidence_ID & " " & R.ID);
         for N of O.Extents'(R.Scheduled, R.Selected, R.Missing, R.Distinct, R.Mode_Count, R.Adjacent, R.Changes,
                             R.Longest) loop
            Int (Wide (N));
         end loop;
         Maybe (R.Change_Rate);
         Put_Line (R.Used.Folds'Image & R.Used.Candidates'Image & R.Used.Transitions'Image & R.Used.Queries'Image &
                   R.Used.Cells'Image);
         Put ("P");
         for I in 1 .. R.Rows (1).Raw loop
            Put (" " & Parameter_At (R.Rows (1).Ranking, I));
         end loop;
         New_Line;
         for F of R.Rows loop
            Put ("F");
            for N of O.Extents'(F.Ordinal, F.Window.First, F.Window.Bounds.Training_First, F.Window.Bounds.Training_Last,
                                F.Window.Bounds.Replay_First, F.Window.Bounds.Holdout_First,
                                F.Window.Bounds.Holdout_Last, F.Raw, F.Executed, F.Excluded, F.Eligible, F.Tied) loop
               Int (Wide (N));
            end loop;
            Flag (F.Selected);
            Put_Line (" " & F.Grid_ID & " " & F.Selection_ID & " " & F.Training_ID);
            Put ("O");
            for I in 1 .. F.Eligible loop
               Int (Wide (Ordinal_At (F.Ranking, I)));
            end loop;
            New_Line;
            Put ("V");
            for I in 1 .. F.Raw loop
               Cell (Value_At (F.Ranking, I, R.Rules.Target.Name));
            end loop;
            New_Line;
            if F.Selected then
               Surface (F);
            end if;
         end loop;
         for T of R.Edges loop
            Move ("T", T);
         end loop;
         Put ("Q" & R.Frequency.Length'Image);
         for Position in R.Frequency.Iterate loop
            Put (" " & St.Frequencies.Key (Position) & St.Frequencies.Element (Position)'Image);
         end loop;
         New_Line;
      end Emit;

      Continuous : constant Boolean := Next = 1;
      Kind : constant Market.Validation.Windows.Mode := Market.Validation.Windows.Mode'Val (Next);
      Length : constant Positive := Next;
      Training : constant Session_Length := Session_Length (Next);
      Testing : constant Session_Length := Session_Length (Next);
      K : constant Positive := Next;
      Name : constant Metric_Name := Metrics (Next);
      Prefer : constant Direction := Direction'Val (Next);
      Bound : constant Natural := Next;
      Axis : constant Natural := Next;
      Second : constant Natural := Next;
      Filtered : constant Boolean := Next = 1;
      Floor : constant Integer := Next;
      First_Blocked : constant Natural := Next;
      Other_Blocked : constant Natural := Next;
      Rules : St.Policy;
      Filter : Filters := No_Filter;
   begin
      Use_Table;
      Blocked := First_Blocked;
      Days := Length;
      Split := (Kind, 1, 5 * Length, Training, Testing, Testing, 0, 0, Include);
      Rules := (K, (Name, Prefer),
                (case Kind_Of (Name) is
                    when Monetary => (Monetary, Exact_Money (USD (Bound))),
                    when Counter => (Counter, Exact_Count (Bound)),
                    when others => (Approximate, Ratio (Bound) / 1_000.0)), Axis, Second);
      if Filtered then
         Filter := At_Least (Floor);
      end if;
      declare
         Grid : constant Space := Next_Space;
         Variant : constant Space := Next_Space;
         Total : constant Positive := Grid.Shape (1) * Grid.Shape (2) * Grid.Shape (3) * Grid.Shape (4);
      begin
         for D in 1 .. Length loop
            Bars (D, 31).Present := Next = 0;
            Bars (D, 32).Close := 10.0 - Market.Bars.Price (Next);
            Bars (D, 34).Open := 10.0 + Market.Bars.Price (Next);
            Bars (D, 34).Close := Bars (D, 34).Open;
         end loop;
         for I in 1 .. Total loop
            for D in 1 .. Length loop
               Shares (I, D) := Next;
            end loop;
         end loop;
         declare
            R : constant St.Report :=
              (if Continuous then Funded (Grid, Rules, Filter => Filter).Report else Walked (Grid, Rules, Filter).Report);
         begin
            Blocked := Other_Blocked;
            declare
               Other : constant St.Report := Walked (Variant, Policy (K), Filter).Report;
            begin
               Put_Line ("case");
               Emit (R);
               Move ("C", St.Compare (R.Rows (1).Ranking, Other.Rows (Other.Scheduled).Ranking, K, 200));
            end;
         end;
      end;
   exception
      when Live.Selection_Failure =>
         Put_Line ("case");
         Put_Line ("N");
   end Generated;
begin
   if Ada.Command_Line.Argument_Count = 1 then
      while not End_Of_File loop
         Generated;
         Skip_Line;
      end loop;
      return;
   end if;
   Selection_Histories;
   Continuous_Funding;
   Grid_Movement;
   Mixed_Grids;
   Axis_Permutation;
   Overnight_Sessions;
   Metric_Categories;
   Available_Metrics;
   Invalid_Policies;
   Cost_Scenarios;
   Charged_Costs;
   Admission;
   Imported_Rankings;
   Put_Line ("directed minute stability checks passed");
end Test_Minute_Stability;
