--  SPDX-License-Identifier: Apache-2.0

--  Run test_optimization_minute without arguments (docs/intraday-optimization.md).
--  Invented prices only. Exit 0 on success; errors propagate.
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Ada.Exceptions;
with Ada.Finalization;
with Ada.Command_Line;
with Market.Bars;
with Market.Optimization.Intraday_Sweeps;
with Market.Backtest.Intraday.Performance.Relative;
with Market.Collection.Intraday;
with Market.Backtest.Intraday.Portfolios;
with Market.Backtest.Money;
with Market.Replay.Intraday;
with Market.Storage;
with Market.Strategies.Intraday;

procedure Test_Optimization_Minute is
   Day : constant String := "2024-01-02";
   function Stamp (Minute : Positive) return Market.Collection.Timestamp is
     (Day & "T14:" & Minute'Image (2 .. 3) & ":00Z");
   function Key (Name : String) return Market.Storage.Series is
     (Market.Bars.Synthetic, To_Unbounded_String (Name), Market.Bars.Synthetic_Feed,
      Market.Bars.Raw, To_Unbounded_String ("1Min"), To_Unbounded_String ("USD"),
      To_Unbounded_String (Day));

   procedure Read
     (Series : Market.Storage.Series; First, Last : Market.Collection.Timestamp; Limit : Positive;
      Visit : not null access procedure (Actual : Market.Storage.Series; Item : Market.Bars.Bar))
   is
      --  Zero marks a gap in this fixture only; never send it as a bar.
      type Prices is array (29 .. 35) of Market.Bars.Price;
      Opens : constant Prices := [10.0, 10.0, 1.0, 11.0, 0.0, 10.0, 9.0];
      Closes : constant Prices := [10.0, 10.0, 10.0, 11.0, 0.0, 12.0, 13.0];
      use Market.Bars;
      Sent : Natural := 0;
   begin
      for I in Opens'Range loop
         if Opens (I) /= 0.0 and then Stamp (I) >= First and then Stamp (I) <= Last then
            declare
               P : constant Market.Bars.Price := Opens (I);
            begin
               Visit (Series, Market.Bars.Create (To_String (Series.Symbol), Stamp (I),
                      P, Price'Max (P, Closes (I)), Price'Min (P, Closes (I)), Closes (I),
                      1.0, Series.Provider, Series.Feed, Series.Adjustment));
               Sent := Sent + 1;
               exit when Sent = Limit;
            end;
         end if;
      end loop;
   end Read;

   type Choice is record
      Shares, Signal : Positive;
   end record;
   type Sizes is array (Integer range <>) of Positive;
   package O renames Market.Optimization;
   package P renames Market.Backtest.Intraday.Portfolios;
   package Perf renames Market.Backtest.Intraday.Performance;
   package Money renames Market.Backtest.Money;
   use type Money.Amount, Perf.Ratio, P.Configuration;
   type Mode is (Normal, Empty, Scalar, None, Duplicate, Invalid, Bad_Field, Repeated, Duplicate_Name,
                 Swap, Maximum, Over, Unloaded, Unfunded, Factory, Starting, Processing, Finishing, Both);
   Test : Mode := Normal;
   Config : constant P.Configuration :=
     (100 * Money.Scale, 10.0, (Money.Scale, 0), 0, P.Cash_Constrained_Next_Eligible_Minute_Open);
   Original : P.Configuration := Config;
   Funding_Leak : exception;
   Built : Natural := 0;
   function Shape (Values : Sizes) return O.Extents is
   begin
      Original.Starting_Capital := 1;
      case Test is
         when Maximum | Over => return [4 => 4096, 5 .. 19 => 1];
         when Empty => return [0, 2];
         when Scalar => return [];
         when Swap => return [2, Values'Length];
         when others => return [4 => Values'Length, 5 => 2];
      end case;
   end Shape;
   function Field (Values : Sizes; Axis : Positive; Index : Natural) return String is
     (if Test = Bad_Field then "bad" & ASCII.LF
      elsif Test in Maximum | Over then
        (if Index = 0 then Axis'Image else Index'Image)
      elsif Test = Repeated and Index > 0 then "same"
      elsif Index = 0 and Test = Duplicate_Name then "same"
      elsif Index = 0 then (if (Axis = 1) xor (Test = Swap) then "shares" else "signal")
      elsif (Axis = 1) xor (Test = Swap) then Values (Values'First + Index - 1)'Image else Index'Image);
   function Build (Values : Sizes; Indices : O.Coordinates) return Choice is
   begin
      Built := Built + 1;
      if Test in Maximum | Over then
         return (Indices (1), 1);
      end if;
      if Test = Scalar or else (Test = Duplicate and Built = 6) then
         return (3, 1);
      elsif Test = Swap then
         return (Values (Values'First + Indices (2) - 1), Indices (1));
      end if;
      return (Values (Values'First + Indices (1) - 1), Indices (2));
   end Build;
   function Encode (Item : Choice) return String is
     (if Test = Invalid and Built = 6 then (1 .. 513 => 'x') else Item.Shares'Image & Item.Signal'Image);
   function Admit (Item : Choice; Settings : P.Configuration) return Boolean is
     (Test not in None | Maximum | Over and Item /= (3, 2));
   package Sweep is new Market.Optimization.Intraday_Sweeps
     (Choice, Sizes, Shape, Field, Build, Encode, Admit);

   Factories, Starts, Calls, Finishes : Natural := 0;
   Finalized : Natural := 0;
   type Guard is new Ada.Finalization.Limited_Controlled with null record;
   overriding procedure Finalize (Self : in out Guard) is
   begin
      Finalized := Finalized + 1;
   end Finalize;
   type Rule is limited new Market.Strategies.Intraday.Strategy with record
      Life : Guard;
      Pick : Choice;
   end record;
   overriding procedure Start (Self : in out Rule);
   overriding procedure On_Release
     (Self : in out Rule; Batch : Market.Replay.Intraday.Batch;
      Decisions : in out Market.Strategies.Intraday.Decision_Set);
   overriding procedure Finish (Self : in out Rule; Outcome : Market.Strategies.Run_Outcome);
   overriding procedure Start (Self : in out Rule) is
   begin
      Starts := Starts + 1;
      if Test = Starting and Factories = 2 then
         raise Constraint_Error with "secret";
      end if;
   end Start;
   overriding procedure On_Release
     (Self : in out Rule; Batch : Market.Replay.Intraday.Batch;
      Decisions : in out Market.Strategies.Intraday.Decision_Set) is
   begin
      Calls := Calls + 1;
      if Test in Processing | Both and Factories = 2 then
         raise Constraint_Error with "secret";
      end if;
      if Market.Replay.Intraday.Information (Batch).Sequence = Self.Pick.Signal + 1 then
         Market.Strategies.Intraday.Set_Target
           (Decisions, 1, Market.Replay.Intraday.Key_At (Batch, 1), Market.Strategies.Quantity (Self.Pick.Shares));
      end if;
   end On_Release;
   overriding procedure Finish (Self : in out Rule; Outcome : Market.Strategies.Run_Outcome) is
      use Market.Strategies;
   begin
      Finishes := Finishes + 1;
      if Factories = 2 and Test = Both then
         raise Program_Error with "cleanup";
      elsif Factories = 2 and Test = Finishing then
         raise Constraint_Error with "secret";
      end if;
   end Finish;

   function Run (Work : Natural := 42; Cells : Natural := 35; Capture : Boolean := True;
                 Values : Sizes := [-2 => 3, -1 => 6, 0 => 10];
                 Candidates : Natural := 6) return Sweep.Experiment is
      Spans : Market.Collection.Intraday.Interval_Lists.Vector;
      Input : aliased Market.Replay.Intraday.Snapshot;

      function Create (Item : Choice; Finance : Market.Backtest.Intraday.Portfolios.Configuration)
                       return Market.Strategies.Intraday.Strategy'Class is
      begin
         if Finance /= Config then
            raise Funding_Leak;
         end if;
         Factories := Factories + 1;
         if Test = Factory and Factories = 2 then
            raise Constraint_Error with "secret";
         end if;
         return R : Rule do
            R.Pick := Item;
         end return;
      end Create;
   begin
      Factories := 0;
      Built := 0;
      Starts := 0;
      Finishes := 0;
      Finalized := 0;
      Calls := 0;
      Original := Config;
      if Test in Maximum | Over then
         declare
            Keys : Market.Replay.Series_List (4 .. 35);
            Last : constant String := Day & (if Test = Maximum then "T02:07:00Z" else "T02:08:00Z");
         begin
            for I in Keys'Range loop
               Keys (I) := Key ("S" & Integer'Image (I + 100) (2 .. 4));
            end loop;
            Spans.Append (Market.Collection.Intraday.Interval'
                          (Day, Day & "T00:00:00Z", Day & "T02:09:00Z"));
            Market.Replay.Intraday.Admit
              (Input, (Day & "T00:00:00Z", Day & "T00:00:00Z", Last, 0,
                       Day & "T02:09:00Z", Market.Replay.Allow_Missing),
               Market.Collection.Intraday.Create ("demo", "UTC", Day, Day, Spans), Keys, Read'Access);
         end;
         return Sweep.Run_Fixed
           (Values, (To_Unbounded_String (String'(1 .. 512 => 'x')),
                     To_Unbounded_String ("1"), To_Unbounded_String ("none")),
            (4096, Work), Input'Access, Original, 250, Create'Access, Capture => (True, 0));
      end if;
      if Test = Unfunded then
         Original.Starting_Capital := 0;
      end if;
      if Test /= Unloaded then
         Spans.Append (Market.Collection.Intraday.Interval'(Day, Stamp (29), Stamp (36)));
         Market.Replay.Intraday.Admit
           (Input, (Stamp (29), Stamp (30), Stamp (35), 0, Stamp (36), Market.Replay.Allow_Missing),
            Market.Collection.Intraday.Create ("demo", "UTC", Day, Day, Spans), [Key ("A")], Read'Access);
      end if;
      return Sweep.Run_Fixed
        (Values, (To_Unbounded_String ("once"), To_Unbounded_String ("1"), To_Unbounded_String ("omit-3-2")),
         (Candidates, Work), Input'Access, Original, 250, Create'Access, not Capture, (Capture, Cells));
   end Run;

   procedure Reject (Work, Cells : Natural; Reason : String; Candidates : Natural := 6) is
   begin
      declare
         E : constant Sweep.Experiment := Run (Work, Cells, Candidates => Candidates);
      begin
         raise Program_Error with Reason;
      end;
   exception
      when O.Limit_Exceeded =>
         pragma Assert (Factories = 0 and (Work >= 42 or Built = 0), Reason);
   end Reject;

   procedure Fault is
   begin
      declare
         E : constant Sweep.Experiment := Run;
      begin
         raise Program_Error with "unexpected success";
      end;
   exception
      when Market.Replay.Not_Admitted =>
         pragma Assert (Test = Unloaded and Factories = 0 and Built = 0);
      when Market.Backtest.Invalid_Configuration =>
         pragma Assert (Test = Unfunded and Factories = 0 and Built = 0);
      when Sweep.Invalid_Definition =>
         pragma Assert (Test in Duplicate .. Duplicate_Name and Factories = 0);
      when F : Sweep.Candidate_Failure =>
         pragma Assert (Test in Factory .. Both or Ada.Command_Line.Argument_Count > 0);
         pragma Assert (Ada.Exceptions.Exception_Message (F) =
           "execution ordinal=3 cause=CONSTRAINT_ERROR", "original cause");
         pragma Assert (Factories = 2 and Starts = (if Test = Factory then 1 else 2)
                        and Finishes = Starts and Finalized = Starts, "cleanup");
   end Fault;

   procedure Check is
      E : constant Sweep.Experiment := Run;
      type Table is array (1 .. 6, 1 .. 6) of Natural;
      Paths : constant Table := [[100,96,99,99,102,105], [0,0,0,0,0,0], [100,93,99,99,105,111],
                                 [100,100,100,105,111,117], [100,100,100,100,129,139], [100,100,100,100,129,139]];
      Shares : constant Sizes (1 .. 6) := [3,3,6,6,10,10];
      Rate : constant Perf.Summary := Sweep.Outcome_At (E, 3).Performance;
   begin
      pragma Assert (Sweep.Candidate_At (E, 1).Settings = (3, 1), "Cartesian");
      pragma Assert (Factories = 5 and Calls = 35 and Starts = 5 and Finishes = 5 and Finalized = 5, "once");
      pragma Assert (Sweep.Count (E) = 6 and Sweep.Excluded (E) = 1 and Sweep.Completed (E) = 5);
      pragma Assert (Sweep.Finance_Of (E) = Config and Original /= Config, "settings");
      pragma Assert (abs (Rate.Releases.Maximum_Drawdown.Magnitude - 0.07) < 1.0E-15
                     and Rate.Sessions.Maximum_Drawdown.Magnitude = 0.0, "clocks");
      Put_Line (Sweep.Replay_ID (E) & " " & Sweep.Definition_ID (E) & " " & Sweep.Result_ID (E));
      for N in 1 .. 6 loop
         declare
            Row : constant Sweep.Candidate := Sweep.Candidate_At (E, N);
         begin
            pragma Assert (Row.Settings = (Shares (N), 2 - N mod 2), "Cartesian");
            Put (Row.Parameter_ID & " " & Row.Configuration_ID);
            if N /= 2 then
               Put (" " & Row.Result.Trace & " " & Row.Result.Identity);
               pragma Assert (Sweep.Mark_Count (E, N) = 6);
               for J in 1 .. 6 loop
                  declare
                     V : constant Sweep.Mark := Sweep.Mark_At (E, N, J);
                  begin
                     pragma Assert (V.Equity = Money.Amount (Paths (N, J)) * Money.Scale, "fresh funding");
                     pragma Assert (V.Stale_Held = Boolean'Pos (J = 4 and N < 5) and
                                    V.Stale_Flat = Boolean'Pos (J = 4 and N >= 5), "stale");
                  end;
               end loop;
            else
               pragma Assert (not Row.Result.Executed and Sweep.Mark_Count (E, N) = 0);
            end if;
            New_Line;
         end;
      end loop;
      pragma Assert (Sweep.Outcome_At (E, 5).Trace /= Sweep.Outcome_At (E, 6).Trace);
      declare
         Plain : constant Sweep.Experiment := Run (Capture => False);
      begin
         pragma Assert (Sweep.Result_ID (Plain) = Sweep.Result_ID (E));
         pragma Assert (Sweep.Capture_Bytes (Plain) = 0 and Sweep.Summary_Bytes (Plain) = Sweep.Summary_Bytes (E));
      end;
      Test := Swap;
      declare
         Other : constant Sweep.Experiment := Run;
         Map : constant Sizes (1 .. 6) := [1, 4, 2, 5, 3, 6];
      begin
         pragma Assert (Sweep.Definition_ID (Other) /= Sweep.Definition_ID (E));
         for N in 1 .. 6 loop
            pragma Assert (Sweep.Configuration_At (E, N) = Sweep.Configuration_At (Other, Map (N)));
            if N /= 2 then
               pragma Assert (Sweep.Outcome_At (E, N).Identity = Sweep.Outcome_At (Other, Map (N)).Identity);
            end if;
         end loop;
      end;
   end Check;
begin
   if Ada.Command_Line.Argument_Count > 0 then
      for I in 1 .. 1_000 loop
         Fault;
      end loop;
      Put_Line ("fault cleanup passed");
      return;
   end if;
   Check;
   Test := Normal;
   Reject (42, 35, "raw candidate budget", Candidates => 5);
   pragma Assert (Built = 0 and Factories = 0, "candidate preflight");
   Reject (41, 35, "raw workload");
   Reject (42, 34, "capture budget");
   Reject (42, 1_000_001, "capture ceiling");
   for M in Empty .. None loop
      Test := M;
      declare
         E : constant Sweep.Experiment := Run;
      begin
         pragma Assert (Sweep.Count (E) = (case M is when Empty => 0, when Scalar => 1, when others => 6));
         pragma Assert (Factories = Boolean'Pos (M = Scalar));
         if M /= Scalar then
            pragma Assert (Sweep.Axis_Field_At (E, 2, 0) = "signal");
         end if;
      end;
   end loop;
   for M in Duplicate .. Both loop
      if M not in Swap | Maximum | Over then
         Test := M;
         Fault;
      end if;
   end loop;
   Test := Maximum;
   declare
      E : constant Sweep.Experiment := Run (Work => O.Max_Workload);
   begin
      pragma Assert (Sweep.Excluded (E) = 4096 and Factories = 0 and Built = 4096);
      pragma Assert (Sweep.Axis_Field_At (E, 16, 1) = " 1");
   end;
   Reject (O.Max_Workload - 1, 0, "one below maximum");
   Test := Over;
   Reject (O.Max_Workload, 0, "over maximum");
   pragma Assert (Built = 0);
   Test := Normal;
   declare
      E : constant Sweep.Experiment := Run;
   begin
      pragma Assert (Sweep.Completed (E) = 5 and Factories = 5);
   end;
end Test_Optimization_Minute;
