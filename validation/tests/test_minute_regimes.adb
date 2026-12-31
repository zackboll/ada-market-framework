--  SPDX-License-Identifier: Apache-2.0
--  Run directly for directed VALIDATION-016 checks, or use the regime
--  oracle's input stream with argument generated. Argument precision reads
--  exact equity paths for the distribution oracle. Fail on any discrepancy.
--  Reuse VALIDATION-014's synthetic VALIDATION-011/013 fixtures and factory
--  monitor. Original validation digests guard the reproduction.
with Market.Validation.Intraday.Regimes.Analysis;
with Market.Validation.Intraday.Holdouts.Continuous.Benchmarks.Attribution;
with Market.Validation.Intraday.Holdouts.Continuous.Attribution;
with Ada.Numerics.Big_Numbers.Big_Integers;
with Ada.Command_Line;
with Ada.Assertions;
with Ada.Integer_Text_IO;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Backtest.Intraday.Benchmarks;
with Market.Backtest.Intraday.Performance.Relative;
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
with Market.Validation.Sensitivity.Scenarios;
with Market.Validation.Windows;
with Market.Validation.Statistics;
procedure Test_Minute_Regimes is
   package G renames Market.Validation.Intraday.Regimes;
   package A renames G.Analysis;
   package Daily renames G.Daily;
   package Big renames Ada.Numerics.Big_Numbers.Big_Integers;
   package Exact is new Big.Signed_Conversions (Market.Backtest.Money.Amount);
   function Q (V : Market.Backtest.Money.Amount) return A.Sum renames Exact.To_Big_Integer;
   use type Big.Big_Integer, Daily.Regime, Daily.Reason;
   package M renames Market.Replay.Intraday;
   package C renames Market.Collection.Intraday;
   package O renames Market.Optimization;
   package P renames Market.Backtest.Intraday.Portfolios;
   package B renames Market.Backtest.Intraday.Benchmarks;
   package R renames Market.Backtest.Intraday.Performance.Relative;
   package Money renames Market.Backtest.Money;
   package S renames Market.Strategies;
   package SC renames Market.Validation.Sensitivity.Scenarios;
   package Stat renames Market.Validation.Statistics;
   package Perf renames Market.Validation.Statistics.Performance;
   use Market.Validation.Windows, O.Intraday_Analysis;
   use type Market.Replay.Phase, Money.Amount, Perf.Ratio, S.Quantity, P.Configuration, Market.Bars.Price;

   function USD (Cents : Integer) return Money.Amount is (Money.Amount (Cents) * (Money.Scale / 100));

   --  Everything an attribution must never cause.
   type Event is (Factories, Starts, Finishes, Built, Reads);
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

   --  Fixture switches. The main task writes them strictly between runs.
   --  Default: VALIDATION-011 Case A. Account_Mode: its Case B.
   --  Overnight: Case A prices on split sessions that cross midnight UTC.
   --  Generated: prices and targets from the tables below.
   Account_Mode, Sizing, Inert, Overnight, Generated_Mode : Boolean := False;
   type Variation is (Baseline, Last_Gap, Later_Gap, Empty_Day);
   Change : Variation := Baseline;
   Width_Mode : Positive := 1;

   subtype Minute is Integer range 30 .. 37;
   type Price_Table is array (1 .. 8, 1 .. 3, Minute) of Natural;
   type Target_Table is array (1 .. 8, 1 .. 2, Minute) of Integer;
   Gen_Prices : Price_Table := [others => [others => [others => 0]]];
   Gen_Targets : Target_Table := [others => [others => [others => -1]]];
   Gen_Length : array (1 .. 8) of Positive := [others => 5];
   Gen_Days : Positive := 6;
   Gen_Lag, Gen_Threshold : Natural := 0;
   --  Exact closes in 1e-8 USD quanta for A and B: element zero is every
   --  price before a session's last minute, element D the last close of day D.
   Exact_Mode : Boolean := False;
   type Path is array (0 .. 8) of Long_Long_Integer range 1 .. 10 ** 18 - 1;
   Exact_Prices : array (1 .. 2) of Path := [others => [others => 1]];

   function Date (D : Positive) return String is
     (if D < 10 then "2024-01-0" & D'Image (2 .. 2) else "2024-01-" & D'Image (2 .. 3));
   function Stamp (D, I : Positive) return Market.Collection.Timestamp is
     (Date (D) & "T14:" & I'Image (2 .. 3) & ":00Z");
   --  Six evaluations of one overnight trading day: 14:30, 14:31, then 23:58
   --  through 00:01 on the next UTC date.
   function Night (D : Positive; K : Positive) return Market.Collection.Timestamp is
     (case K is when 1 => Stamp (D, 30), when 2 => Stamp (D, 31), when 3 => Date (D) & "T23:58:00Z",
                when 4 => Date (D) & "T23:59:00Z", when 5 => Date (D + 1) & "T00:00:00Z",
                when 6 => Date (D + 1) & "T00:01:00Z", when others => Date (D + 1) & "T00:02:00Z");
   function Key (Name : String) return Market.Storage.Series is
     (Market.Bars.Synthetic, To_Unbounded_String (Name), Market.Bars.Synthetic_Feed,
      Market.Bars.Raw, To_Unbounded_String ("1Min"), To_Unbounded_String ("USD"),
      To_Unbounded_String (Date (1)));
   A_Only : constant Market.Replay.Series_List := [Key ("A")];

   function Generated_Price (Value : Positive) return Market.Bars.Price is
     (Market.Bars.Price (Value) / 1_000_000);

   procedure Read
     (Series : Market.Storage.Series; First, Last : Market.Collection.Timestamp; Limit : Positive;
      Visit : not null access procedure (Actual : Market.Storage.Series; Item : Market.Bars.Bar))
   is
      Sent : Natural := 0;
      Symbol : constant String := To_String (Series.Symbol);
      procedure Send (Label : Market.Collection.Timestamp; Open, Close : Market.Bars.Price) is
      begin
         if Label >= First and Label <= Last and Sent < Limit then
            Visit (Series, Market.Bars.Create (Symbol, Label, Open, Market.Bars.Price'Max (Open, Close),
                   Market.Bars.Price'Min (Open, Close), Close, 1.0, Series.Provider, Series.Feed, Series.Adjustment));
            Sent := Sent + 1;
         end if;
      end Send;
      D : constant Positive := Positive'Value (First (9 .. 10));
      type Prices is array (30 .. 34) of Market.Bars.Price;
      Opens, Closes : Prices := [others => 10.0];
   begin
      Monitor.Add (Reads);
      if Overnight then
         for Day in 1 .. 3 loop
            for K in 1 .. 6 loop
               Send (Night (Day, K), (if Day = 3 then 11.0 else 10.0),
                     (if K < 6 then (if Day = 3 then 11.0 else 10.0) elsif Day = 3 then 12.10 else 11.0));
            end loop;
         end loop;
         return;
      elsif Exact_Mode then
         for I in 30 .. 34 loop
            declare
               Value : constant Market.Bars.Price := Market.Bars.Price'Fixed_Value
                 (Exact_Prices (if Symbol = "A" then 1 else 2) (if I = 34 then D else 0));
            begin
               Send (Stamp (D, I), Value, Value);
            end;
         end loop;
         return;
      elsif Generated_Mode then
         for I in 30 .. 29 + Gen_Length (D) loop
            declare
               Value : constant Natural :=
                 Gen_Prices (D, (if Symbol = "A" then 1 elsif Symbol = "B" then 2 else 3), I);
            begin
               if Value > 0 then
                  Send (Stamp (D, I), Generated_Price (Value), Generated_Price (Value));
               end if;
            end;
         end loop;
         return;
      elsif Symbol = "P" then
         --  VALIDATION-013 Case C: closes $10; openings 3 .. 5 at $11, 6 at $9.
         for I in Opens'Range loop
            Send (Stamp (D, I), (if D = 2 and I >= 32 then 11.0 elsif D = 3 and I = 30 then 9.0 else 10.0), 10.0);
         end loop;
         return;
      elsif not Account_Mode then
         if D = 3 then
            Opens := [others => 11.0];
            Closes := [11.0, 11.0, 11.0, 11.0, 12.10];
         else
            Closes (34) := 11.0;
         end if;
      elsif Symbol = "B" then
         Opens := [others => (if D = 3 then 5.0 else 100.0)];
         Closes := Opens;
      elsif D = 2 then
         Closes := [10.0, 10.0, 20.0, 18.0, 18.0];
      elsif D = 3 then
         Opens := [1.0, 12.0, 12.0, 12.0, 9.0];
         Closes := [1.0, 12.0, 12.0, 8.0, 9.0];
      end if;
      for I in Opens'Range loop
         if not (D = 3 and Symbol = "A" and
                 ((Change = Last_Gap and I = 34) or (Change = Later_Gap and I = 32) or Change = Empty_Day or
                  (Account_Mode and I = 30)))
         then
            Send (Stamp (D, I), Opens (I), Closes (I));
         end if;
      end loop;
   end Read;

   --  Evaluation starts on Evaluation_Day after Warm_Days earlier days.
   function Admitted
     (Keys : Market.Replay.Series_List; Evaluation_Day : Positive := 1; Warm_Days : Natural := 0;
      Lag : Natural := 0; Through : Natural := 0) return M.Snapshot
   is
      Spans : C.Interval_Lists.Vector;
      Days : constant Positive := (if Through > 0 then Through elsif Generated_Mode then Gen_Days else 3);
      Start : constant Positive := Evaluation_Day - Warm_Days;
   begin
      for D in 1 .. Days loop
         if Overnight then
            Spans.Append (C.Interval'(Date (D), Night (D, 1), Stamp (D, 32)));
            Spans.Append (C.Interval'(Date (D), Night (D, 3), Night (D, 7)));
         else
            Spans.Append (C.Interval'(Date (D), Stamp (D, 30),
                                      Stamp (D, (if Generated_Mode then 30 + Gen_Length (D) else 35))));
         end if;
      end loop;
      return Input : M.Snapshot do
         M.Admit (Input, (Stamp (Start, 30), Stamp (Evaluation_Day, 30),
                          (if Overnight then Night (Days, 6)
                           else Stamp (Days, (if Generated_Mode then 29 + Gen_Length (Days) else 34))),
                          Lag, (if Overnight then Night (Days, 7)
                                elsif Lag > 900 then Stamp (Days + 2, 55) else Stamp (Days, (if Generated_Mode or Lag > 0 then 55 else 35))),
                          Market.Replay.Allow_Missing),
                  C.Create ("continuous", "UTC", Date (1), Date (Days), Spans), Keys, Read'Access);
      end return;
   end Admitted;

   function Fixture return M.Snapshot is
     (Admitted ((if Account_Mode or (Generated_Mode and Width_Mode = 2) then [Key ("B"), Key ("A")] else A_Only),
                Lag => (if Generated_Mode then Gen_Lag else 0)));
   function Passive_Fixture
     (Keys : Market.Replay.Series_List; Evaluation_Day : Positive := 2; Warm_Days : Natural := 0;
      Lag : Natural := 0; Through : Natural := 0) return M.Snapshot renames Admitted;

   function Shape (Size : Natural) return O.Extents is ([Size]);
   function Field (Size : Natural; Axis : Positive; Index : Natural) return String is
     (if Index = 0 then "rule" else Index'Image);
   function Build (Size : Natural; Indices : O.Coordinates) return Positive is
   begin
      Monitor.Add (Built);
      return Indices (1);
   end Build;
   function Encode (Item : Positive) return String is (Item'Image);
   function Admit (Item : Positive; Settings : P.Configuration) return Boolean is (True);
   package Sweep is new O.Intraday_Sweeps (Positive, Natural, Shape, Field, Build, Encode, Admit);
   package Validation is new Market.Validation.Intraday.Holdouts (Sweep);
   package Live is new Validation.Continuous;
   package Cost is new Live.Sensitivity;
   package Bench is new Live.Benchmarks;
   package Solo is new Live.Attribution;
   package Pair is new Bench.Attribution;
   function Target (Clock : M.Release; Slot : Positive) return Integer is
     (Gen_Targets (Positive'Value (Clock.Day (9 .. 10)), Slot, Natural'Value (Clock.Label (15 .. 16))));

   type Rule is limited new S.Intraday.Strategy with record
      Active : Boolean;
   end record;
   overriding procedure On_Release
     (Self : in out Rule; Batch : M.Batch; Decisions : in out S.Intraday.Decision_Set);
   overriding procedure Start (Self : in out Rule);
   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome);
   overriding procedure Start (Self : in out Rule) is
   begin
      Monitor.Add (Starts);
   end Start;
   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome) is
   begin
      Monitor.Add (Finishes);
   end Finish;
   overriding procedure On_Release
     (Self : in out Rule; Batch : M.Batch; Decisions : in out S.Intraday.Decision_Set)
   is
      Clock : constant M.Release := M.Information (Batch);
      At_Minute : constant Natural := Natural'Value (Clock.Label (15 .. 16));
   begin
      if not Self.Active or Clock.Stage /= Market.Replay.Evaluation then
         return;
      elsif Generated_Mode then
         for Slot in 1 .. M.Series_Count (Batch) loop
            if Target (Clock, Slot) >= 0 and M.Available (Batch, Slot) then
               S.Intraday.Set_Target (Decisions, Slot, M.Key_At (Batch, Slot), S.Quantity (Target (Clock, Slot)));
            end if;
         end loop;
      elsif At_Minute in 30 | 34 and M.Available (Batch, 1) then
         S.Intraday.Set_Target (Decisions, 1, M.Key_At (Batch, 1), (if At_Minute = 30 then 10.0 else 0.0));
      end if;
   end On_Release;
   function Create (Item : Positive; Finance : P.Configuration) return S.Intraday.Strategy'Class is
   begin
      Monitor.Add (Factories);
      return X : Rule do
         X.Active := Item = 1 and not Inert;
      end return;
   end Create;

   --  Buy a fractional or whole quantity of A once, on the first evaluation.
   type Holder is limited new S.Intraday.Strategy with record
      Shares : S.Target_Quantity;
   end record;
   overriding procedure Start (Self : in out Holder) is null;
   overriding procedure Finish (Self : in out Holder; Outcome : S.Run_Outcome) is null;
   overriding procedure On_Release (Self : in out Holder; Batch : M.Batch; Decisions : in out S.Intraday.Decision_Set);
   overriding procedure On_Release (Self : in out Holder; Batch : M.Batch; Decisions : in out S.Intraday.Decision_Set) is
   begin
      if M.Information (Batch).Label = Stamp (1, 30) then
         S.Intraday.Set_Target (Decisions, 1, M.Key_At (Batch, 1), Self.Shares);
      end if;
   end On_Release;

   --  VALIDATION-011 Case B planner; Sizing selects the VALIDATION-012 Case C
   --  variant. Generated targets are halved while cash is below a threshold.
   type Planner is new P.Account_Strategy with record
      Active : Boolean := True;
   end record;
   overriding procedure Start (Self : in out Planner);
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
     (Self : in out Planner; Batch : M.Batch; Account : P.Account_Snapshot; Decisions : in out S.Intraday.Decision_Set)
   is
      T : constant M.Release := M.Information (Batch);
      Cash : constant Money.Amount := P.Balances_Of (Account).Cash;
      procedure Request (Slot : Positive; Shares : S.Target_Quantity) is
      begin
         S.Intraday.Set_Target (Decisions, Slot, M.Key_At (Batch, Slot), Shares);
      end Request;
   begin
      if T.Stage = Market.Replay.Warm_Up then
         return;
      elsif Generated_Mode then
         if Self.Active then
            for Slot in 1 .. M.Series_Count (Batch) loop
               declare
                  Want : constant Integer := Target (T, Slot);
               begin
                  if Want >= 0 and M.Available (Batch, Slot) then
                     Request (Slot, S.Quantity (if Cash < USD (Gen_Threshold) and Want > 0 then Want / 2 else Want));
                  end if;
               end;
            end loop;
         end if;
      elsif T.Label = Stamp (2, 30) then
         Request (1, 4.0);
      elsif T.Label = Stamp (2, 32) then
         Request (2, 1.0);
      elsif T.Label = Stamp (2, 34) then
         Request (1, 0.0);
      elsif T.Label = Stamp (3, 31) then
         Request (1, (if Sizing and then Cash >= USD (6000) then 3.0 else 2.0));
      end if;
   end On_Account_Release;
   function Account_Factory (Item : Positive; Finance : P.Configuration) return P.Account_Strategy'Class is
   begin
      Monitor.Add (Factories);
      return Self : Planner do
         Self.Active := Item = 1;
      end return;
   end Account_Factory;

   Source : constant Sweep.Provenance :=
     (To_Unbounded_String ("ownership"), To_Unbounded_String ("1"), To_Unbounded_String ("all"));
   Sizing_Source : constant Sweep.Provenance :=
     (To_Unbounded_String ("cash-sized-ownership"), To_Unbounded_String ("1"), To_Unbounded_String ("all"));
   Config : constant P.Configuration :=
     (100 * Money.Scale, 10.0, (0, 0), 0, P.Cash_Constrained_Next_Eligible_Minute_Open);
   Costly : constant P.Configuration := (Config with delta Commission => (USD (100), 0), Slippage => 100);
   Goals : constant Objectives (1 .. 1) := [(Final_Equity, Maximize)];
   Rules : constant Filters := [others => <>];
   Case_A_Split : constant Configuration := (Rolling, 1, 15, 1, 1, 1, 0, 0, Reject);
   Split : Configuration := Case_A_Split;
   V11_Rolling : constant String := "8d8ed29635093b4a0d31a22b57d2b8bb1dc5c7b265e7b431bfe0f9552239f38f";
   V11_Account : constant String := "28a4e58c5010e12f6ac30cd10087a6c1ee5c73e101d6bb98b17c528c2a6f5a67";

   function Shares (Count : S.Target_Quantity; Name : String := "A") return B.Definition is
     ((B.Fixed_Shares, Key (Name), Count));
   Cash_Choice : constant B.Definition := (Mode => B.Cash);
   function Run_Fixed (Terms : P.Configuration := Config) return Live.Result is
     (Live.Run_Fixed (Fixture, Split, 2, Source, Terms, 250, Rules, Goals, Create'Access));

   function Near (X : Perf.Metric; Y : Perf.Ratio) return Boolean is
     (X.Available and then abs (X.Value - Y) <= 1.0E-14 * Perf.Ratio'Max (1.0, abs Y));

   --  Lossless: "NA", or a 64-bit integer mantissa, "p" and a signed binary
   --  exponent. Decimal digits would print the neighbor below 1.0 as 1.0.
   function Text_Of (V : Perf.Metric) return String is
   begin
      if not V.Available then
         return "NA";
      elsif not V.Value'Valid then
         return V.Value'Image;
      end if;
      declare
         E : constant Integer := (if V.Value = 0.0 then 0 else Perf.Ratio'Exponent (V.Value) - 64);
         N : constant Long_Long_Long_Integer := Long_Long_Long_Integer (Perf.Ratio'Scaling (V.Value, -E));
         Mantissa : constant String := N'Image;
         Power : constant String := Integer'Image (abs E);
      begin
         pragma Assert (Perf.Ratio'Scaling (Perf.Ratio (N), E) = V.Value, "lossless image");
         return (if N < 0 then Mantissa else Mantissa (2 .. Mantissa'Last)) & (if E < 0 then "p-" else "p+") &
           Power (2 .. Power'Last);
      end;
   end Text_Of;
   function Policy (Fixed, Rate, Slip : Natural) return SC.Scenario is (SC.Create (((USD (Fixed), Rate), Slip)));
   procedure Flat_Market is
   begin
      Generated_Mode := True;
      Gen_Days := 3;
      Gen_Length := [others => 5];
      Gen_Lag := 0;
      Width_Mode := 1;
      Gen_Targets := [others => [others => [others => -1]]];
      Gen_Prices := [others => [others => [others => 10_000_000]]];
   end Flat_Market;

   Bounds : constant G.Budget := (100, 10, 10, 10, 49);
   Cap : constant A.Limits := (100, 10, 7, 10);
   Standard_Rules : constant Daily.Policy := (1, 1250, 2, 1250, 1);

   --  Add one complete day of explicit history before the V11 fixture.
   --  Three identical prior closes first become available on Jan 3.
   function Reference (Interior_Gap : Boolean := False) return G.Timeline is
      Spans : C.Interval_Lists.Vector;
      Input : aliased M.Snapshot;
      procedure Constant_Bars
        (Series : Market.Storage.Series; First, Last : Market.Collection.Timestamp; Limit : Positive;
         Visit : not null access procedure (Actual : Market.Storage.Series; Item : Market.Bars.Bar)) is
      begin
         Visit (Series, Market.Bars.Create ("R", First, 64.0, 64.0, 64.0, 64.0, 1.0, Series.Provider,
                Series.Feed, Series.Adjustment));
         if First < Last then
            declare
               T : constant Market.Collection.Timestamp := First (1 .. 14) & "34:00Z";
            begin
               if T > First and T <= Last then
                  Visit (Series, Market.Bars.Create ("R", T, 64.0, 64.0, 64.0, 64.0, 1.0,
                         Series.Provider, Series.Feed, Series.Adjustment));
               end if;
            end;
         end if;
      end Constant_Bars;
   begin
      Spans.Append (C.Interval'("2023-12-31", "2023-12-31T14:30:00Z", "2023-12-31T14:35:00Z"));
      for D in 1 .. 3 loop
         if D = 2 and Interior_Gap then
            Spans.Append (C.Interval'(Date (D), Stamp (D, 30), Stamp (D, 32)));
            Spans.Append (C.Interval'(Date (D), Stamp (D, 33), Stamp (D, 35)));
         else
            Spans.Append (C.Interval'(Date (D), Stamp (D, 30), Stamp (D, 35)));
         end if;
      end loop;
      M.Admit (Input, ("2023-12-31T14:30:00Z", Stamp (2, 30), Stamp (3, 34), 0, Stamp (3, 35),
                       Market.Replay.Allow_Missing), C.Create ("ref", "UTC", "2023-12-31", Date (3), Spans),
               [Key ("R")], Constant_Bars'Access);
      return G.Classify (Input'Access, 1, 11, M.Totals (Input).Releases, G.Last_Represented, Standard_Rules, Bounds);
   end Reference;

   procedure Financial is
      T : constant G.Timeline := Reference;
      U : constant Daily.Regime := Daily.Unknown;
      L : constant Daily.Regime := Daily.Sideways_Low;
      function Owned return A.Report is
         Run : constant Live.Result := Run_Fixed;
         Input : aliased constant M.Snapshot := Passive_Fixture (A_Only);
         Y : constant Bench.Comparison := Bench.Compare (Run, Input'Access, Shares (5.0), Config, 250);
         Starts : constant Long_Long_Integer := B.Portfolio_Starts;
         Before : constant Counts := Monitor.Snapshot;
         X : constant A.Report := Solo.Attribute (Run, T, Cap);
      begin
         pragma Assert (X.Evidence.Origin = V11_Rolling, "V11 identity");
         pragma Assert (X.Scheduled = 2 and X.By_Label (U).Scheduled = 1, "unknown attribution");
         pragma Assert (X.By_Label (U).Profit = Q (USD (1000)) and X.By_Label (L).Profit = Q (USD (1100))
                        and X.Net = Q (USD (2100)), "fold funding");
         pragma Assert (Near (X.By_Label (L).Returns.Mean, 0.1) and Near (X.By_Label (U).Returns.Mean, 0.1),
                        "funded returns");
         begin
            declare
               Bad : constant A.Report := Solo.Attribute (Run, Reference (True), Cap);
            begin
               raise Program_Error with Bad.ID;
            end;
         exception
            when A.Misaligned => null;
         end;
         return Z : constant A.Report := Pair.Attribute (Y, T, Cap) do
            pragma Assert (Z.Parent = Bench.Financial_ID (Y) and Z.Evidence.Origin = Bench.Identity (Y), "pair origin");
            pragma Assert (Monitor.Snapshot = Before and Starts = B.Portfolio_Starts, "no rerun");
         end return;
      end Owned;
      Z : constant A.Report := Owned;
   begin
      pragma Assert (Z.By_Label (U).Profit = Q (USD (1000)) and Z.By_Label (L).Profit = Q (USD (1100)),
                     "paired strategy");
      pragma Assert (Z.Passive = Q (USD (1050)) and Z.By_Label (U).Excess = Q (USD (500)) and
                     Z.By_Label (L).Excess = Q (USD (550)), "paired excess");
      pragma Assert (Near (Z.By_Label (U).Active.Mean, 0.05) and Near (Z.By_Label (L).Active.Mean, 1.0 / 21.0)
                     and Z.Periods (2).Benchmark.Before = USD (10500), "active returns");
      Account_Mode := True;
      declare
         Input : constant M.Snapshot := Fixture;
         Run : constant Live.Result := Live.Run_Account (Input, Split, 1, Source, Costly, 250, Rules, Goals,
                                                        Account_Factory'Access);
         X : constant A.Report := Solo.Attribute (Run, T, Cap);
         E : constant Cost.Experiment := Cost.Run_Account
           (Input, Split, 2, Sizing_Source, Config, 250, Rules, Goals,
            SC.Create_Set ([Policy (0, 0, 0), Policy (100, 0, 100)], 2, 2), Account_Factory'Access);
         Passive : aliased constant M.Snapshot := Passive_Fixture (A_Only);
         procedure Check (Item : Live.Result) is
            Y : constant Bench.Comparison := Bench.Compare (Item, Passive'Access, Shares (4.0), Costly, 250);
            Before : constant Counts := Monitor.Snapshot;
            ID : constant Stat.Digest := Cost.At_Ordinal (E, 2).ID;
            Single : constant A.Report := Solo.Attribute (Item, T, Cap, ID);
            Both : constant A.Report := Pair.Attribute (Y, T, Cap, ID);
         begin
            pragma Assert (Single.ID /= Solo.Attribute (Item, T, Cap).ID and Both.ID /= Pair.Attribute (Y, T, Cap).ID
                           and Single.Scenario = ID and Both.Scenario = ID, "scenario digest");
            pragma Assert (Single.Net = X.Net and Both.Net = X.Net and Both.Passive = Q (USD (-540))
                           and Single.Evidence.Origin = Cost.At_Ordinal (E, 2).Validation_ID
                           and Both.Evidence.Origin = Bench.Identity (Y) and Monitor.Snapshot = Before, "scenario");
         end Check;
      begin
         pragma Assert (X.Evidence.Origin = V11_Account and X.Net = Q (USD (-64)) and
                        X.By_Label (U).Profit = Q (USD (3060)) and X.By_Label (L).Profit = Q (USD (-3124)), "cost net");
         pragma Assert (X.Periods (1).Commissions = Q (USD (100)) and X.Periods (2).Commissions = Q (USD (100))
                        and X.Periods (1).Slippage = Q (USD (40)) and X.Periods (2).Slippage = Q (USD (24)), "costs");
         pragma Assert (X.Maximum = 1 and not X.Drawdowns (1).Recovered and X.Drawdowns (1).Loss = USD (3124)
                        and X.Drawdowns (1).Peak.Label = U and X.Drawdowns (1).Trough.Label = L and
                        abs (X.Drawdowns (1).Magnitude - 31.24 / 130.60) < 1.0E-14 and
                        Live.Describe (Run).Performance.Releases.Maximum_Drawdown.Loss = USD (4124), "session depth");
         Cost.Visit (E, 2, Check'Access);
         begin
            declare
               Bad : constant A.Report := Solo.Attribute (Run, T, (Cap with delta Episodes => 0));
            begin
               raise Program_Error with Bad.ID;
            end;
         exception
            when Market.Validation.Limit_Exceeded => null;
         end;
      end;
      Account_Mode := False;
   end Financial;

   procedure Standalone is
      type Budgets is array (Positive range <>) of A.Limits;
      type Prices is array (2 .. 8) of Positive;
      Path : constant Prices := [11, 11, 9, 9, 11, 10, 9];
   begin
      Flat_Market;
      Gen_Days := 8;
      for D in Path'Range loop
         Gen_Prices (D, 1, 34) := Path (D) * 1_000_000;
      end loop;
      Gen_Targets (2, 1, 30) := 1;
      Gen_Prices (7, 1, 34) := 0;
      Gen_Prices (7, 2, 34) := 0;
      declare
         Input : aliased constant M.Snapshot := Admitted ([Key ("B"), Key ("A")], 2, 1);
         Self : Rule;
         T : constant G.Timeline := G.Classify (Input'Access, 1, 6, 40, G.Last_Represented, Standard_Rules, Bounds);
      begin
         Self.Active := True;
         declare
            Ledger : constant P.Result := P.Run (Input'Access, Self, Config);
            X : constant A.Report := A.Attribute (Ledger, T, Cap, 250);
            Y : constant B.Result := B.Compare (Ledger, Input'Access, Shares (1.0), Config, 250, 250,
                                                (40, 80, (35, 7, 42)));
            Z : constant A.Report := A.Attribute (Y, T, Cap);
            L : constant Daily.Regime := G.Row (T, 6).Label;
         begin
            pragma Assert (X.Scheduled = 7 and X.Periods (1).Strategy.Before = USD (10000)
                           and X.Periods (1).Session.First_Evaluation = 1, "warmup excluded");
            pragma Assert (X.Maximum = 1 and X.Drawdowns.Last_Index = 2 and X.Drawdowns (1).Peak.Ordinal = 1
                           and X.Drawdowns (1).Trough.Ordinal = 3 and X.Drawdowns (1).Recovery.Ordinal = 5
                           and not X.Drawdowns (2).Recovered, "drawdown ties");
            pragma Assert (X.By_Label (L).Stale = 1 and X.Flat.Strategy (L) = 1 and Z.By_Label (L).Benchmark_Stale = 1
                           and Z.Flat.Benchmark (L) = 1, "stale endpoints");
            pragma Assert ((for all V of Z.By_Label => V.Active.Flat = V.Scheduled), "exact ties");
            for Limit of Budgets'[(39, 7, 7, 2), (40, 6, 7, 2), (40, 7, 6, 2), (40, 7, 7, 1)] loop
               begin
                  pragma Assert (A.Attribute (Ledger, T, Limit, 250).Scheduled = 0, "financial admission");
               exception
                  when Market.Validation.Limit_Exceeded => null;
               end;
            end loop;
         end;
      end;
   end Standalone;

   --  Hold Shares of A against the same passive quantity of B, bought with
   --  the entire funding on the first day at element zero. Session equity is
   --  then the rounded notional of each path element. No day has the eight
   --  prior closes the policy needs, so every session is Unknown.
   procedure Hold
     (A_Path, B_Path : Path; Days : Positive; Shares : S.Target_Quantity;
      Visit : not null access procedure (Single, Both : A.Report; Whole : R.Comparison))
   is
   begin
      Flat_Market;
      Gen_Days := Days;
      Exact_Mode := True;
      Exact_Prices := [A_Path, B_Path];
      declare
         Releases : constant Positive := 5 * Days;
         Input : aliased constant M.Snapshot := Admitted ([Key ("B"), Key ("A")]);
         Self : Holder := (S.Intraday.Strategy with Shares => Shares);
         T : constant G.Timeline := G.Classify (Input'Access, 1, 1, Releases, G.Last_Represented, (8, 1250, 8, 1250, 1), Bounds);
         Terms : constant P.Configuration :=
           (Config with delta Ceiling => Shares, Starting_Capital =>
              Money.Notional (Market.Bars.Price'Fixed_Value (A_Path (0)), Shares));
         Ledger : constant P.Result := P.Run (Input'Access, Self, Terms);
         Y : constant B.Result := B.Compare (Ledger, Input'Access, (B.Fixed_Shares, Key ("B"), Shares), Terms, 250, 250,
                                             (Releases, 2 * Releases, (Releases, Days, Releases + Days)));
      begin
         Visit (A.Attribute (Ledger, T, Cap, 250), A.Attribute (Y, T, Cap), B.Summary_Of (Y));
      end;
      Exact_Mode := False;
   end Hold;

   --  Returns that a floating recurrence cannot accumulate. Expected values
   --  are exact fractions; no absolute tolerance hides a lost quantity.
   procedure Exact_Returns is
      X : constant := 127 * 2 ** 52;
      Y : constant := 2 ** 59;
      Unit : constant S.Target_Quantity := 1.0;
      type Samples is array (Positive range <>) of A.Distribution;
      procedure Require (Condition : Boolean; Reason : String) is
      begin
         if not Condition then
            raise Ada.Assertions.Assertion_Error with Reason;
         end if;
      end Require;
      function Close (Item : Perf.Metric; Exact : Perf.Ratio) return Boolean is
        (Item.Available and then abs (Item.Value - Exact) <= 1.0E-17 * abs Exact);
      procedure Cancelled (Single, Both : A.Report; Whole : R.Comparison) is
         V : A.Distribution renames Both.By_Label (Daily.Unknown).Active;
      begin
         Require (V.Defined = 3 and V.Positive_Count = 2 and V.Negative_Count = 1, "active signs");
         Require (Close (V.Mean, 1.0 / 381.0), "cancelled mean");
         Require (Close (Whole.Sessions.Mean, V.Mean.Value), "engine active mean");
      end Cancelled;
      procedure Nearly_Equal (Single, Both : A.Report; Whole : R.Comparison) is
         --  1 / 37396512239913013824 / sqrt (2), from an 80-digit calculation.
         Deviation : constant Perf.Ratio := 1.89083617383938232867E-20;
      begin
         for V of Samples'[Single.By_Label (Daily.Unknown).Returns, Both.By_Label (Daily.Unknown).Strategy_Paired,
                                       Both.By_Label (Daily.Unknown).Active] loop
            Require (V.Dispersion.Value > 0.0, "lost dispersion");
            Require (Close (V.Dispersion, Deviation), "sample deviation");
            Require (V.Worst.Value <= V.Mean.Value and V.Mean.Value <= V.Best.Value, "mean order");
         end loop;
         Require (Close (Whole.Sessions.Tracking_Error, Deviation), "engine deviation");
      end Nearly_Equal;
      --  1/3 + 1/6 - 1/2 truncates to a nonzero decimal residue.
      procedure Balanced (Single, Both : A.Report; Whole : R.Comparison) is
         V : A.Distribution renames Single.By_Label (Daily.Unknown).Returns;
         Same : A.Distribution renames Both.By_Label (Daily.Unknown).Benchmark_Paired;
         use type Perf.Metric;
      begin
         Require (V.Mean.Value = 0.0 and V.Dispersion.Value > 0.0, "zero mean");
         Require (Same.Dispersion.Value = 0.0, "constant returns");
         Require (Same.Worst.Value = Same.Best.Value and Same.Mean = Same.Best, "constant mean");
      end Balanced;
   begin
      Hold ([1, X, Y, Y, others => 1], [1, 1, 1, X, others => 1], 3, Unit, Cancelled'Access);
      Hold ([4_807_526_976, 7_778_742_049, 12_586_269_025, others => 1], [others => 4_807_526_976], 2, Unit, Nearly_Equal'Access);
      Hold ([18, 24, 28, 14, others => 1], [18, 180, 1_800, 18_000, others => 1], 3, Unit, Balanced'Access);
   end Exact_Returns;

   procedure Directed is
      type G_Budgets is array (Positive range <>) of G.Budget;
      use type Daily.Direction;
      use type G.Classification;
      function Classify (Lag : Natural := 0; Limits : G.Budget := Bounds) return G.Timeline is
         Input : aliased constant M.Snapshot := Admitted (A_Only, Lag => Lag);
      begin
         return G.Classify (Input'Access, 1, 1, 40, G.Last_Represented, (1, 1250, 3, 1250, 1), Limits);
      end Classify;
      procedure Require (Condition : Boolean; Reason : String) is
      begin
         if not Condition then
            raise Ada.Assertions.Assertion_Error with Reason;
         end if;
      end Require;
   begin
      Flat_Market;
      Gen_Days := 8;
      for Rising in Boolean loop
         Gen_Prices (1, 1, 34) := 64_000_000;
         Gen_Prices (2, 1, 34) := 64_000_000;
         Gen_Prices (3, 1, 34) := (if Rising then 56_000_000 else 72_000_000);
         Gen_Prices (4, 1, 34) := 63_000_000;
         declare
            T : constant G.Timeline := Classify;
            V : constant G.Classification := G.Row (T, 5);
         begin
            Require (G.Row (T, 4).Sigma.Status = Daily.Insufficient_History, "full window");
            Require (G.Summary (T, Daily.Unknown).To_Label (Daily.Unknown) = 3, "self transitions");
            Require (V.Change.Value.Value = (if Rising then 0.125 else -0.125), "prior trend reading");
            Require (V.Trend = (if Rising then Daily.Rising else Daily.Falling), "trend equality");
            Require (V.Sigma.Value.Value = 0.125, "sample sigma");
            Require (V.Label = (if Rising then Daily.Rising_High else Daily.Falling_High), "sigma equality");
            Gen_Prices (5, 1, 34) := 700_000_000;
            Gen_Prices (6, 1, 34) := 1;
            Require (G.Row (Classify, 5) = V, "future prices");
         end;
      end loop;
      declare
         Input : aliased constant M.Snapshot := Fixture;
         Scaled : constant G.Timeline := G.Classify (Input'Access, 1, 1, 40, G.Last_Represented,
                                                    (1, 1250, 3, 2000, 4), Bounds);
         Extreme : constant G.Timeline := G.Classify (Input'Access, 1, 1, 40, G.Last_Represented,
                                                     (1, Positive'Last, 3, 2000, 4), Bounds);
      begin
         Require (G.Row (Scaled, 5).Sigma.Value.Value = 0.25, "volatility scaling");
         Require (G.Row (Extreme, 6).Trend = Daily.Sideways, "wide cross product");
      end;
      Require (G.Row (Classify (86_099), 5).Change.Status = Daily.Ready, "single lag");
      Require (G.Row (Classify (86_100), 5).Change.Status = Daily.Not_Released, "opening tie");
      Require (G.Row (Classify (86_101), 5).Sigma.Status = Daily.Not_Released, "late close");
      Gen_Prices (3, 1, 34) := 0;
      Require (G.Row (Classify, 5).Change.Status = Daily.Missing_Bar, "endpoint gap");
      for I in Minute loop
         Gen_Prices (3, 1, I) := 0;
      end loop;
      Require (G.Row (Classify, 6).Sigma.Status = Daily.Missing_Bar, "whole gap");
      Require (G.Row (Classify, 8).Sigma.Status = Daily.Ready, "gap expiry");
      for Limit of G_Budgets'[(39, 8, 4, 8, 49), (40, 7, 4, 8, 49), (40, 8, 3, 8, 49),
                              (40, 8, 4, 7, 49), (40, 8, 4, 8, 48)] loop
         begin
            Require (G.Count (Classify (0, Limit)) = 0, "admission");
         exception
            when Market.Validation.Limit_Exceeded => null;
         end;
      end loop;
      Generated_Mode := False;
      Overnight := True;
      declare
         Input : aliased constant M.Snapshot := Fixture;
         T : constant G.Timeline := G.Classify (Input'Access, 1, 11, 17, G.Last_Represented, Standard_Rules, Bounds);
      begin
         Require (G.Count (T) = 2 and G.Row (T, 1).Opening.Day = Date (2)
                  and G.Row (T, 1).Opening.Label = Night (2, 5) and G.Row (T, 1).Closing.Sequence = 12
                  and G.Row (T, 1).Change.Status = Daily.Insufficient_History, "overnight clipping");
      end;
      Overnight := False;
      Financial;
      Standalone;
      Flat_Market;
      Gen_Prices (2, 3, 34) := 1;
      declare
         Terms : constant P.Configuration := (Config with delta Starting_Capital => 100, Ceiling => 1000.0);
         Run : constant Live.Result := Run_Fixed (Terms);
         Input : aliased constant M.Snapshot := Passive_Fixture ([Key ("P"), Key ("A")]);
         Y : constant Bench.Comparison := Bench.Compare (Run, Input'Access,
           (B.Allocated_Capital, Key ("P"), 10_000), Terms, 250);
         X : constant A.Report := Pair.Attribute (Y, Reference, Cap);
      begin
         Require (X.Periods (1).Benchmark.Change.Value = -1.0 and X.Periods (2).Benchmark.Before = 0
                  and X.Periods (2).Benchmark.After = 100 and not X.Periods (2).Benchmark.Change.Available
                  and X.By_Label (Daily.Sideways_Low).Active.Defined = 0, "zero passive recovery");
      end;
      Flat_Market;
      for D in 2 .. 3 loop
         for I in Minute loop
            Gen_Prices (D, 1, I) := (if D = 2 and I <= 32 then 9_000_000 else 1_000_000);
         end loop;
      end loop;
      Gen_Targets (2, 1, 30) := 10;
      Gen_Targets (2, 1, 32) := 0;
      declare
         Fee : constant P.Configuration := (Config with delta Commission => (USD (1000), 0));
         Run : constant Live.Result := Live.Run_Fixed (Fixture, Split, 1, Source, Fee, 250, Rules, Goals, Create'Access);
         X : constant A.Report := Solo.Attribute (Run, Reference, Cap);
      begin
         Require (X.Periods (1).Strategy.Change.Value = -1.0 and X.By_Label (Daily.Sideways_Low).Undefined = 1,
                  "zero return");
      end;
      Exact_Returns;
      Put_Line ("directed ok");
   end Directed;

   function Str (S : String) return String is ('"' & S & '"');
   function Metric (V : Perf.Metric) return String is (Str (Text_Of (V)));
   function Stats (V : A.Distribution) return String is
     ("[" & V.Defined'Image & "," & V.Positive_Count'Image & "," & V.Negative_Count'Image & "," & V.Flat'Image
      & "," & Metric (V.Mean) & "," & Metric (V.Best) & "," & Metric (V.Worst) & "," & Metric (V.Dispersion) & "]");

   --  Read trials as sessions, shares in 1e-8 units, then both price paths
   --  from element zero. Print one array per trial: session equity, all four
   --  Unknown distributions, then the whole-session performance engines.
   procedure Precision is
      package Wide_IO is new Ada.Text_IO.Integer_IO (Long_Long_Integer);
      function Get return Long_Long_Integer is
         N : Long_Long_Integer;
      begin
         Wide_IO.Get (N);
         return N;
      end Get;
      procedure Show (Single, Both : A.Report; Whole : R.Comparison) is
         X : A.Contribution renames Single.By_Label (Daily.Unknown);
         Y : A.Contribution renames Both.By_Label (Daily.Unknown);
      begin
         pragma Assert (X.Scheduled = Single.Scheduled and Y.Scheduled = Both.Scheduled, "one regime");
         Put ("[[" & Both.Periods (1).Strategy.Before'Image & "," & Both.Periods (1).Benchmark.Before'Image & "]");
         for V of Both.Periods loop
            Put (",[" & V.Strategy.After'Image & "," & V.Benchmark.After'Image & "]");
         end loop;
         Put_Line ("," & Stats (X.Returns) & "," & Stats (Y.Returns) & "," & Stats (Y.Strategy_Paired) & ","
                   & Stats (Y.Benchmark_Paired) & "," & Stats (Y.Active) & ",["
                   & Metric (Whole.Strategy.Sessions.Mean) & "," & Metric (Whole.Strategy.Sessions.Deviation) & ","
                   & Metric (Whole.Benchmark.Sessions.Mean) & "," & Metric (Whole.Benchmark.Sessions.Deviation) & ","
                   & Metric (Whole.Sessions.Mean) & "," & Metric (Whole.Sessions.Tracking_Error) & "]]");
      end Show;
      Trials : constant Long_Long_Integer := Get;
   begin
      for Trial in 1 .. Trials loop
         declare
            Days : constant Positive := Positive (Get);
            Shares : constant S.Target_Quantity := S.Target_Quantity'Fixed_Value (Get);
            X, Y : Path := [others => 1];
         begin
            for D in 0 .. Days loop
               X (D) := Get;
            end loop;
            for D in 0 .. Days loop
               Y (D) := Get;
            end loop;
            Hold (X, Y, Days, Shares, Show'Access);
         end;
      end loop;
   end Precision;

   --  The external oracle supplies a short integer price tape for A, B
   --  and independent reference R. Only A and B are purchased. All financial
   --  observations are from actual continuously funded single-candidate runs.
   procedure Generated is
      function Get return Integer is
         N : Integer;
      begin
         Ada.Integer_Text_IO.Get (N);
         return N;
      end Get;
      function Coord (V : M.Release) return String is
        (if not V.Occurred then "null" else
         "[" & V.Sequence'Image & "," & Str (V.Day) & "," & Str (V.Label) & "," & Str (V.Available_At) & "]");
      function Reading (V : G.Reading) return String is
        ("[" & Str (V.Status'Image) & "," & Metric (V.Value) & "," & Coord (V.First) & "," & Coord (V.Last) & "]");
      function Mark (V : Stat.Period_Return; Flat : Natural) return String is
        ("[" & V.Before'Image & "," & V.After'Image & "," & Metric (V.Change) & "," & V.Stale_Marks'Image
         & "," & Flat'Image & "]");
      function Location (V : A.Point) return String is
        ("[" & V.Ordinal'Image & "," & Str (V.Day) & "," & Str (V.At_Time) & "," & Str (V.Label'Image)
         & "," & V.Equity'Image & "]");
      procedure Show (X : A.Report) is
      begin
         Put_Line ("[" & Str (X.Parent) & "," & Str (X.Evidence.Origin) & "," & Str (X.Evidence.ID) & ","
                   & Str (X.ID) & "," & X.Scheduled'Image & "," & Big.To_String (X.Net) & "," & Big.To_String (X.Passive)
                   & "," & X.Maximum'Image & "," & X.Drawdowns.Last_Index'Image & "]");
         for V of X.Periods loop
            Put_Line ("[" & Str (V.Clock.Label'Image) & "," & V.Session.First_Evaluation'Image & ","
                      & V.Session.Last_Evaluation'Image & "," & Mark (V.Strategy, V.Session.Strategy.Stale_Flat) & ","
                      & (if V.Paired then Mark (V.Benchmark, V.Session.Benchmark.Stale_Flat)
                         else "[" & Big.To_String (V.Realized) & "," & Big.To_String (V.Commissions) & ","
                           & Big.To_String (V.Slippage) & "]") & "]");
         end loop;
         for L in Daily.Regime loop
            declare
               V : A.Contribution renames X.By_Label (L);
            begin
               Put_Line ("[" & V.Scheduled'Image & "," & V.Undefined'Image & "," & V.Stale'Image & ","
                         & V.Benchmark_Stale'Image & "," & Big.To_String (V.Profit) & "," & Big.To_String (V.Realized) & ","
                         & Big.To_String (V.Commissions) & "," & Big.To_String (V.Slippage) & "," & Big.To_String (V.Benchmark) & ","
                         & Big.To_String (V.Excess) & "," & X.Flat.Strategy (L)'Image & "," & X.Flat.Benchmark (L)'Image
                         & "," & Stats (V.Returns) & "," & Stats (V.Strategy_Paired) & "," & Stats (V.Benchmark_Paired)
                         & "," & Stats (V.Active) & "]");
            end;
         end loop;
         for V of X.Drawdowns loop
            Put ("[" & Location (V.Peak) & "," & Location (V.Trough) & ","
                 & (if V.Recovered then Location (V.Recovery) else "null") & "," & V.Loss'Image & ","
                 & Metric ((True, V.Magnitude)) & "," & V.Duration'Image);
            for N of V.Decline loop
               Put ("," & N'Image);
            end loop;
            Put_Line ("]");
         end loop;
      end Show;
   begin
      for Trial in 1 .. Get loop
         Flat_Market;
         Gen_Days := Get;
         Gen_Lag := Get;
         Width_Mode := 2;
         declare
            Total : Natural := 0;
            Policy : Daily.Policy;
            Terms : P.Configuration := Config;
         begin
            Policy.Trend := Get;
            Policy.Trend_Bps := Get;
            Policy.Window := Get;
            Policy.Volatility_Bps := Get;
            Policy.Periods := Get;
            Terms.Commission.Fixed := Money.Amount (Get);
            Terms.Slippage := Get;
            for D in 1 .. Gen_Days loop
               Gen_Length (D) := Get;
               Total := Total + Gen_Length (D);
               for Slot in 1 .. 3 loop
                  Gen_Prices (D, Slot, 29 + Gen_Length (D)) := Get;
               end loop;
            end loop;
            Split := (Rolling, 1, Total, 1, 1, 1, 0, 1, Reject);
            Gen_Targets (2, 1, 30) := 1;
            Gen_Targets (2, 2, 30) := 2;
            declare
               Input : aliased constant M.Snapshot := Admitted ([Key ("R"), Key ("A")], Lag => Gen_Lag);
               Passive : aliased constant M.Snapshot := Passive_Fixture ([Key ("A"), Key ("B")], Lag => Gen_Lag);
               Run : constant Live.Result := Live.Run_Fixed (Fixture, Split, 1, Source, Terms, 250, Rules, Goals, Create'Access);
               Y : constant Bench.Comparison := Bench.Compare (Run, Passive'Access, Shares (1.0), Terms, 250);
               Before : constant Counts := Monitor.Snapshot;
               T : constant G.Timeline := G.Classify (Input'Access, 2, Gen_Length (1) + 1, Total,
                                                     G.Last_Represented, Policy, Bounds);
               Single : constant A.Report := Solo.Attribute (Run, T, Cap);
               Both : constant A.Report := Pair.Attribute (Y, T, Cap);
            begin
               pragma Assert (Before = Monitor.Snapshot and G.Reference (T).Key.Symbol = "R" and
                              Single.Evidence.Origin = Live.Identity (Run) and Both.Evidence.Origin = Bench.Identity (Y)
                              and Both.Parent = Bench.Financial_ID (Y), "provenance");
               Put ("[" & Trial'Image & "," & Str (M.Digest (Input)) & "," & Str (G.Reference (T).Clock_ID) & ","
                    & Str (G.Identity (T)) & "," & G.Count (T)'Image);
               for Why in Daily.Reason loop
                  Put ("," & G.Frequency (T, Why)'Image);
               end loop;
               Put_Line ("]");
               for I in 1 .. G.Count (T) loop
                  declare
                     V : constant G.Classification := G.Row (T, I);
                  begin
                     Put_Line ("[" & V.Ordinal'Image & "," & Coord (V.Opening) & "," & Coord (V.Closing) & ","
                               & Reading (V.Change) & "," & Reading (V.Sigma) & "," & Str (V.Trend'Image) & ","
                               & Str (V.Risk'Image) & "," & Str (V.Label'Image) & "]");
                  end;
               end loop;
               for L in Daily.Regime loop
                  declare
                     V : constant Daily.Coverage := G.Summary (T, L);
                  begin
                     Put ("[" & V.Sessions'Image & "," & V.Episodes'Image & "," & V.Longest'Image & "," & V.First'Image
                          & "," & V.Last'Image & "," & Metric (V.Fraction) & "," & Metric (V.Mean_Length));
                     for N of V.To_Label loop
                        Put ("," & N'Image);
                     end loop;
                     Put_Line ("]");
                  end;
               end loop;
               Show (Single);
               Show (Both);
            end;
         end;
      end loop;
   end Generated;
begin
   if Ada.Command_Line.Argument_Count = 0 then
      Directed;
   elsif Ada.Command_Line.Argument (1) = "precision" then
      Precision;
   else
      Generated;
   end if;
end Test_Minute_Regimes;
