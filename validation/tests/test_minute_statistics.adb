--  SPDX-License-Identifier: Apache-2.0
--  VALIDATION-014: session statistics of completed continuous intraday
--  evidence. Synthetic data only. The bars, strategies and identities of the
--  VALIDATION-011 to 013 cases are reproduced, not changed. Without arguments
--  it runs the directed checks; "generated" and "supplemental" read the cases
--  of minute_statistics_oracle.py from standard input.
with Ada.Command_Line;
with Ada.Containers.Indefinite_Holders;
with Ada.Integer_Text_IO;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with GNAT.SHA256;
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
with Market.Validation.Intraday.Holdouts.Continuous.Benchmarks.Sources;
with Market.Validation.Intraday.Holdouts.Continuous.Sensitivity;
with Market.Validation.Intraday.Holdouts.Continuous.Sources;
with Market.Validation.Sensitivity.Scenarios;
with Market.Validation.Statistics.Bootstrap;
with Market.Validation.Statistics.Capture_Checks;
with Market.Validation.Statistics.Distributions;
with Market.Validation.Statistics.Intraday;
with Market.Validation.Statistics.Random;
with Market.Validation.Statistics.Trials;
with Market.Validation.Windows;

procedure Test_Minute_Statistics is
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
   package Boot renames Stat.Bootstrap;
   package Random renames Stat.Random;
   package Perf renames Stat.Performance;
   use Market.Validation.Windows, O.Intraday_Analysis;
   use type Market.Replay.Phase, Money.Amount, Perf.Ratio, S.Quantity, P.Configuration, Random.Word;
   use type Boot.Statistic, Boot.Interpretation, Boot.Indices, Stat.Evidence, Stat.Observation, Market.Bars.Price;
   use type Boot.Metrics, Boot.Frequency, Boot.Confidence_Interval, Stat.Distributions.Summary, Perf.Metric;

   function USD (Cents : Integer) return Money.Amount is (Money.Amount (Cents) * (Money.Scale / 100));

   --  Everything a capture or a bootstrap must never cause.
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
                                else Stamp (Days, (if Generated_Mode or Lag > 0 then 55 else 35))),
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
   package Active_Sources is new Live.Sources;
   package Paired_Sources is new Bench.Sources;
   use type Bench.Work_Count;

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

   --  Accuracy of one named statistic; a failure shows the statistic and its bits.
   procedure Check_Near (V : Boot.Metrics; Kind : Boot.Statistic; Expected : Perf.Ratio; Name : String) is
   begin
      pragma Assert (Near (V (Kind), Expected),
                     Name & " " & Kind'Image & " observed " & Text_Of (V (Kind)) & " expected " &
                     Text_Of ((True, Expected)));
   end Check_Near;

   --  Two-session captures below return the source from a function whose
   --  validation, comparison, strategies and replays are already finalized.
   Limits : constant Boot.Budget := (1_000, 4_096, 1_000, 1_000_000, 20, 8, 4_096, 1_000_000);
   Queries : constant Boot.Queries (1 .. 8) :=
     ((Boot.Negative_Return, 0), (Boot.Ruined, 0), (Boot.Drawdown_Above, 1_700), (Boot.Wealth_Below, 8_700),
      (Boot.Negative_Excess, 0), (Boot.Relative_Below_One, 0), (Boot.Negative_Active, 0), (Boot.Negative_Alpha, 0));
   --  The same events, then both thresholds a flat path meets exactly.
   Boundary_Queries : constant Boot.Queries (1 .. 10) :=
     Boot."&" (Queries, Boot.Queries'((Boot.Drawdown_Above, 0), (Boot.Wealth_Below, 10_000)));
   Generated_Limits : constant Boot.Budget := (Limits with delta Queries => 10);
   --  Section 9 design: seed 140014, 16 retained replicates of the source's length.
   function Design (Horizon : Positive; Block : Positive := 1; Seed : Random.Word := 140_014;
                    Policy : Stat.Stale_Policy := Stat.Reject_Stale; Coverage : Boot.Basis_Points := 0;
                    Retain : Boolean := True) return Boot.Configuration is
     (1, 5, 8, (if Block = 1 then Boot.Independent else Boot.Circular_Block), 16, Horizon, Block, Seed, 250,
      Policy, Coverage, Retain, (1 => 9_499), (0, 250, 5_000, 9_500, 10_000), Queries);

   --  Nothing below this line may construct, start, finish or read anything.
   type Work is record
      Activity : Counts;
      Passive, Comparisons : Long_Long_Integer;
   end record;
   function Work_Done return Work is
     (Monitor.Snapshot, B.Portfolio_Starts, Long_Long_Integer (Bench.Passive_Executions));

   --  Capture, checking that it performs no work and keeps its parents' identities.
   function Capture (Run : Live.Result; Policy : Stat.Stale_Policy := Stat.Reject_Stale;
                     Max : Natural := 100) return Stat.Source
   is
      Before : constant Work := Work_Done;
      Hash : GNAT.SHA256.Context := GNAT.SHA256.Initial_Context;
      Domain : constant String := "36:market-portfolio-minute-segmented-v1";
      Seen : Unbounded_String;
      procedure Append (Bytes : String) is
      begin
         GNAT.SHA256.Update (Hash, Bytes);
         if Length (Seen) < Domain'Length then
            Append (Seen, Bytes);
         end if;
      end Append;
      procedure Trace (Ledger : P.Result) is
      begin
         P.Write_Trace (Ledger, Append'Access);
      end Trace;
   begin
      Live.Visit_Portfolio (Run, Trace'Access);
      return X : constant Stat.Source := Active_Sources.Capture (Run, Policy, Max) do
         pragma Assert (Work_Done = Before, "capture performed work");
         pragma Assert (Stat.Source_Evidence (X).Parent = GNAT.SHA256.Digest (Hash), "active ledger provenance");
         pragma Assert (Stat.Source_Evidence (X).Origin = Live.Identity (Run), "validation provenance");
         --  The segmented ledger's own trace, not the validation's enclosing one.
         pragma Assert (Head (Seen, Domain'Length) = Domain and Stat.Source_Evidence (X).Parent /= Live.Trace_ID (Run),
                        "ledger trace domain");
      end return;
   end Capture;
   function Capture (Item : Bench.Comparison; Policy : Stat.Stale_Policy := Stat.Reject_Stale;
                     Max : Natural := 100) return Stat.Source
   is
      Before : constant Work := Work_Done;
   begin
      return X : constant Stat.Source := Paired_Sources.Capture (Item, Policy, Max) do
         pragma Assert (Work_Done = Before, "capture performed work");
         pragma Assert (Stat.Source_Evidence (X).Parent = Bench.Financial_ID (Item), "comparison provenance");
         pragma Assert (Stat.Source_Evidence (X).Origin = Bench.Identity (Item), "enclosing comparison provenance");
      end return;
   end Capture;

   --  Recount every event from the retained replicates, comparing the values
   --  themselves at their own precision. Written from the documented contract,
   --  not from the bootstrap's selection and comparison functions.
   procedure Check_Events (E : Boot.Result) is
      D : constant Boot.Configuration := Boot.Settings_Of (E);
   begin
      for J in D.Events'Range loop
         declare
            Q : constant Boot.Query := D.Events (J);
            F : constant Boot.Frequency := Boot.Frequency_At (E, J);
            Name : constant String := "event " & Q.Event'Image;
            Limit : constant Perf.Ratio := Perf.Ratio (Q.Threshold) / 10_000.0;
            Hits, Valid, Absent : Natural := 0;
            type Side is (Under, Over);
            procedure Tally (M : Perf.Metric; Wanted : Side; Bound : Perf.Ratio) is
            begin
               if not M.Available then
                  Absent := Absent + 1;
                  return;
               end if;
               pragma Assert (M.Value'Valid, Name & " nonfinite");
               Valid := Valid + 1;
               if (Wanted = Under and then Bound > M.Value) or else (Wanted = Over and then Bound < M.Value) then
                  Hits := Hits + 1;
               end if;
            end Tally;
         begin
            for I in 1 .. D.Replicates loop
               declare
                  V : constant Boot.Metrics := Boot.Replicate (E, I);
               begin
                  case Q.Event is
                     when Boot.Negative_Return => Tally (V (Boot.Total_Return), Under, 0.0);
                     when Boot.Ruined => Tally (V (Boot.Ruin), Over, 0.5);
                     when Boot.Drawdown_Above => Tally (V (Boot.Maximum_Drawdown), Over, Limit);
                     when Boot.Wealth_Below => Tally (V (Boot.Terminal_Wealth), Under, Limit);
                     when Boot.Negative_Excess => Tally (V (Boot.Excess_Return), Under, 0.0);
                     when Boot.Relative_Below_One => Tally (V (Boot.Relative_Wealth), Under, 1.0);
                     when Boot.Negative_Active => Tally (V (Boot.Mean_Active), Under, 0.0);
                     when Boot.Negative_Alpha => Tally (V (Boot.Alpha), Under, 0.0);
                  end case;
               end;
            end loop;
            pragma Assert (F.Valid = Valid and F.Unavailable = Absent and F.Valid + F.Unavailable = D.Replicates,
                           Name & " valid");
            pragma Assert (F.Occurrences = Hits and F.Occurrences <= F.Valid, Name & " occurrences");
            pragma Assert (F.Fraction.Available = (Valid > 0), Name & " fraction availability");
            pragma Assert (Valid = 0 or else F.Fraction.Value = Perf.Ratio (Hits) / Perf.Ratio (Valid),
                           Name & " fraction");
         end;
      end loop;
   end Check_Events;

   function With_Replicates (D : Boot.Configuration) return Boot.Configuration is
   begin
      return Twin : Boot.Configuration := D do
         Twin.Retain_Replicates := True;
      end return;
   end With_Replicates;

   --  Retention changes the experiment identity and nothing else.
   procedure Check_Twin (E, Twin : Boot.Result) is
      D : constant Boot.Configuration := Boot.Settings_Of (E);
   begin
      pragma Assert (Boot.Index_Identity (E) = Boot.Index_Identity (Twin) and Boot.Identity (E) /= Boot.Identity (Twin) and
                     Boot.Historical (E) = Boot.Historical (Twin), "retained twin");
      pragma Assert ((for all K in Boot.Statistic => Boot.Distribution (E, K) = Boot.Distribution (Twin, K) and
                      (for all I in D.Percentiles'Range => Boot.Percentile (E, K, I) = Boot.Percentile (Twin, K, I)) and
                      (for all I in D.Confidence'Range => Boot.Interval (E, K, I) = Boot.Interval (Twin, K, I))),
                     "retained twin distributions");
      pragma Assert ((for all J in D.Events'Range => Boot.Frequency_At (E, J) = Boot.Frequency_At (Twin, J)),
                     "retained twin events");
   end Check_Twin;

   --  Every directed experiment has all of its events recounted.
   function Sample (X : Stat.Source; D : Boot.Configuration; L : Boot.Budget := Limits) return Boot.Result is
      Before : constant Work := Work_Done;
   begin
      return E : constant Boot.Result := Boot.Run (X, D, L) do
         pragma Assert (Work_Done = Before, "resampling performed work");
         if D.Retain_Replicates then
            Check_Events (E);
         else
            declare
               Twin : constant Boot.Result := Boot.Run (X, With_Replicates (D), Generated_Limits);
            begin
               Check_Events (Twin);
               Check_Twin (E, Twin);
            end;
         end if;
      end return;
   end Sample;

   --  Exact evidence only, reconstructed by minute_statistics_identity.py.
   procedure Show (Name : String; X : Stat.Source) is
      E : constant Stat.Evidence := Stat.Source_Evidence (X);
   begin
      Put (Name & " " & E.Parent & " " & E.Origin & " " & Stat.Capture_Checks.Alignment_Of (X) & " " & E.ID);
      if E.Undefined = 0 then
         declare
            Result : constant Boot.Result := Sample (X, Design (E.Count, Policy => E.Stale));
         begin
            Put_Line (" " & Boot.Index_Identity (Result) & " " & Boot.Identity (Result));
         end;
      else
         Put_Line (" undefined");
      end if;
   end Show;

   --  Require the exact endpoint chain of a two-session source, in ticks.
   procedure Check_Path (X : Stat.Source; Name : String; Funding, First, Second : Money.Amount;
                         Benchmark : Boolean := False) is
      E : constant Stat.Evidence := Stat.Source_Evidence (X);
      pragma Assert (E.Count = 2 and Stat.Session_Count (X) = 2, "session count " & Name);
      function Row (Index : Positive) return Stat.Observation is
      begin
         return Stat.At_Ordinal (X, Index);
      exception
         when Constraint_Error => raise Program_Error with "missing session row " & Name;
      end Row;
      One : constant Stat.Observation := Row (1);
      Two : constant Stat.Observation := Row (2);
      L : constant Stat.Period_Return := (if Benchmark then One.Benchmark else One.Strategy);
      N : constant Stat.Period_Return := (if Benchmark then Two.Benchmark else Two.Strategy);
   begin
      pragma Assert (One.Ordinal = 1 and Two.Ordinal = 2 and
                     One.Sequence = Stat.Session_At (X, 1).Last_Evaluation and
                     Two.Sequence = Stat.Session_At (X, 2).Last_Evaluation, "session ordinals " & Name);
      pragma Assert (L.Before = Funding and L.After = First and N.Before = First and N.After = Second,
                     "session equity " & Name);
      pragma Assert (L.Change.Available = (Funding > 0) and N.Change.Available = (First > 0),
                     "return availability " & Name);
   end Check_Path;

   procedure Case_A is
      --  Checked at once, so a wrong equity chain is reported as such.
      function Active return Stat.Source is
      begin
         return X : constant Stat.Source := Capture (Run_Fixed) do
            Check_Path (X, "a", USD (10000), USD (11000), USD (12100));
         end return;
      end Active;
      function Paired (Choice : B.Definition; Warm : Natural := 0) return Stat.Source is
         Run : constant Live.Result := Run_Fixed;
         Input : aliased constant M.Snapshot := Passive_Fixture (A_Only, Warm_Days => Warm);
         X : constant Bench.Comparison := Bench.Compare (Run, Input'Access, Choice, Config, 250);
         W : constant R.Comparison := Bench.Summary_Of (X);
      begin
         return Result : constant Stat.Source := Capture (X) do
            --  The bootstrap's historical values are VALIDATION-013's session statistics.
            declare
               H : constant Boot.Metrics := Boot.Historical (Sample (Result, Design (2)));
               procedure Same (A, Q : Perf.Metric; Name : String) is
               begin
                  pragma Assert (A.Available = Q.Available and then (not A.Available or else Near (A, Q.Value)),
                                 "session statistics agree: " & Name);
               end Same;
            begin
               Same (H (Boot.Mean_Active), W.Sessions.Mean, "mean");
               Same (H (Boot.Tracking_Error), W.Annualized_Tracking_Error, "tracking error");
               Same (H (Boot.Information_Ratio), W.Annualized_Information_Ratio, "information ratio");
               Same (H (Boot.Relative_Wealth), W.Terminal_Wealth, "wealth");
               Same (H (Boot.Relative_Drawdown), W.Sessions.Maximum_Drawdown.Magnitude, "drawdown");
               Same (H (Boot.Annualized_Volatility), W.Strategy.Annualized_Volatility, "volatility");
               Same (H (Boot.Sharpe), W.Strategy.Annualized_Sharpe, "sharpe");
            end;
         end return;
      end Paired;
      X : constant Stat.Source := Active;
      A1 : constant Stat.Source := Paired (Cash_Choice);
      A2 : constant Stat.Source := Paired (Shares (10.0));
      A3 : constant Stat.Source := Paired (Shares (5.0));
      Warm : constant Stat.Source := Paired (Shares (5.0), 1);
      E : constant Boot.Result := Sample (X, Design (2));
      H : constant Boot.Metrics := Boot.Historical (E);
   begin
      pragma Assert (Stat.At_Ordinal (X, 1).Sequence = 5 and Stat.At_Ordinal (X, 2).Sequence = 10 and
                     Stat.Session_At (X, 2).First_Evaluation = 6 and Stat.Session_At (X, 2).Label = Stamp (3, 34),
                     "case a endpoints");
      pragma Assert (Stat.At_Ordinal (X, 1).Day = Date (2) and Stat.At_Ordinal (X, 1).At_Time = Stamp (2, 35) and
                     Stat.At_Ordinal (X, 2).At_Time = Stamp (3, 35) and
                     Stat.Source_Evidence (X).Funding = Stamp (2, 30) and Stat.Source_Evidence (X).Periods = 250,
                     "case a clock");
      pragma Assert (Stat.Source_Evidence (X).Origin = V11_Rolling, "case a original validation");
      pragma Assert (Near (Stat.At_Ordinal (X, 1).Strategy.Change, 0.1) and
                     Near (Stat.At_Ordinal (X, 2).Strategy.Change, 0.1), "case a returns");
      pragma Assert (Near (H (Boot.Total_Return), 0.21) and Near (H (Boot.Mean_Return), 0.1) and
                     H (Boot.Sample_Variance).Available and H (Boot.Sample_Variance).Value = 0.0 and
                     H (Boot.Annualized_Volatility).Value = 0.0 and not H (Boot.Sharpe).Available,
                     "case a historical");
      pragma Assert ((for all K in Boot.Benchmark_Return .. Boot.Relative_Drawdown => not H (K).Available),
                     "case a standalone");
      pragma Assert ((for all J in 1 .. 16 => Near (Boot.Replicate (E, J) (Boot.Total_Return), 0.21)),
                     "case a resampled returns");

      declare
         Z : constant Boot.Metrics := Boot.Historical (Sample (A1, Design (2)));
      begin
         Check_Path (A1, "a1 passive", USD (10000), USD (10000), USD (10000), Benchmark => True);
         pragma Assert (Near (Z (Boot.Total_Return), 0.21) and Near (Z (Boot.Benchmark_Return), 0.0) and
                        Near (Z (Boot.Excess_Return), 0.21) and Near (Z (Boot.Relative_Wealth), 1.21) and
                        Near (Z (Boot.Relative_Return), 0.21) and Near (Z (Boot.Mean_Active), 0.1) and
                        Z (Boot.Tracking_Error).Available and Z (Boot.Tracking_Error).Value = 0.0 and
                        not Z (Boot.Information_Ratio).Available and not Z (Boot.Beta).Available and
                        not Z (Boot.Alpha).Available, "case a1");
      end;
      declare
         Z : constant Boot.Metrics := Boot.Historical (Sample (A2, Design (2)));
      begin
         Check_Path (A2, "a2 passive", USD (10000), USD (11000), USD (12100), Benchmark => True);
         pragma Assert (Z (Boot.Excess_Return).Value = 0.0 and Z (Boot.Mean_Active).Value = 0.0 and
                        Near (Z (Boot.Relative_Wealth), 1.0) and Z (Boot.Relative_Drawdown).Available and
                        Z (Boot.Relative_Drawdown).Value = 0.0 and Z (Boot.Tracking_Error).Value = 0.0 and
                        not Z (Boot.Information_Ratio).Available, "case a2");
      end;
      declare
         Z : constant Boot.Metrics := Boot.Historical (Sample (A3, Design (2)));
      begin
         Check_Path (A3, "a3 passive", USD (10000), USD (10500), USD (11050), Benchmark => True);
         pragma Assert (Near (Stat.At_Ordinal (A3, 1).Benchmark.Change, 1.0 / 20.0) and
                        Near (Stat.At_Ordinal (A3, 2).Benchmark.Change, 11.0 / 210.0), "case a3 passive returns");
         pragma Assert (Near (Z (Boot.Mean_Active), 41.0 / 840.0) and Near (Z (Boot.Benchmark_Return), 0.105) and
                        Near (Z (Boot.Excess_Return), 0.105) and Near (Z (Boot.Relative_Wealth), 242.0 / 221.0) and
                        Near (Z (Boot.Relative_Return), 21.0 / 221.0), "case a3 returns");
         pragma Assert (Near (Z (Boot.Tracking_Error), 0.026619856874997496386) and
                        Near (Z (Boot.Information_Ratio), 458.393935387456887764) and
                        Near (Z (Boot.Beta), 0.0) and Near (Z (Boot.Alpha), 25.0), "case a3 risk");
      end;
      --  Equal paths or equal clocks never merge distinct execution evidence.
      declare
         I1 : constant Stat.Evidence := Stat.Source_Evidence (A1);
         I2 : constant Stat.Evidence := Stat.Source_Evidence (A2);
         I3 : constant Stat.Evidence := Stat.Source_Evidence (A3);
         IW : constant Stat.Evidence := Stat.Source_Evidence (Warm);
         function Terms (Y : Stat.Source) return Stat.Digest renames Stat.Capture_Checks.Alignment_Of;
      begin
         pragma Assert (I1.Parent /= I2.Parent and I2.Parent /= I3.Parent and I1.Origin /= I2.Origin and
                        I2.Origin /= I3.Origin and I2.ID /= Stat.Source_Evidence (X).ID, "distinct provenance");
         --  Passive warm-up moves only the passive ledger's own sequence.
         pragma Assert (Stat.Session_At (Warm, 2).Benchmark.Sequence = 15 and
                        Stat.Session_At (A3, 2).Benchmark.Sequence = 10 and
                        Stat.Session_At (Warm, 2).Strategy.Sequence = 10 and
                        Stat.At_Ordinal (Warm, 2) = Stat.At_Ordinal (A3, 2) and IW.Parent /= I3.Parent,
                        "warm-up excluded");
         pragma Assert (Terms (X) = Terms (A1) and Terms (A1) = Terms (A3) and Terms (A3) = Terms (Warm),
                        "common schedule");
      end;
      Show ("case-a", X);
      Show ("case-a1", A1);
      Show ("case-a2", A2);
      Show ("case-a3", A3);
   end Case_A;

   --  The unchanged SplitMix64 contract on Case A3; literals derived independently.
   procedure Sampling is
      function A3 return Stat.Source is
         Run : constant Live.Result := Run_Fixed;
         Input : aliased constant M.Snapshot := Passive_Fixture (A_Only);
      begin
         return Capture (Bench.Compare (Run, Input'Access, Shares (5.0), Config, 250));
      end A3;
      X : constant Stat.Source := A3;
      Independent_ID : constant String := "e4986eeb6eb46bdd81af7a30b8f4450f249cb0ed527b4a8da783017a38840b60";
      Block_ID : constant String := "ee8466b396af8b329ad4f31ec64772fd7089fe148057e0dfbd1edaaa0cfb2d58";
      Truncated_ID : constant String := "fe13b4863893a8a3f122aa3bab2df3af685d3acb0a8b33740e71c7c6c74aa120";
      Other_Seed_ID : constant String := "92691efa17b7e344d122a9295ae36b70666947bb65d5e424c3247af90057b148";
      Pairs : constant array (1 .. 16) of Boot.Indices (1 .. 2) :=
        [[1, 1], [2, 2], [2, 2], [1, 1], [2, 2], [2, 1], [2, 1], [1, 1],
         [2, 1], [1, 2], [1, 1], [2, 2], [1, 1], [2, 1], [2, 2], [2, 2]];
      Passive_Return : constant array (1 .. 2) of Perf.Ratio := [1.0 / 20.0, 11.0 / 210.0];
      E : constant Boot.Result := Sample (X, Design (2));
      Root : Random.Generator := Random.Initialize (140_014);
      Counted : array (1 .. 2, 1 .. 2) of Natural := [others => [others => 0]];
   begin
      pragma Assert (Boot.Index_Identity (E) = Independent_ID, "independent index identity");
      for J in Pairs'Range loop
         declare
            Stream : Random.Generator := Random.Initialize (Random.Next_Word (Root));
            Path : Boot.Indices (1 .. 2);
            V : constant Boot.Metrics := Boot.Replicate (E, J);
            Mixed : constant Boolean := (Pairs (J) (1) /= Pairs (J) (2));
         begin
            Boot.Generate (Stream, Boot.Independent, 2, 1, Path);
            pragma Assert (Path = Pairs (J), "sampled pair" & J'Image);
            Counted (Path (1), Path (2)) := Counted (Path (1), Path (2)) + 1;
            --  Both sides follow the same ordinals.
            pragma Assert (Near (V (Boot.Benchmark_Return),
                                 (1.0 + Passive_Return (Path (1))) * (1.0 + Passive_Return (Path (2))) - 1.0) and
                           Near (V (Boot.Total_Return), 0.21), "paired sampling");
            pragma Assert (Near (V (Boot.Mean_Active),
                                 0.1 - (Passive_Return (Path (1)) + Passive_Return (Path (2))) / 2.0) and
                           (V (Boot.Information_Ratio).Available = Mixed), "paired active returns");
         end;
      end loop;
      pragma Assert (Counted = [[5, 1], [4, 6]], "multiplicities");
      --  Sorted benchmark returns: 5 of 1.05**2 - 1, 5 of 1.105 - 1 and 6 of
      --  (221/210)**2 - 1. Zero-based positions 0, 0.375, 7.5, 14.25 and 15.
      declare
         Low : constant Perf.Ratio := 41.0 / 400.0;
         Middle : constant Perf.Ratio := 21.0 / 200.0;
         High : constant Perf.Ratio := 4_741.0 / 44_100.0;
         Expected : constant array (1 .. 5) of Perf.Ratio := [Low, Low, Middle, High, High];
      begin
         pragma Assert ((for all I in Expected'Range =>
                           Near (Boot.Percentile (E, Boot.Benchmark_Return, I), Expected (I))), "percentile ranks");
      end;
      pragma Assert (Boot.Distribution (E, Boot.Information_Ratio).Available = 5 and
                     Boot.Distribution (E, Boot.Information_Ratio).Unavailable = 11, "information ratio coverage");
      pragma Assert (not Boot.Distribution (Sample (X, Design (2, Coverage => 3_125)), Boot.Information_Ratio).Insufficient
                     and Boot.Distribution (Sample (X, Design (2, Coverage => 3_126)), Boot.Information_Ratio).Insufficient,
                     "coverage boundary");
      declare
         K : constant Boot.Result := Sample (X, Design (2, Block => 2));
         One : Boot.Configuration := Design (2);
         Forward : Natural := 0;
      begin
         pragma Assert (Boot.Index_Identity (K) = Block_ID, "block index identity");
         Root := Random.Initialize (140_014);
         for J in 1 .. 16 loop
            declare
               Stream : Random.Generator := Random.Initialize (Random.Next_Word (Root));
               Path : Boot.Indices (1 .. 2);
            begin
               Boot.Generate (Stream, Boot.Circular_Block, 2, 2, Path);
               pragma Assert (Path = [1, 2] or Path = [2, 1], "circular wrap");
               Forward := Forward + Boolean'Pos (Path = [1, 2]);
               pragma Assert (Near (Boot.Replicate (K, J) (Boot.Benchmark_Return), 0.105), "whole block");
            end;
         end loop;
         pragma Assert (Forward = 6 and Boot.Distribution (K, Boot.Information_Ratio).Available = 16, "block coverage");
         One.Method := Boot.Circular_Block;
         pragma Assert (Boot.Index_Identity (Sample (X, One)) = Independent_ID and
                        Boot.Identity (Sample (X, One)) /= Boot.Identity (E), "block length one");
      end;
      pragma Assert (Boot.Index_Identity (Sample (X, Design (2, Retain => False))) = Independent_ID, "retention");
      pragma Assert (Boot.Identity (Sample (X, Design (2))) = Boot.Identity (E) and
                     Boot.Identity (Sample (A3, Design (2))) = Boot.Identity (E), "repeatability");
      pragma Assert (Boot.Index_Identity (Sample (X, Design (2, Seed => 140_015))) = Other_Seed_ID, "other seed");
      --  A different horizon is a scenario: no confidence levels.
      begin
         declare
            Bad : constant Boot.Result := Sample (X, Design (3, Block => 2));
         begin
            raise Program_Error with "scenario confidence accepted " & Boot.Identity (Bad);
         end;
      exception
         when Boot.Invalid_Configuration => null;
      end;
      declare
         Base : constant Boot.Configuration := Design (3, Block => 2);
         Scenario : constant Boot.Configuration :=
           (0, 5, 8, Base.Method, Base.Replicates, 3, 2, Base.Seed, 250, Base.Stale, 0, True,
            (1 .. 0 => 1), Base.Percentiles, Base.Events);
         Result : constant Boot.Result := Sample (X, Scenario);
      begin
         pragma Assert (Boot.Interpretation_Of (Result) = Boot.Scenario and
                        Boot.Interpretation_Of (E) = Boot.Historical_Horizon, "scenario horizon");
         pragma Assert (Boot.Index_Identity (Result) = Truncated_ID, "final block truncated");
      end;
      --  The original convention and policy are not negotiable.
      for Bad_Rate in Boolean loop
         declare
            D : Boot.Configuration := Design (2);
         begin
            if Bad_Rate then
               D.Periods := 252;
            else
               D.Stale := Stat.Allow_Stale;
            end if;
            declare
               Bad : constant Boot.Result := Sample (X, D);
            begin
               raise Program_Error with "changed convention accepted " & Boot.Identity (Bad);
            end;
         exception
            when Boot.Invalid_Configuration => null;
         end;
      end loop;
      Put_Line ("sampling ok");
   end Sampling;

   procedure Case_B is
      Input : constant M.Snapshot := Fixture;
      Run : constant Live.Result :=
        Live.Run_Account (Input, Split, 1, Source, Costly, 250, Rules, Goals, Account_Factory'Access);
      Passive_Input : aliased constant M.Snapshot := Passive_Fixture (A_Only);
      Y : constant Bench.Comparison := Bench.Compare (Run, Passive_Input'Access, Shares (4.0), Costly, 250);
      X : constant Stat.Source := Capture (Y);
      H : constant Boot.Metrics := Boot.Historical (Sample (X, Design (2)));
      Release_Drawdown : constant Perf.Metric := Bench.Summary_Of (Y).Releases.Maximum_Drawdown.Magnitude;
   begin
      pragma Assert (Live.Identity (Run) = V11_Account, "case b original validation");
      Check_Path (X, "b active", USD (10000), USD (13060), USD (9936));
      Check_Path (X, "b passive", USD (10000), USD (13060), USD (9460), Benchmark => True);
      --  Costs are embedded once, in equity: $1 commission and $0.40 slippage.
      pragma Assert (Bench.Execution (Y).Account.Final.Commissions = USD (100) and
                     Bench.Execution (Y).Account.Final.Slippage = USD (40), "case b costs");
      pragma Assert (Near (H (Boot.Excess_Return), 0.0476) and Near (H (Boot.Relative_Return), 119.0 / 2365.0) and
                     Near (H (Boot.Maximum_Drawdown), 781.0 / 3265.0), "case b returns");
      pragma Assert (H (Boot.Relative_Drawdown).Available and H (Boot.Relative_Drawdown).Value = 0.0 and
                     Near (Release_Drawdown, 13015.0 / 575641.0), "session drawdown, not release drawdown");
      --  Interior staleness on both sides, followed by a fresh endpoint.
      pragma Assert (Stat.Session_At (X, 2).Strategy.Stale_Held = 0 and Stat.Session_At (X, 2).Strategy.Held_Releases = 1
                     and Stat.Session_At (X, 2).Benchmark.Held_Releases = 1 and
                     Stat.Source_Evidence (X).Either_Stale = 0, "interior staleness");
      Show ("case-b", X);
   end Case_B;

   --  A passive acquisition deferred across the fold boundary.
   procedure Case_C is
      Run : constant Live.Result := Run_Fixed;
      Input : aliased constant M.Snapshot := Passive_Fixture ([Key ("P")]);
      function Paired (Choice : B.Definition) return Stat.Source is
         Y : constant Bench.Comparison := Bench.Compare (Run, Input'Access, Choice, Config, 250);
      begin
         pragma Assert (Bench.Execution (Y).Account.Buys = 1 and Bench.Execution (Y).Account.Final.Commissions = 0 and
                        Bench.Diagnostics_Of (Y).Acquisition_Fold = 2, "case c acquisition");
         return Capture (Y);
      end Paired;
      Fixed : constant Stat.Source := Paired (Shares (10.0, "P"));
      Sized : constant Stat.Source := Paired ((B.Allocated_Capital, Key ("P"), 10_000));
      H : constant Boot.Metrics := Boot.Historical (Sample (Fixed, Design (2)));
   begin
      Check_Path (Fixed, "c active", USD (10000), USD (11000), USD (12100));
      Check_Path (Fixed, "c passive", USD (10000), USD (10000), USD (11000), Benchmark => True);
      pragma Assert (Near (Stat.At_Ordinal (Fixed, 1).Benchmark.Change, 0.0) and
                     Near (Stat.At_Ordinal (Fixed, 2).Benchmark.Change, 0.1) and
                     Near (H (Boot.Relative_Wealth), 1.1) and H (Boot.Relative_Drawdown).Value = 0.0, "case c");
      pragma Assert ((for all I in 1 .. 2 => Stat.At_Ordinal (Fixed, I) = Stat.At_Ordinal (Sized, I)) and
                     Stat.Source_Evidence (Fixed).Parent /= Stat.Source_Evidence (Sized).Parent and
                     Stat.Source_Evidence (Fixed).ID /= Stat.Source_Evidence (Sized).ID, "policy provenance");
      Show ("case-c-fixed", Fixed);
      Show ("case-c-sized", Sized);
   end Case_C;

   function Policy (Fixed, Rate, Slip : Natural) return SC.Scenario is (SC.Create (((USD (Fixed), Rate), Slip)));

   --  All four VALIDATION-012 Case C scenarios; the baseline is the second.
   procedure Case_D is
      package Holders is new Ada.Containers.Indefinite_Holders (Stat.Source, Stat."=");
      Input : constant M.Snapshot := Fixture;
      E : constant Cost.Experiment := Cost.Run_Account
        (Input, Split, 2, Sizing_Source, Config, 250, Rules, Goals,
         SC.Create_Set ([Policy (0, 0, 0), Policy (100, 0, 100), Policy (600, 0, 0), Policy (9500, 0, 0)], 2, 4),
         Account_Factory'Access);
      Passive_Input : aliased constant M.Snapshot := Passive_Fixture (A_Only);
      Active_End : constant array (1 .. 4) of Integer := [9900, 9936, 9000, 10000];
      Passive_End : constant array (1 .. 4) of Integer := [9600, 9460, 9000, 10000];
      Calls : constant Cost.Work_Count := Cost.Factory_Calls (E);
      Before : constant Counts := Monitor.Snapshot;
      Identity : constant String := Cost.Identity (E);
      Seen : array (1 .. 4) of Stat.Digest;
   begin
      for I in Active_End'Range loop
         declare
            Terms : constant P.Configuration := Cost.At_Ordinal (E, I).Settings;
            Alone, Both : Holders.Holder;
            procedure Visit (Run : Live.Result) is
            begin
               Alone.Replace_Element (Capture (Run));
               Both.Replace_Element
                 (Capture (Bench.Compare (Run, Passive_Input'Access, Shares (4.0), Terms, 250)));
            end Visit;
         begin
            Cost.Visit (E, I, Visit'Access);
            pragma Assert (Stat.Source_Evidence (Alone.Element).Origin = Cost.At_Ordinal (E, I).Validation_ID,
                           "scenario provenance" & I'Image);
            pragma Assert (Stat.At_Ordinal (Alone.Element, 2).Strategy.After = USD (Active_End (I)) and
                           Stat.At_Ordinal (Both.Element, 2).Strategy.After = USD (Active_End (I)) and
                           Stat.At_Ordinal (Both.Element, 2).Benchmark.After = USD (Passive_End (I)),
                           "scenario balances" & I'Image);
            Seen (I) := Stat.Capture_Checks.Alignment_Of (Alone.Element);
            pragma Assert (Seen (I) = Stat.Capture_Checks.Alignment_Of (Both.Element) and
                           (for all J in 1 .. I - 1 => Seen (J) /= Seen (I)), "scenario cost convention" & I'Image);
            Show ("case-d-active" & I'Image, Alone.Element);
            Show ("case-d-paired" & I'Image, Both.Element);
         end;
      end loop;
      pragma Assert (Cost.Factory_Calls (E) = Calls and Monitor.Snapshot = Before and Cost.Identity (E) = Identity,
                     "no scenario rerun");
   end Case_D;

   procedure Reject_Undefined (X : Stat.Source; Name : String) is
   begin
      --  Even a horizon that could avoid the undefined row is rejected.
      for Horizon in 1 .. 2 loop
         declare
            Base : constant Boot.Configuration := Design (Horizon, Policy => Stat.Source_Evidence (X).Stale);
            D : constant Boot.Configuration :=
              (0, 0, 0, Base.Method, 16, Horizon, 1, Base.Seed, 250, Base.Stale, 0, False,
               (1 .. 0 => 1), (1 .. 0 => 1), (1 .. 0 => (Boot.Ruined, 0)));
         begin
            raise Program_Error with "undefined return accepted " & Name & Boot.Identity (Sample (X, D));
         exception
            when Boot.Undefined_Return => null;
         end;
      end loop;
   end Reject_Undefined;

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

   --  The four VALIDATION-013-R2 fixtures: $0.000001 buys ten share quanta at
   --  $10, which round to zero ticks while the close is $0.000001.
   procedure Zero_Passive is
      type Scenario is (Recovers, Terminal, Interior, Final_Only);
      Terms : constant P.Configuration := (Config with delta Starting_Capital => 100, Ceiling => 1000.0);
      Expect : constant array (Scenario, 1 .. 2) of Money.Amount := [[0, 100], [0, 0], [100, 100], [100, 0]];
   begin
      Flat_Market;
      for Kind in Scenario loop
         for D in 1 .. 3 loop
            for I in 30 .. 34 loop
               Gen_Prices (D, 3, I) :=
                 (if (if Kind = Final_Only then D = 3 and I = 34
                      else (D = 2 and (I = 33 or (I = 34 and Kind /= Interior))) or (D = 3 and Kind = Terminal))
                  then 1 else 10_000_000);
            end loop;
         end loop;
         declare
            Name : constant String := "zero " & Kind'Image;
            Run : constant Live.Result := Run_Fixed (Terms);
            Input : aliased constant M.Snapshot := Passive_Fixture ([Key ("P"), Key ("A")]);
            Y : constant Bench.Comparison :=
              Bench.Compare (Run, Input'Access, (B.Allocated_Capital, Key ("P"), 10_000), Terms, 250);
            X : constant Stat.Source := Capture (Y);
         begin
            Check_Path (X, Name & " active", 100, 100, 100);
            Check_Path (X, Name & " passive", 100, Expect (Kind, 1), Expect (Kind, 2), Benchmark => True);
            pragma Assert (Stat.Source_Evidence (X).Undefined = Boolean'Pos (Kind in Recovers | Terminal),
                           "undefined rows " & Name);
            if Kind in Recovers | Terminal then
               Reject_Undefined (X, Name);
            else
               pragma Assert (Kind = Final_Only or Bench.Summary_Of (Y).Releases.Undefined = 1, "interior releases");
               declare
                  E : constant Boot.Result := Sample (X, Design (2));
                  K : constant Boot.Result := Sample (X, Design (2, Block => 2));
                  H : constant Boot.Metrics := Boot.Historical (E);
                  D : constant Stat.Distributions.Summary := Boot.Distribution (E, Boot.Relative_Wealth);
               begin
                  pragma Assert (H (Boot.Ruin).Value = 0.0 and Boot.Frequency_At (E, 2).Occurrences = 0,
                                 "benchmark ruin is not strategy ruin");
                  if Kind = Final_Only then
                     pragma Assert (Near (H (Boot.Benchmark_Return), -1.0) and Near (H (Boot.Excess_Return), 1.0),
                                    "final zero returns");
                     pragma Assert (not H (Boot.Relative_Wealth).Available and not H (Boot.Relative_Return).Available
                                    and not H (Boot.Relative_Drawdown).Available and H (Boot.Mean_Active).Available,
                                    "final zero relatives");
                     pragma Assert (D.Requested = 16 and D.Available = 5 and D.Unavailable = 11, "surviving replicates");
                     --  Relative_Below_One excludes ruined benchmarks; Negative_Excess excludes nothing.
                     pragma Assert (Boot.Frequency_At (E, 6).Valid = 5 and Boot.Frequency_At (E, 6).Unavailable = 11 and
                                    Boot.Frequency_At (E, 6).Occurrences = 0 and Boot.Frequency_At (E, 5).Valid = 16,
                                    "event denominators");
                     pragma Assert (Boot.Distribution (K, Boot.Relative_Wealth).Available = 0 and
                                    Boot.Frequency_At (K, 6).Valid = 0 and Boot.Frequency_At (K, 6).Unavailable = 16 and
                                    not Boot.Frequency_At (K, 6).Fraction.Available, "every block ruined");
                  else
                     pragma Assert (D.Available = 16 and Near (H (Boot.Relative_Wealth), 1.0), "interior zero");
                  end if;
               end;
            end if;
            Show ("zero-" & Kind'Image, X);
         end;
      end loop;
      Generated_Mode := False;
   end Zero_Passive;

   --  Real active accounts: exact ruin, and an 1,001-tick remainder of 1e24.
   procedure Active_Extremes is
      Fee : constant P.Configuration := (Config with delta Commission => (USD (1000), 0));
      Capital : constant Money.Amount := 10 ** 24;
      Tiny : constant P.Configuration :=
        (Config with delta Starting_Capital => Capital, Commission => (Capital - 1_001, 0));
      --  Only the trading candidate is in the grid, so every fold uses it.
      function Captured (Terms : P.Configuration) return Stat.Source is
         Run : constant Live.Result :=
           Live.Run_Fixed (Fixture, Split, 1, Source, Terms, 250, Rules, Goals, Create'Access);
         Input : aliased constant M.Snapshot := Passive_Fixture (A_Only);
      begin
         return Capture (Bench.Compare (Run, Input'Access, Cash_Choice, Terms, 250));
      end Captured;
   begin
      --  Ten shares at $9 plus $10 spend all $100; a sale at $1 pays only its fee.
      for Last_Day in Boolean loop
         Flat_Market;
         declare
            D : constant Positive := (if Last_Day then 3 else 2);
         begin
            for I in Minute loop
               Gen_Prices (D, 1, I) := (if I <= 32 then 9_000_000 else 1_000_000);
               if D = 2 then
                  Gen_Prices (3, 1, I) := 1_000_000;
               end if;
            end loop;
            Gen_Targets (D, 1, 30) := 10;
            Gen_Targets (D, 1, 32) := 0;
         end;
         declare
            X : constant Stat.Source := Captured (Fee);
         begin
            if Last_Day then
               Check_Path (X, "active ruin", USD (10000), USD (10000), 0);
               declare
                  H : constant Boot.Metrics := Boot.Historical (Sample (X, Design (2)));
               begin
                  pragma Assert (H (Boot.Ruin).Value = 1.0 and H (Boot.Total_Return).Value = -1.0 and
                                 H (Boot.Relative_Wealth).Available and H (Boot.Relative_Wealth).Value = 0.0 and
                                 H (Boot.Relative_Drawdown).Value = 1.0, "active ruin");
               end;
            else
               Check_Path (X, "active zero", USD (10000), 0, 0);
               pragma Assert (Stat.Source_Evidence (X).Undefined = 1, "active zero undefined");
               Reject_Undefined (X, "active");
            end if;
         end;
      end loop;
      --  Ten shares at $0.000001 cost 1,000 ticks; one tick of cash remains.
      Flat_Market;
      Gen_Prices := [others => [others => [others => 1]]];
      Gen_Targets (2, 1, 30) := 10;
      declare
         X : constant Stat.Source := Captured (Tiny);
         H : constant Boot.Metrics := Boot.Historical (Sample (X, Design (2)));
      begin
         Check_Path (X, "tiny equity", Capital, 1_001, 1_001);
         pragma Assert (Stat.At_Ordinal (X, 1).Strategy.Change.Value = -1.0 and H (Boot.Total_Return).Value = -1.0 and
                        H (Boot.Ruin).Value = 0.0 and H (Boot.Terminal_Wealth).Value > 0.0,
                        "rounded loss is not ruin");
      end;
      Generated_Mode := False;
      Put_Line ("extremes ok");
   end Active_Extremes;

   procedure Staleness is
      procedure Expect_Stale (Run : Live.Result; Item : access constant Bench.Comparison; Name : String) is
      begin
         declare
            X : constant Stat.Source := (if Item = null then Capture (Run) else Capture (Item.all));
         begin
            raise Program_Error with "stale endpoint accepted " & Name & Stat.Source_Evidence (X).Count'Image;
         end;
      exception
         when Stat.Stale_Source => null;
      end Expect_Stale;
   begin
      for Gap in Last_Gap .. Empty_Day loop
         for Flat in Boolean loop
            Change := Gap;
            Inert := Flat;
            declare
               Name : constant String := Gap'Image & Flat'Image;
               Run : constant Live.Result := Run_Fixed;
               Input : aliased constant M.Snapshot := Passive_Fixture (A_Only);
               Y : aliased constant Bench.Comparison := Bench.Compare (Run, Input'Access, Shares (5.0), Config, 250);
               X : constant Stat.Source := Capture (Run, Stat.Allow_Stale);
               Z : constant Stat.Source := Capture (Y, Stat.Allow_Stale);
               Side : constant Stat.Session_Side := Stat.Session_At (Z, 2).Strategy;
               Other : constant Stat.Session_Side := Stat.Session_At (Z, 2).Benchmark;
               Ends_Stale : constant Boolean := Gap /= Later_Gap;
               Gaps : constant Positive := (if Gap = Empty_Day then 5 else 1);
               Final : constant Integer := (if Gap = Later_Gap then 1210 else 1100);
            begin
               --  Marked at the last close, never dropped, filled or replaced.
               Check_Path (X, Name, USD (10000), (if Flat then USD (10000) else USD (11000)),
                           (if Flat then USD (10000) else USD (Final * 10)));
               Check_Path (Z, Name & " passive", USD (10000), USD (10500), USD (5000 + Final * 5), Benchmark => True);
               pragma Assert (Side.Stale_Held = Boolean'Pos (Ends_Stale and not Flat) and
                              Side.Stale_Flat = Boolean'Pos (Ends_Stale and Flat) and
                              Side.Held_Releases = (if Flat then 0 else Gaps) and
                              Side.Flat_Releases = (if Flat then Gaps else 0) and
                              Side.Minimum_Carried = Boolean'Pos (Gap = Empty_Day), "strategy staleness " & Name);
               pragma Assert (Other.Stale_Held = Boolean'Pos (Ends_Stale) and Other.Held_Releases = Gaps and
                              Other.Stale_Flat = 0, "benchmark staleness " & Name);
               pragma Assert (Stat.Source_Evidence (Z).Strategy_Stale = Boolean'Pos (Ends_Stale and not Flat) and
                              Stat.Source_Evidence (Z).Benchmark_Stale = Boolean'Pos (Ends_Stale) and
                              Stat.Source_Evidence (Z).Either_Stale = Boolean'Pos (Ends_Stale), "stale counts " & Name);
               if Ends_Stale and not Flat then
                  Expect_Stale (Run, null, Name);
               else
                  pragma Assert (Stat.Source_Evidence (Capture (Run)).Strategy_Stale = 0, "fresh or flat " & Name);
               end if;
               if Ends_Stale then
                  Expect_Stale (Run, Y'Access, Name);
               else
                  pragma Assert (Stat.Source_Evidence (Capture (Y)).Either_Stale = 0, "fresh endpoints " & Name);
               end if;
            end;
         end loop;
      end loop;
      Change := Baseline;
      Inert := False;
      Put_Line ("staleness ok");
   end Staleness;

   --  Six evaluations a day in two intervals; the last two carry the next UTC date.
   procedure Overnight_Sessions is
   begin
      Overnight := True;
      Split := (Rolling, 1, 18, 1, 1, 1, 0, 0, Reject);
      declare
         Run : constant Live.Result := Run_Fixed;
         Input : aliased constant M.Snapshot := Passive_Fixture (A_Only);
         X : constant Stat.Source := Capture (Bench.Compare (Run, Input'Access, Shares (5.0), Config, 250));
         Regular : constant Stat.Digest := Stat.Capture_Checks.Alignment_Of (X);
      begin
         Check_Path (Capture (Run), "overnight standalone", USD (10000), USD (11000), USD (12100));
         Check_Path (X, "overnight", USD (10000), USD (11000), USD (12100));
         Check_Path (X, "overnight passive", USD (10000), USD (10500), USD (11050), Benchmark => True);
         pragma Assert (Stat.At_Ordinal (X, 1).Day = Date (2) and Stat.At_Ordinal (X, 1).At_Time = Night (2, 7) and
                        Stat.At_Ordinal (X, 1).At_Time (1 .. 10) = Date (3) and Stat.At_Ordinal (X, 1).Sequence = 6 and
                        Stat.Session_At (X, 2).First_Evaluation = 7 and Stat.Session_At (X, 1).Strategy.Interval = 4,
                        "trading day, not UTC date");
         Overnight := False;
         Split := Case_A_Split;
         pragma Assert (Regular /= Stat.Capture_Checks.Alignment_Of (Capture (Run_Fixed)), "schedule convention");
         Show ("overnight", X);
      end;
   end Overnight_Sessions;

   --  Folds are not sessions, and one session is a valid source.
   procedure Plans is
   begin
      for Kind in Fixed_Holdout .. Expanding loop
         for Testing in Session_Length range 1 .. 2 loop
            Split := (Kind, 1, 15, 1, Testing, Testing, 0, 0, Reject);
            declare
               Run : constant Live.Result := Run_Fixed;
               X : constant Stat.Source := Capture (Run);
               Days : constant Positive := (if Kind = Fixed_Holdout then Positive (Testing) else 2);
            begin
               pragma Assert (Stat.Source_Evidence (X).Count = Days and
                              Live.Count (Run) = (if Testing = 2 or Kind = Fixed_Holdout then 1 else 2),
                              "sessions, not folds");
               pragma Assert (Stat.At_Ordinal (X, Days).Strategy.After = USD (if Days = 1 then 11000 else 12100),
                              "plan equity");
               if Days = 1 then
                  declare
                     H : constant Boot.Metrics := Boot.Historical (Sample (X, Design (1)));
                  begin
                     pragma Assert (Near (H (Boot.Total_Return), 0.1) and not H (Boot.Sample_Variance).Available and
                                    not H (Boot.Annualized_Volatility).Available, "single session");
                  end;
               end if;
            end;
         end loop;
      end loop;
      Split := Case_A_Split;
      Put_Line ("plans ok");
   end Plans;

   procedure Admission is
      Run : constant Live.Result := Run_Fixed;
      Input : aliased constant M.Snapshot := Passive_Fixture (A_Only);
      Y : constant Bench.Comparison := Bench.Compare (Run, Input'Access, Shares (5.0), Config, 250);
      X : constant Stat.Source := Capture (Y, Max => 2);
      Alone : constant Stat.Source := Capture (Run, Max => 2);
      --  Exact charges: 2 rows, 16 replicates of 2 periods, 6 levels, 8 events,
      --  16 * (20 + 1) + 20 * (5 + 3 * 1) = 496 distribution cells.
      Exact : constant Boot.Budget := (2, 16, 2, 32, 6, 8, 16, 496);
      procedure Index_Check (Which : Positive) is
         E : constant Boot.Result := Sample (X, Design (2));
         function Text return String is
           (case Which is when 1 => Stat.At_Ordinal (X, 3).Day, when 2 => Stat.Session_At (X, 3).Label,
                          when 3 => Boot.Replicate (E, 17) (Boot.Ruin).Available'Image,
                          when others => Boot.Frequency_At (E, 9).Valid'Image);
      begin
         raise Program_Error with "invalid ordinal accepted " & Text;
      exception
         when Constraint_Error => null;
      end Index_Check;
   begin
      --  Repeated rejections leave both parents reusable.
      for Max in 0 .. 1 loop
         for Paired in Boolean loop
            begin
               declare
                  Bad : constant Stat.Source := (if Paired then Capture (Y, Max => Max) else Capture (Run, Max => Max));
               begin
                  raise Program_Error with "source count accepted " & Paired'Image & Stat.Source_Evidence (Bad).Count'Image;
               end;
            exception
               when Stat.Limit_Exceeded => null;
            end;
         end loop;
      end loop;
      pragma Assert (Stat.Source_Evidence (Capture (Y)) = Stat.Source_Evidence (X) and
                     Stat.Source_Evidence (Capture (Run)) = Stat.Source_Evidence (Alone), "reuse after rejection");
      declare
         procedure Bad_Origin (Ledger : P.Result) is
            Bad : constant Stat.Source :=
              Stat.Intraday.Capture (Ledger, 250, Stat.Reject_Stale, 2, [1 .. 64 => 'Z']);
         begin
            raise Program_Error with "origin accepted " & Stat.Source_Evidence (Bad).ID;
         end Bad_Origin;
      begin
         Live.Visit_Portfolio (Run, Bad_Origin'Access);
      exception
         when Stat.Invalid_Source => null;
      end;
      pragma Assert (Boot.Identity (Sample (X, Design (2), Exact)) = Boot.Identity (Sample (X, Design (2))),
                     "exact budget");
      for I in 1 .. 9 loop
         declare
            L : Boot.Budget := Exact;
            D : Boot.Configuration := Design (2);
         begin
            case I is
               when 1 => L.Source_Count := 1;
               when 2 => L.Replicates := 15;
               when 3 => L.Horizon := 1;
               when 4 => L.Samples := 31;
               when 5 => L.Levels := 5;
               when 6 => L.Queries := 7;
               when 7 => L.Retained := 15;
               when 8 => L.Distribution_Cells := 495;
               when others =>
                  D.Replicates := Natural'Last;
                  L := (Natural'Last, Natural'Last, Natural'Last, Long_Long_Integer'Last, Natural'Last, Natural'Last,
                        Natural'Last, 20 * Long_Long_Integer (Natural'Last));
            end case;
            declare
               Bad : constant Boot.Result := Sample (X, D, L);
            begin
               raise Program_Error with "budget accepted" & I'Image & Boot.Identity (Bad);
            end;
         exception
            when Stat.Limit_Exceeded => null;
         end;
      end loop;
      for Which in 1 .. 4 loop
         Index_Check (Which);
      end loop;
      --  Daily and array sources carry no intraday diagnostics, and the
      --  overfitting register refuses to align sources of another convention.
      declare
         package Trials renames Stat.Trials;
         Other : constant Stat.Source := Stat.Capture
           (USD (10000), Stamp (2, 30),
            [(Date (2), Stamp (2, 35), USD (11000), False), (Date (3), Stamp (3, 35), USD (12100), False)],
            250, Stat.Reject_Stale, 2);
         A : constant Stat.Digest := [others => 'a'];
         function Trial (Item : Stat.Source) return Trials.Trial is
           (Trials.Own ("rule"), Trials.Own ("1"), Trials.Own ("test"), A, A, A, A, A, A, Trials.Recorded,
            Trials.Sources.To_Holder (Item), Trials.Reports.Empty_Holder);
         function Aligned (L, N : Stat.Source) return Natural is
           (Trials.Counts (Trials.Admit ([Trial (L), Trial (N)], Trials.Subset, 0, Trials.Absolute_Return,
                                         (2, 2, 4))).Executed);
      begin
         pragma Assert (Stat.Session_Count (Other) = 0 and Aligned (Alone, X) = 2, "compatible sources");
         begin
            raise Program_Error with "foreign convention aligned" & Natural'Image (Aligned (Alone, Other));
         exception
            when Stat.Invalid_Source => null;
         end;
      end;
      Put_Line ("admission ok");
   end Admission;

   --  Synthetic paired sources of up to eight sessions.
   type Amounts is array (Positive range <>) of Money.Amount;
   --  Funding, then one equity per session, for each side.
   function Pair (Strategy, Benchmark : Amounts) return Stat.Source is
      function Rows (Side : Amounts) return Perf.Observations is
        ([for I in 1 .. Side'Length - 1 => (Date (I), Stamp (I, 35), Side (Side'First + I), False)]);
   begin
      return Stat.Capture_Paired
        (Strategy (Strategy'First), Benchmark (Benchmark'First), Stamp (1, 30), Rows (Strategy), Rows (Benchmark),
         250, 250, Stat.Reject_Stale, 8);
   end Pair;

   --  Every strict comparison at, just below and just above its threshold.
   --  "Exact" describes the money. Logarithms and exponentials may round either
   --  way by processor and library, so a count is stated only where no rounding
   --  of a few units in the last place can change it. Everywhere else the count
   --  is Free: Check_Events still requires it to match the retained values.
   procedure Boundaries is
      type Tallies is array (1 .. 10) of Integer;
      --  Not stated: rounding decides, and Check_Events recounts it.
      Free : constant Integer := -1;
      All_Valid : constant Tallies := [8 => 0, others => 16];
      None : constant Tallies := [others => 0];

      function Edge (X : Stat.Source; Block : Positive := 1; Replicates : Positive := 16;
                     Seed : Random.Word := 140_014; Retain : Boolean := True) return Boot.Result is
        (Sample (X, (0, 0, 10, (if Block = 1 then Boot.Independent else Boot.Circular_Block), Replicates,
                     Stat.Source_Evidence (X).Count, Block, Seed, 250, Stat.Reject_Stale, 0, Retain,
                     (1 .. 0 => 1), (1 .. 0 => 1), Boundary_Queries), Generated_Limits));
      procedure Expect (Name : String; X : Stat.Source; Hits : Tallies; Valid : Tallies := All_Valid) is
         E : constant Boot.Result := Edge (X);
         --  The same counts without retained replicates.
         Bare : constant Boot.Result := Edge (X, Retain => False);
      begin
         for J in Tallies'Range loop
            declare
               F : constant Boot.Frequency := Boot.Frequency_At (E, J);
               Text : constant String := "boundary " & Name & J'Image;
            begin
               pragma Assert (F.Valid = Valid (J) and F.Unavailable = 16 - Valid (J) and
                              F.Fraction.Available = (Valid (J) > 0), Text & " valid");
               pragma Assert (Hits (J) = Free or else F.Occurrences = Hits (J), Text & " occurrences");
               pragma Assert (Boot.Frequency_At (Bare, J) = F, Text & " retention");
            end;
         end loop;
      end Expect;
      function First_Path (X : Stat.Source) return Boot.Metrics is (Boot.Replicate (Edge (X), 1));

      Two_63 : constant Money.Amount := 2 ** 63;
      Two_64 : constant Money.Amount := 2 ** 64;
      Large : constant Money.Amount := 10 ** 20;
      Huge : constant Money.Amount := 10 ** 24;
   begin
      --  Constant equity: equality satisfies no strict predicate. Return,
      --  excess, active mean and drawdown are 0; both wealths are 1.
      declare
         X : constant Stat.Source := Pair ([100, 100, 100], [100, 100, 100]);
         V : constant Boot.Metrics := First_Path (X);
      begin
         pragma Assert (V (Boot.Total_Return).Value = 0.0 and V (Boot.Excess_Return).Value = 0.0 and
                        V (Boot.Mean_Active).Value = 0.0 and V (Boot.Maximum_Drawdown).Value = 0.0 and
                        V (Boot.Terminal_Wealth).Value = 1.0 and V (Boot.Relative_Wealth).Value = 1.0 and
                        not V (Boot.Alpha).Available, "constant equity");
         Expect ("constant", X, None);
      end;
      --  Equal varying sides: alpha is exactly zero in the 5 mixed paths.
      Expect ("equal sides", Pair ([100, 110, 100], [100, 110, 100]),
              [1 | 3 | 4 | 9 | 10 => Free, others => 0], [8 => 5, others => 16]);
      --  Two losses of 10% against a varying benchmark: beta 0 and alpha -25,
      --  in the same 5 paths. The fraction is 5 of 5, not 5 of 16.
      Expect ("negative alpha", Pair ([100, 90, 81], [100, 110, 110]), [2 => 0, 8 => 5, others => 16],
              [8 => 5, others => 16]);
      --  Relative wealth between 1 - 2**(-60) and 1: a loss of 8 ticks in 2**64
      --  is 1 - 2**(-61), eight representable values from either end. Then the
      --  same loss in one of two sessions, and a gain of 16 ticks, 1 + 2**(-60).
      declare
         Loss : constant Stat.Source := Pair ([Two_64, Two_64 - 8], [Two_64, Two_64]);
         Late : constant Stat.Source := Pair ([Two_64, Two_64, Two_64 - 8], [Two_64, Two_64, Two_64]);
         Gain : constant Stat.Source := Pair ([Two_64, Two_64 + 16], [Two_64, Two_64]);
         Below : constant Boot.Metrics := First_Path (Loss);
         Above : constant Boot.Metrics := First_Path (Gain);
      begin
         for K in Boot.Statistic loop
            if K in Boot.Terminal_Wealth | Boot.Relative_Wealth then
               pragma Assert (Below (K).Value > 1.0 - 2.0 ** (-60) and Below (K).Value < 1.0,
                              "just below one " & K'Image & " observed " & Text_Of (Below (K)));
               pragma Assert (Above (K).Value > 1.0 and Above (K).Value < 1.0 + 2.0 ** (-59),
                              "just above one " & K'Image & " observed " & Text_Of (Above (K)));
            end if;
         end loop;
         Expect ("just below", Loss, [2 | 3 | 4 | 8 => 0, others => 16]);
         --  5 of the 16 paths repeat the flat session.
         Expect ("just below late", Late, [2 | 3 | 4 | 8 => 0, others => 11]);
         Expect ("just above", Gain, None);
      end;
      --  One tick in 2**64 or 2**63 is the neighbor of 1.0, and a loss of 1E-24
      --  is less than its distance. The return keeps its sign; the wealth may
      --  round to 1.0 or to a neighbor.
      declare
         Under : constant Stat.Source := Pair ([Two_64, Two_64 - 1], [Two_64, Two_64]);
         Over : constant Stat.Source := Pair ([Two_63, Two_63 + 1], [Two_63, Two_63]);
         Tiny : constant Stat.Source := Pair ([Huge, Huge - 1], [Huge, Huge]);
      begin
         for K in Boot.Statistic loop
            if K in Boot.Terminal_Wealth | Boot.Relative_Wealth then
               Check_Near (First_Path (Under), K, 1.0, "neighbor below");
               Check_Near (First_Path (Over), K, 1.0, "neighbor above");
               Check_Near (First_Path (Tiny), K, 1.0, "rounded wealth");
            end if;
         end loop;
         Expect ("neighbor below", Under, [2 | 3 | 4 | 8 => 0, 6 | 10 => Free, others => 16]);
         Expect ("neighbor above", Over, [6 | 10 => Free, others => 0]);
         Expect ("rounded wealth", Tiny, [1 | 5 | 7 | 9 => 16, 6 | 10 => Free, others => 0]);
      end;
      --  1E-17 on either side of the 17% drawdown and 87% wealth thresholds.
      Expect ("drawdown above", Pair ([Large, Large / 100 * 83 - 1_000], [Large, Large]),
              [2 | 8 => 0, others => 16]);
      Expect ("drawdown below", Pair ([Large, Large / 100 * 83 + 1_000], [Large, Large]),
              [2 | 3 | 8 => 0, others => 16]);
      Expect ("wealth below", Pair ([Large, Large / 100 * 87 - 1_000], [Large, Large]),
              [2 | 3 | 8 => 0, others => 16]);
      Expect ("wealth above", Pair ([Large, Large / 100 * 87 + 1_000], [Large, Large]),
              [2 | 3 | 4 | 8 => 0, others => 16]);
      --  On the thresholds exactly, rounding may decide either way.
      Expect ("drawdown at", Pair ([100, 83], [100, 100]), [2 | 8 => 0, 3 => Free, others => 16]);
      Expect ("wealth at", Pair ([100, 87], [100, 100]), [2 | 3 | 8 => 0, 4 => Free, others => 16]);
      --  Zero equity. A ruined benchmark leaves no valid relative wealth.
      Expect ("strategy zero", Pair ([100, 0], [100, 100]), [8 => 0, others => 16]);
      Expect ("benchmark zero", Pair ([100, 100], [100, 0]), None, [6 | 8 => 0, others => 16]);
      Expect ("both zero", Pair ([100, 0], [100, 0]), [5 | 6 | 7 | 8 => 0, others => 16], [6 | 8 => 0, others => 16]);
      --  The benchmark survives only the 5 paths that repeat session 1. All 5
      --  end below it, so the fraction is 5 of 5, not 5 of 16.
      Expect ("surviving losses", Pair ([100, 90, 80], [100, 110, 0]), [2 => 0, 5 | 6 | 7 | 8 => 5, others => 16],
              [6 | 8 => 5, others => 16]);
      --  Active returns 2/7, 1/7 and -3/7, or 3/7, 3/7 and -6/7, have mean 0.
      --  Rounding may leave either sign, and Check_Events counts what it left.
      declare
         Flat : constant Amounts := [343, 343, 343, 343];
      begin
         Check_Near (Boot.Historical (Edge (Pair ([343, 441, 504, 288], Flat), Block => 3)), Boot.Mean_Active, 0.0,
                     "canceled active mean");
         Check_Near (Boot.Historical (Edge (Pair ([343, 490, 700, 100], Flat), Block => 3)), Boot.Mean_Active, 0.0,
                     "canceled active mean");
      end;
      --  Oracle case 701. Session 1 lowers the benchmark by 3.6%; sessions 2 and
      --  4 raise it by 18.9% and session 3 undoes one of them. Relative wealth is
      --  therefore below 1 exactly when 2 and 4 outnumber 3, and exactly 1 when
      --  they balance without session 1, as in path 4, 3, 3, 4. Only there may
      --  rounding decide, and the count must follow the value it produced.
      declare
         Flat : constant Money.Amount := 10_000_370_000;
         Low : constant Money.Amount := 9_641_933_266;
         High : constant Money.Amount := 11_462_382_740;
         Seed : constant Random.Word := 1_566_713_321;
         E : constant Boot.Result :=
           Edge (Pair ([Flat, Flat, Flat, Flat, Flat], [Flat, Low, High, Low, High]), Replicates => 32, Seed => Seed);
         F : constant Boot.Frequency := Boot.Frequency_At (E, 6);
         Root : Random.Generator := Random.Initialize (Seed);
         Below, Ties, Rounded_Below : Natural := 0;
      begin
         for J in 1 .. 32 loop
            declare
               Name : constant String := "case 701 path" & J'Image;
               V : constant Boot.Metrics := Boot.Replicate (E, J);
               Wealth : Perf.Metric renames V (Boot.Relative_Wealth);
               Stream : Random.Generator := Random.Initialize (Random.Next_Word (Root));
               Path : Boot.Indices (1 .. 4);
               Falls, Rises : Natural := 0;
               Net : Integer := 0;
            begin
               Boot.Generate (Stream, Boot.Independent, 4, 1, Path);
               pragma Assert (J /= 3 or else Path = [4, 3, 3, 4], "case 701 path");
               for I of Path loop
                  Falls := Falls + Boolean'Pos (I = 1);
                  Rises := Rises + Boolean'Pos (I in 2 | 4);
                  Net := Net + (case I is when 1 => 0, when 3 => -1, when others => 1);
               end loop;
               Check_Near (V, Boot.Relative_Wealth, (Perf.Ratio (Flat) / Perf.Ratio (Low)) ** Falls *
                                                    (Perf.Ratio (Low) / Perf.Ratio (High)) ** Net, Name);
               if Net = 0 and Falls = 0 then
                  pragma Assert (Rises = 2, Name & " balance");
                  Check_Near (V, Boot.Relative_Wealth, 1.0, Name);
                  Check_Near (V, Boot.Relative_Return, 0.0, Name);
                  Check_Near (V, Boot.Excess_Return, 0.0, Name);
                  Ties := Ties + 1;
                  Rounded_Below := Rounded_Below + Boolean'Pos (Wealth.Value < 1.0);
               else
                  pragma Assert ((if Net > 0 then Wealth.Value < 1.0 else Wealth.Value > 1.0),
                                 Name & " side observed " & Text_Of (Wealth));
                  Below := Below + Boolean'Pos (Net > 0);
               end if;
            end;
         end loop;
         pragma Assert (Below = 18 and Ties = 2, "case 701 exact paths");
         pragma Assert (F.Occurrences = Below + Rounded_Below and F.Valid = 32 and F.Unavailable = 0,
                        "case 701 count" & F.Occurrences'Image & " expected" & Integer'Image (Below + Rounded_Below));
      end;
      Put_Line ("boundaries ok");
   end Boundaries;

   procedure Num (Value : Long_Long_Integer) is
   begin
      Put (" " & Value'Image);
   end Num;
   procedure Num (Value : Natural) is
   begin
      Num (Long_Long_Integer (Value));
   end Num;
   procedure Cash (Value : Money.Amount) is
   begin
      Put (" " & Value'Image);
   end Cash;
   procedure Metric (V : Perf.Metric) is
   begin
      Put (" " & Text_Of (V));
   end Metric;
   procedure Metrics (Tag : String; V : Boot.Metrics) is
   begin
      Put (Tag);
      for K in Boot.Statistic loop
         Metric (V (K));
      end loop;
      New_Line;
   end Metrics;

   --  The oracle judges the counts, so nothing is asserted about them here.
   procedure Report (Tag : String; E : Boot.Result) is
      D : constant Boot.Configuration := Boot.Settings_Of (E);
   begin
      Put_Line (Tag & " " & Boot.Index_Identity (E) & " " & Boot.Identity (E));
      Metrics ("HIST", Boot.Historical (E));
      if D.Retain_Replicates then
         for J in 1 .. D.Replicates loop
            Metrics ("PATH", Boot.Replicate (E, J));
         end loop;
      end if;
      for K in Boot.Statistic loop
         declare
            Q : constant Stat.Distributions.Summary := Boot.Distribution (E, K);
         begin
            Put ("DIST");
            Num (Q.Requested);
            Num (Q.Available);
            Num (Q.Unavailable);
            Num (Natural'(Boolean'Pos (Q.Insufficient)));
            Metric (Q.Minimum);
            Metric (Q.Maximum);
            Metric (Q.Mean);
            Metric (Q.Median);
            Metric (Q.Sample_Deviation);
            for L in 1 .. D.Percentile_Count loop
               Metric (Boot.Percentile (E, K, L));
            end loop;
            for L in 1 .. D.Confidence_Count loop
               Metric (Boot.Interval (E, K, L).Lower);
               Metric (Boot.Interval (E, K, L).Upper);
            end loop;
            New_Line;
         end;
      end loop;
      for J in 1 .. D.Query_Count loop
         Put ("FREQ");
         Num (Boot.Frequency_At (E, J).Occurrences);
         Num (Boot.Frequency_At (E, J).Valid);
         Num (Boot.Frequency_At (E, J).Unavailable);
         Metric (Boot.Frequency_At (E, J).Fraction);
         New_Line;
      end loop;
   end Report;

   --  One generated case per input line: the VALIDATION-013 generated-v2
   --  integers (plan, lag, strategy, costs, passive policy, days), preceded by
   --  stale policy, method, block, horizon, replicates, seed, coverage, retain.
   --  Output: one outcome word, or one record per capture (standalone, then
   --  paired). minute_statistics_oracle.py documents and validates the layout.
   procedure Generated is
      function Get return Integer is
         Value : Integer;
      begin
         Ada.Integer_Text_IO.Get (Value);
         return Value;
      end Get;
      procedure Emit (Tag : String; X : Stat.Source; D : Boot.Configuration; Parent, Origin : String) is
         I : constant Stat.Evidence := Stat.Source_Evidence (X);
         procedure Side (V : Stat.Period_Return; T : Stat.Session_Side) is
         begin
            Cash (V.Before);
            Cash (V.After);
            Metric (V.Change);
            Num (V.Stale_Marks);
            Num (T.Sequence);
            Num (T.Interval);
            Num (T.Stale_Held);
            Num (T.Stale_Flat);
            Num (T.Held_Releases);
            Num (T.Flat_Releases);
            Num (T.Minimum_Carried);
         end Side;
      begin
         --  Upstream digests come from the parents' own interfaces.
         Put (Tag & " " & Parent & " " & Origin & " " & I.Parent & " " & I.Origin & " " & I.ID & " " &
              Stat.Capture_Checks.Alignment_Of (X) & " " & I.Funding);
         Num (I.Count);
         Num (I.Periods);
         Num (I.Strategy_Stale);
         Num (I.Benchmark_Stale);
         Num (I.Either_Stale);
         Num (I.Undefined);
         New_Line;
         for J in 1 .. I.Count loop
            declare
               Row : constant Stat.Observation := Stat.At_Ordinal (X, J);
               G : constant Stat.Session_Evidence := Stat.Session_At (X, J);
            begin
               Put ("ROW " & Row.Day & " " & Row.At_Time & " " & G.Label);
               Num (Row.Ordinal);
               Num (Row.Sequence);
               Num (G.First_Evaluation);
               Num (G.Last_Evaluation);
               Side (Row.Strategy, G.Strategy);
               if Row.Paired then
                  Side (Row.Benchmark, G.Benchmark);
               end if;
               New_Line;
            end;
         end loop;
         declare
            E : constant Boot.Result := Boot.Run (X, D, Generated_Limits);
         begin
            Report ("RUN", E);
            if not D.Retain_Replicates then
               Report ("TWIN", Boot.Run (X, With_Replicates (D), Generated_Limits));
            end if;
         end;
         Put_Line ("END");
      exception
         when Boot.Undefined_Return => Put_Line ("UNDEFINED");
      end Emit;

      Policy : constant Stat.Stale_Policy := Stat.Stale_Policy'Val (Get);
      Method : constant Boot.Sampling_Method := Boot.Sampling_Method'Val (Get);
      Block : constant Positive := Get;
      Horizon : constant Positive := Get;
      Replicates : constant Positive := Get;
      Seed : constant Random.Word := Random.Word (Get);
      Coverage : constant Boot.Basis_Points := Get;
      Retain : constant Boolean := Get = 1;
      Kind : constant Market.Validation.Windows.Mode := Market.Validation.Windows.Mode'Val (Get);
      Training : constant Session_Length := Session_Length (Get);
      Testing : constant Session_Length := Session_Length (Get);
      Warm : constant Session_Count := Session_Count (Get);
      Short : constant Incomplete_Policy := Incomplete_Policy'Val (Get);
      Aware : Boolean;
      Minimum : Integer;
      Total : Natural := 0;
   begin
      Gen_Lag := Get;
      Aware := Get = 1;
      Width_Mode := Get;
      Gen_Threshold := Get;
      Minimum := Get;
      Gen_Days := Get;
      declare
         Fee : constant Natural := Get;
         Rate : constant Natural := Get;
         Slip : constant Natural := Get;
         Passive_Mode : constant Natural := Get;
         Value : constant Natural := Get;
         Passive_Warm : constant Natural := Get;
         Passive_Lag : constant Natural := Get;
         Capital : constant Natural := Get;
         Terms : constant P.Configuration :=
           (Config with delta Commission => (USD (Fee), Rate), Slippage => Slip, Ceiling => 1000.0,
                              Starting_Capital => Money.Amount (Capital) * 100);
         Choice : constant B.Definition :=
           (case Passive_Mode is when 0 => Cash_Choice, when 1 => Shares (S.Quantity (Value), "P"),
                                 when others => (B.Allocated_Capital, Key ("P"), Value));
      begin
         for D in 1 .. Gen_Days loop
            Gen_Length (D) := Get;
            Total := Total + Gen_Length (D);
            for I in 30 .. 29 + Gen_Length (D) loop
               Gen_Targets (D, 1, I) := Get;
               Gen_Targets (D, 2, I) := Get;
               for Slot in 1 .. 3 loop
                  Gen_Prices (D, Slot, I) := Get;
               end loop;
            end loop;
         end loop;
         Split := (Kind, 1, Total, Training, Testing, Testing, 0, Warm, Short);
         declare
            Input : constant M.Snapshot := Fixture;
            Criteria : Filters := Rules;
            function Run return Live.Result is
              (if Aware then Live.Run_Account (Input, Split, 2, Source, Terms, 250, Criteria, Goals,
                                               Account_Factory'Access)
               else Live.Run_Fixed (Input, Split, 2, Source, Terms, 250, Criteria, Goals, Create'Access));
         begin
            Criteria (Net_Profit) := (Maximize, (Monetary, Exact_Money (Minimum) * Money.Scale));
            declare
               V : constant Live.Result := Run;
               First, Last : Positive := 1;
               Trace : Stat.Digest;
               procedure Ledger (L : P.Result) is
                  Hash : GNAT.SHA256.Context := GNAT.SHA256.Initial_Context;
                  procedure Append (Bytes : String) is
                  begin
                     GNAT.SHA256.Update (Hash, Bytes);
                  end Append;
               begin
                  First := Positive'Value (P.Valuation_At (L, 1).Timing.Day (9 .. 10));
                  Last := Positive'Value (P.Valuation_At (L, P.Valuation_Count (L)).Timing.Day (9 .. 10));
                  P.Write_Trace (L, Append'Access);
                  Trace := GNAT.SHA256.Digest (Hash);
               end Ledger;
               function Setup (Count : Positive) return Boot.Configuration is
                  Same : constant Natural := Boolean'Pos (Horizon = Count);
               begin
                  return (Same, 5, 10, Method, Replicates, Horizon, Positive'Min (Block, Count), Seed, 250, Policy,
                          Coverage, Retain, (1 .. Same => 9_499), (0, 250, 5_000, 9_500, 10_000), Boundary_Queries);
               end Setup;
            begin
               Live.Visit_Portfolio (V, Ledger'Access);
               begin
                  declare
                     X : constant Stat.Source := Active_Sources.Capture (V, Policy, 8);
                  begin
                     Emit ("ACTIVE", X, Setup (Stat.Source_Evidence (X).Count), Trace, Live.Identity (V));
                  end;
               exception
                  when Stat.Stale_Source => Put_Line ("STALE");
               end;
               declare
                  Passive_Input : aliased constant M.Snapshot := Passive_Fixture
                    ([Key ("P"), Key ("A")], First, Natural'Min (Passive_Warm, First - 1), Passive_Lag, Last);
                  Y : constant Bench.Comparison := Bench.Compare (V, Passive_Input'Access, Choice, Terms, 250);
               begin
                  declare
                     X : constant Stat.Source := Paired_Sources.Capture (Y, Policy, 8);
                  begin
                     Emit ("PAIRED", X, Setup (Stat.Source_Evidence (X).Count), Bench.Financial_ID (Y),
                           Bench.Identity (Y));
                  end;
               exception
                  when Stat.Stale_Source => Put_Line ("STALE");
               end;
            end;
         end;
      end;
   exception
      when Market.Validation.Invalid_Plan => Put_Line ("invalid");
      when Live.Selection_Failure => Put_Line ("selection");
   end Generated;

   --  One synthetic paired source per input line: retain, replicates, seed and
   --  session count, then funding and the equities of each side, in ticks.
   procedure Supplemental is
      package Amount_IO is new Integer_IO (Money.Amount);
      function Get return Integer is
         Value : Integer;
      begin
         Ada.Integer_Text_IO.Get (Value);
         return Value;
      end Get;
      Retain : constant Boolean := Get = 1;
      Replicates : constant Positive := Get;
      Seed : constant Random.Word := Random.Word (Get);
      Count : constant Positive := Get;
      function Read return Amounts is
      begin
         return Side : Amounts (1 .. Count + 1) do
            for V of Side loop
               Amount_IO.Get (V);
            end loop;
         end return;
      end Read;
      Strategy : constant Amounts := Read;
      Benchmark : constant Amounts := Read;
      X : constant Stat.Source := Pair (Strategy, Benchmark);
      type Stat_Sides is array (1 .. 2) of Stat.Period_Return;
      D : constant Boot.Configuration :=
        (1, 5, 10, Boot.Independent, Replicates, Count, 1, Seed, 250, Stat.Reject_Stale, 0, Retain,
         (1 => 9_499), (0, 250, 5_000, 9_500, 10_000), Boundary_Queries);
   begin
      Put ("FIXTURE " & Stat.Source_Evidence (X).ID);
      Num (Stat.Source_Evidence (X).Count);
      New_Line;
      for J in 1 .. Count loop
         declare
            Row : constant Stat.Observation := Stat.At_Ordinal (X, J);
         begin
            Put ("ROW " & Row.Day & " " & Row.At_Time);
            for V of Stat_Sides'(Row.Strategy, Row.Benchmark) loop
               Cash (V.Before);
               Cash (V.After);
               Metric (V.Change);
            end loop;
            New_Line;
         end;
      end loop;
      Report ("RUN", Boot.Run (X, D, Generated_Limits));
      if not Retain then
         Report ("TWIN", Boot.Run (X, With_Replicates (D), Generated_Limits));
      end if;
      Put_Line ("END");
   end Supplemental;

begin
   --  The oracle validates printed values against exactly this format.
   pragma Assert (Perf.Ratio'Machine_Radix = 2 and Perf.Ratio'Machine_Mantissa = 64 and
                  Perf.Ratio'Machine_Emax = 16_384 and Perf.Ratio'Machine_Emin = -16_381 and Perf.Ratio'Denorm,
                  "extended format");
   if Ada.Command_Line.Argument_Count = 1 and then Ada.Command_Line.Argument (1) in "generated" | "supplemental" then
      Generated_Mode := Ada.Command_Line.Argument (1) = "generated";
      while not End_Of_File loop
         if Generated_Mode then
            Generated;
         else
            Supplemental;
         end if;
         Skip_Line;
      end loop;
      Put_Line ("COMPLETE");
      return;
   end if;
   Case_A;
   Sampling;
   Case_C;
   Admission;
   Plans;
   Staleness;
   Overnight_Sessions;
   Zero_Passive;
   Active_Extremes;
   --  After the simulated zero-equity cases, whose checks name their faults.
   Boundaries;
   Account_Mode := True;
   Case_B;
   Sizing := True;
   Case_D;
   Put_Line ("minute statistics: all checks passed");
end Test_Minute_Statistics;
