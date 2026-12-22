--  SPDX-License-Identifier: Apache-2.0
--  No arguments: docs/intraday-benchmarks.md controls. --stream: typed
--  numerical pairs on stdin, metric columns on stdout. Success exits
--  zero, failures propagate with the violated financial control's name.
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Ada.Command_Line;
with Ada.Exceptions;
with Market.Backtest.Intraday.Benchmarks;
with Market.Backtest.Intraday.Performance.Relative;
with Market.Backtest.Intraday.Portfolios;
with Market.Backtest.Costs;
with Market.Backtest.Money;
with Market.Backtest.Performance;
with Market.Bars;
with Market.Collection.Intraday;
with Market.Replay.Intraday;
with Market.Storage;
with Market.Strategies.Intraday;

procedure Test_Benchmarks_Minute is
   package P renames Market.Backtest.Intraday.Performance;
   package R renames P.Relative;
   package X renames Market.Backtest.Intraday.Portfolios;
   package B renames Market.Backtest.Intraday.Benchmarks;
   package M renames Market.Replay.Intraday;
   package C renames Market.Collection.Intraday;
   package S renames Market.Strategies.Intraday;
   subtype Amount is Market.Backtest.Money.Amount;
   use type Amount, P.Ratio, Market.Strategies.Quantity, R.Pair;
   U : constant := 100_000_000;
   Day : constant String := "2024-01-02";
   Next : constant String := "2024-01-03";
   function T (N : Positive) return Market.Collection.Timestamp is
     (Day & "T14:" & N'Image (2 .. 3) & ":00Z");
   procedure Check (OK : Boolean; Name : String) is
   begin
      if not OK then
         raise Program_Error with "benchmark:" & Name;
      end if;
   end Check;
   function Close (X, Y : P.Ratio) return Boolean is (abs (X - Y) <= 2.0E-12 * abs Y);
   Limits : constant B.Budget := (6, 6, (5, 3, 8));

   --  --ownership MODE CALLS: bounded-memory and rejection controls.
   procedure Ownership is separate;

   --  Numerical oracle input: one pair per distinct trading date.
   procedure Stream is
      use Ada.Text_IO;
      type View_List is array (Positive range <>) of R.View;
      function Opt (V : P.Metric) return String is (if V.Available then " " & V.Value'Image else " -");
   begin
      while not End_Of_File loop
         declare
            Initial : constant Amount := Amount'Value (Get_Line);
            N : constant Positive := Positive'Value (Get_Line);
            Left, Right : P.Observations (1 .. N);
         begin
            for I in 1 .. N loop
               declare
                  Date : constant Market.Collection.Date := Get_Line;
               begin
                  Left (I) := ((True, I, Date, 1, Date & "T14:30:00Z", Date & "T14:31:00Z",
                                Market.Replay.Evaluation), Amount'Value (Get_Line), 0, 0);
                  Right (I) := (Left (I).Timing, Amount'Value (Get_Line), 0, 0);
               end;
            end loop;
            declare
               Data : constant R.Result := R.Analyze (Initial, Initial, Left, Right, 250, 250, (N, N, 2 * N));
               Stats : constant R.Comparison := R.Summary_Of (Data);
            begin
               for V of View_List'[Stats.Releases, Stats.Sessions] loop
                  Put (Opt (V.Mean) & Opt (V.Tracking_Error) & Opt (V.Information_Ratio) &
                       Opt (V.Maximum_Drawdown.Magnitude));
               end loop;
               Put (Opt (Stats.Annualized_Tracking_Error) & Opt (Stats.Annualized_Information_Ratio));
               for I in 1 .. N loop
                  Put (Opt (R.Release_At (Data, I).Active_Return) & Opt (R.Session_At (Data, I).Active_Return));
               end loop;
               New_Line;
            end;
         end;
      end loop;
   end Stream;

   procedure Dimensions is
      Max : constant R.Budget := (100_000, 4096, 104_096);
      procedure Reject (N, Days : Natural) is
      begin
         R.Admit (N, Days, Max);
         Check (False, "geometry");
      exception
         when R.Limit_Exceeded => null;
      end Reject;
   begin
      R.Admit (100_000, 4096, Max);
      Reject (100_001, 4096);
      Reject (100_000, 4097);
      Reject (Natural'Last, Natural'Last);
   end Dimensions;

   procedure Typed is
      Big : constant Amount := 10 ** 34;
      A : P.Observations (2 .. 3) :=
        [((True, 4, Day, 1, Day & "T23:59:00Z", Next & "T00:00:00Z", Market.Replay.Evaluation), Big + 1, 1, 2),
         ((True, 5, Next, 2, Next & "T00:03:00Z", Next & "T00:04:00Z", Market.Replay.Evaluation), Big + 2, 0, 0)];
      D : P.Observations (1 .. 2) := A;
      function Analyze return R.Result is (R.Analyze (Big, Big, A, D, 250, 250, Limits.Rows));
      procedure Reject is
      begin
         declare
            Bad : constant R.Result := Analyze;
         begin
            Check (False, "alignment");
         end;
      exception
         when R.Incompatible => null;
      end Reject;
   begin
      D (1).Timing.Sequence := 1;
      D (2).Timing.Sequence := 2;
      D (1).Equity := Big;
      D (2).Equity := Big + 1;
      declare
         Data : constant R.Result := Analyze;
         Stats : constant R.Comparison := R.Summary_Of (Data);
         W : R.Episode renames Stats.Releases.Maximum_Drawdown;
      begin
         Check (Stats.Sessions.Count = 2, "trading day");
         Check (Close (R.Release_At (Data, 2).Active_Return.Value, -1.0E-68)
                and Close (R.Session_At (Data, 2).Active_Return.Value, -1.0E-68), "active");
         Check (W.Peak = 1 and W.Trough = 2 and Close (W.Magnitude.Value, 1.0E-68)
                and Close (Stats.Sessions.Maximum_Drawdown.Magnitude.Value, 1.0E-68), "ordering");
         Check (Close (Stats.Annualized_Tracking_Error.Value, 1.11803398874989485E-33)
                and Close (Stats.Annualized_Information_Ratio.Value, 11.1803398874989485), "annual");
         Check (R.Summary_Of (R.Analyze (Big, Big, A, D, 251, 251, Limits.Rows)).Identity /= Stats.Identity,
                "frequency");
         D (1).Stale_Flat := 1;
         Check (R.Summary_Of (Analyze).Identity /= Stats.Identity, "identity");
      end;
      D (2).Timing.Available_At := Next & "T00:04:01Z";
      Reject;
      D (2).Timing := A (3).Timing;
      D (2).Timing.Sequence := 2;
      D (2).Timing.Label := Next & "T00:03:01Z";
      Reject;
      D (2).Timing.Label := Next & "T00:03:00Z";
      D (2).Timing.Day := Day;
      Reject;
      D (2).Timing.Day := Next;
      D (1).Equity := 0;
      declare
         Data : constant R.Result := Analyze;
         V : constant R.View := R.Summary_Of (Data).Releases;
      begin
         Check (V.Undefined = 1 and not V.Mean.Available and not V.Maximum_Drawdown.Magnitude.Available
                and not R.Release_At (Data, 1).Relative_Wealth.Available
                and R.Release_At (Data, 2).Relative_Wealth.Available
                and not R.Release_At (Data, 2).Active_Return.Available, "zero");
      end;
      A (2).Timing.Day := Next;
      D (1).Timing.Day := Next;
      Check (R.Summary_Of (Analyze).Sessions.Mean.Available, "independent");
      D := A;
      declare
         V : constant R.View := R.Summary_Of (Analyze).Releases;
      begin
         Check (V.Ties = 2 and V.Tracking_Error.Value = 0.0 and not V.Information_Ratio.Available, "constant");
      end;
      --  Repeat a failed second path after the first report has allocated.
      for J in 1 .. 30 loop
         D (2).Equity := -1;
         begin
            Check (R.Summary_Of (Analyze).Releases.Count = 0, "bad input");
            Check (False, "partial");
         exception
            when Market.Backtest.Performance.Invalid_Series => null;
         end;
      end loop;
      D := A;
      A (2).Equity := Big / 2;
      Check (R.Summary_Of (Analyze).Releases.Maximum_Drawdown.Recovery = 2, "recovery");
      declare
         Path, Flat : P.Observations (1 .. 5);
      begin
         for J in Path'Range loop
            Flat (J) := ((True, J, Day, 1, T (30 + J), T (31 + J), Market.Replay.Evaluation), 100, 0, 0);
            Path (J) := Flat (J);
            Path (J).Equity := (if J in 2 | 4 then 90 else 100);
         end loop;
         declare
            Risk : constant R.Result := R.Analyze (100, 100, Path, Flat, 250, 250, Limits.Rows);
            W : constant R.Episode := R.Summary_Of (Risk).Releases.Maximum_Drawdown;
         begin
            Check (W.Peak = 0 and W.Trough = 2 and W.Recovery = 3, "equal extrema");
         end;
      end;
   end Typed;

   Key : constant Market.Storage.Series :=
     (Market.Bars.Synthetic, To_Unbounded_String ("A"), Market.Bars.Synthetic_Feed,
      Market.Bars.Raw, To_Unbounded_String ("1Min"), To_Unbounded_String ("USD"), To_Unbounded_String (Day));
   type Rule is limited new S.Strategy with record
      Starts, Calls : Natural := 0;
   end record;
   overriding procedure Finish (Self : in out Rule; Outcome : Market.Strategies.Run_Outcome) is null;
   overriding procedure Start (Self : in out Rule);
   overriding procedure On_Release (Self : in out Rule; Batch : M.Batch; Decisions : in out S.Decision_Set);
   overriding procedure Start (Self : in out Rule) is
   begin
      Self.Starts := Self.Starts + 1;
   end Start;
   overriding procedure On_Release (Self : in out Rule; Batch : M.Batch; Decisions : in out S.Decision_Set) is
   begin
      Self.Calls := Self.Calls + 1;
   end On_Release;

   function Run return B.Result is
      Spans : C.Interval_Lists.Vector;
      Input, Other, Exact : aliased M.Snapshot;
      Instance : Rule;
      Config : constant X.Configuration := (100 * U, 10.0, (U, 0), 0, X.Cash_Constrained_Next_Eligible_Minute_Open);
      Spec : constant B.Definition := (B.Allocated_Capital, Key, 10_000);
      Poison : Boolean := False;
      procedure Read
        (Series : Market.Storage.Series; First, Last : Market.Collection.Timestamp; Limit : Positive;
         Visit : not null access procedure (Actual : Market.Storage.Series; Item : Market.Bars.Bar)) is
         Prices : constant array (29 .. 35) of Market.Bars.Price := [9.0, 10.0, 1.0, 11.0, 0.0, 10.0, 9.0];
      begin
         if Poison then
            Visit (Series, Market.Bars.Create
              (To_String (Series.Symbol), First, 10.0, Market.Bars.Price'Last, 1.0, Market.Bars.Price'Last,
               1.0, Series.Provider, Series.Feed, Series.Adjustment));
            return;
         end if;
         for I in Prices'Range loop
            if I /= 33 and T (I) >= First and T (I) <= Last then
               Visit (Series, Market.Bars.Create
                 (To_String (Series.Symbol), T (I), Prices (I), 12.0, 1.0, (if I = 34 then 11.0 else 10.0),
                  1.0, Series.Provider, Series.Feed, Series.Adjustment));
            end if;
         end loop;
      end Read;
      procedure Load (Data : in out M.Snapshot; First, Last, Lag : Natural; Instrument : Market.Storage.Series) is
      begin
         M.Admit (Data, (T (First), T (30), T (Last), Lag, T (38), Market.Replay.Allow_Missing),
                  C.Create ("test", "UTC", Day, Day, Spans), [Instrument], Read'Access);
      end Load;
      Different : Market.Storage.Series := Key;
   begin
      Different.Symbol := To_Unbounded_String ("B");
      Spans.Append (C.Interval'(Day, T (29), T (36)));
      Load (Input, 30, 34, 0, Different);
      declare
         Active : constant X.Result := X.Run (Input'Access, Instance, Config);
         procedure Reject (Name : String; Budget : B.Budget := Limits; Settings : X.Configuration := Config;
                           Choice : B.Definition := Spec; Rate : P.Frequency := 250;
                           Source : access M.Snapshot := Other'Access) is
         begin
            declare
               Bad : constant B.Result := B.Compare (Active, Source, Choice, Settings, 250, Rate, Budget);
            begin
               Check (False, Name);
            end;
         exception
            when R.Incompatible => Check (Name in "alignment" | "finance", "wrong alignment error");
            when B.Invalid_Definition => Check (Name = "definition", "wrong definition error");
            when R.Limit_Exceeded => Check (Name = "limit", "wrong limit error");
         end Reject;
         Changed : X.Configuration := Config;
         Wrong : Market.Storage.Series := Key;
      begin
         for Last in 33 .. 35 loop
            declare
               Shifted : aliased M.Snapshot;
            begin
               Load (Shifted, 30, Last, (if Last = 34 then 1 else 0), Key);
               Reject ("alignment", Source => Shifted'Access);
            end;
         end loop;
         --  A warm-up in its own interval changes both local ordinals.
         Spans.Clear;
         Spans.Append (C.Interval'(Day, T (29), T (30)));
         Spans.Append (C.Interval'(Day, T (30), T (36)));
         Load (Other, 29, 34, 0, Key);
         for J in 1 .. 10 loop
            Reject ("limit", (5, 6, Limits.Rows));
            Reject ("limit", (6, 5, Limits.Rows));
            Reject ("limit", (6, 6, (4, 1, 6)));
            Reject ("limit", (6, 6, (5, 0, 6)));
            Reject ("limit", (6, 6, (5, 1, 5)));
         end loop;
         Wrong.Asof := To_Unbounded_String (Next);
         Reject ("definition", Choice => (B.Fixed_Shares, Wrong, 1.0));
         Reject ("definition", Choice => (B.Fixed_Shares, Key, 11.0));
         Reject ("finance", Rate => 252);
         Changed.Starting_Capital := 90 * U;
         Reject ("finance", Settings => Changed);
         Changed := Config;
         Changed.Commission.Fixed := 0;
         Reject ("finance", Settings => Changed);
         Changed := Config;
         Changed.Commission.Rate := 1;
         Reject ("finance", Settings => Changed);
         Changed := Config;
         Changed.Slippage := 1;
         Reject ("finance", Settings => Changed);
         Changed := Config;
         Changed.Ceiling := 1.0;
         declare
            Warm : constant B.Result := B.Compare (Active, Other'Access, (B.Fixed_Shares, Key, 0.5),
                                                   Changed, 250, 250, Limits);
            Pair : constant R.Pair := B.Release_At (Warm, 1);
            Zero : constant B.Result := B.Compare (Active, Other'Access, (B.Allocated_Capital, Key, 0),
                                                   Changed, 250, 250, Limits);
         begin
            Check (B.Execution (Warm).Account.Intentions = 1, "once");
            Check (Pair.Strategy.Last.Timing.Sequence = 1 and Pair.Benchmark.Last.Timing.Sequence = 2
                   and Pair.Strategy.Last.Timing.Interval_Index = 1
                   and Pair.Benchmark.Last.Timing.Interval_Index = 2
                   and B.Execution (Warm).Desired.Origin.Sequence = 2, "warm");
            Check (B.Execution (Zero).Desired.Present and B.Execution (Zero).Desired.Target = 0.0, "selected zero");
         end;
         Load (Exact, 30, 34, 0, Key);
         --  A bad slipped close would fail during selection. A missing
         --  final evaluation must instead reject before that first decision.
         declare
            Bad, Short : aliased M.Snapshot;
            Fees : X.Configuration := Config;
            Second : Rule;
         begin
            Fees.Slippage := 1;
            Poison := True;
            Load (Bad, 30, 34, 0, Key);
            Load (Short, 30, 33, 0, Key);
            declare
               Prior : constant X.Result := X.Run (Input'Access, Second, Fees);
               Profile : aliased B.Timings := (1.0, 1.0, (1.0, 1.0, 1.0));
            begin
               begin
                  Check (B.Execution (B.Compare (Prior, Short'Access, Spec, Fees, 250, 250, Limits)).Passive_Runs = 0,
                         "late admission");
               exception
                  when R.Incompatible => null;
               end;
               for J in 1 .. 10 loop
                  begin
                     Check (B.Execution (B.Compare (Prior, Bad'Access, Spec, Fees, 250, 250, Limits,
                                                    Profile'Access)).Passive_Runs = 0, "partial run");
                  exception
                     when Market.Backtest.Costs.Invalid_Execution_Price => null;
                  end;
               end loop;
               Check (Profile.Execution = 1.0, "partial timings");
               declare
                  Reused : constant B.Result := B.Compare
                    (Prior, Bad'Access, (B.Fixed_Shares, Key, 1.0), Fees, 250, 250, Limits, Profile'Access);
                  Intent : constant Market.Backtest.Intraday.Pending_Target := B.Execution (Reused).Unresolved;
               begin
                  Check (Intent.Present and then Intent.Origin.Sequence = 1 and then Intent.Target = 1.0
                         and then Second.Starts = 1, "reuse pending");
               end;
            end;
         end;
         --  The optional completed-ledger visitor.
         declare
            Visitor_Error : exception;
            Calls : Natural := 0;
            Seen : X.Statistics;
            Last : X.Balances;
            Rows, Events : Natural := 0;
            Profile : aliased B.Timings := (1.0, 1.0, (1.0, 1.0, 1.0));
            Untouched : constant B.Timings := Profile;
            use type B.Timings, B.Evidence, R.Comparison, X.Statistics;
            procedure Visit (Ledger : X.Result) is
            begin
               Calls := Calls + 1;
               Seen := X.Summary (Ledger);
               Rows := X.Valuation_Count (Ledger);
               Events := X.Event_Count (Ledger);
               Last := X.Valuation_At (Ledger, Rows).Account;
            end Visit;
            procedure Explode (Ledger : X.Result) is
            begin
               Visit (Ledger);
               raise Visitor_Error with "visitor message";
            end Explode;
            Omitted : constant B.Result := B.Compare (Active, Exact'Access, Spec, Config, 250, 250, Limits);
            Null_Visitor : constant B.Result :=
              B.Compare (Active, Exact'Access, Spec, Config, 250, 250, Limits, Inspect => null);
            procedure Same (Other : B.Result; Name : String) is
            begin
               Check (B.Execution (Other) = B.Execution (Omitted) and B.Summary_Of (Other) = B.Summary_Of (Omitted)
                      and B.Retained_Bytes (Other) = B.Retained_Bytes (Omitted), Name);
               for J in 1 .. B.Summary_Of (Omitted).Releases.Count loop
                  Check (B.Release_At (Other, J) = B.Release_At (Omitted, J), Name & " release");
               end loop;
               Check (B.Session_At (Other, 1) = B.Session_At (Omitted, 1), Name & " session");
            end Same;
         begin
            Same (Null_Visitor, "null visitor");
            declare
               Started : constant Long_Long_Integer := B.Portfolio_Starts;
               Visited : constant B.Result :=
                 B.Compare (Active, Exact'Access, Spec, Config, 250, 250, Limits, Inspect => Visit'Access);
            begin
               Check (Calls = 1 and B.Portfolio_Starts = Started + 1, "one visit of one run");
               --  Complete at the call: every valuation, event and EOF total.
               Check (Seen = B.Execution (Visited).Account and Rows = 5 and Seen.Buys = 1 and
                      Events = Seen.Buys + Seen.Cash_Deferrals + Seen.Missing_Openings and
                      Last.Equity = B.Summary_Of (Visited).Benchmark.Ending_Equity, "visited complete ledger");
               Same (Visited, "visited");
            end;
            for Again in 1 .. 2 loop
               begin
                  declare
                     Partial : constant B.Result := B.Compare
                       (Active, Exact'Access, Spec, Config, 250, 250, Limits, Profile'Access, Explode'Access);
                  begin
                     Check (False, "result after visitor failure");
                  end;
               exception
                  when Error : Visitor_Error =>
                     Check (Ada.Exceptions.Exception_Message (Error) = "visitor message", "visitor message");
               end;
               Check (Calls = 1 + Again and Profile = Untouched, "visitor failure");
            end loop;
            declare
               After : constant B.Result := B.Compare
                 (Active, Exact'Access, Spec, Config, 250, 250, Limits, Profile'Access, Visit'Access);
            begin
               Check (Calls = 4 and Profile /= Untouched, "visit after failure");
               Same (After, "after visitor failure");
            end;
            --  A rejected admission starts no portfolio and visits nothing.
            declare
               Started : constant Long_Long_Integer := B.Portfolio_Starts;
            begin
               declare
                  Bad : constant B.Result :=
                    B.Compare (Active, Exact'Access, Spec, Config, 250, 252, Limits, Inspect => Visit'Access);
               begin
                  Check (False, "rejected visit");
               end;
            exception
               when R.Incompatible =>
                  Check (Calls = 4 and B.Portfolio_Starts = Started, "no visit before admission");
            end;
         end;
         return Data : constant B.Result := B.Compare (Active, Exact'Access, Spec, Config, 250, 250, Limits) do
            Check (Instance.Starts = 1 and Instance.Calls = 5 and B.Execution (Data).Passive_Runs = 1, "runs");
         end return;
      end;
   end Run;

   procedure Portfolio is
      Data : constant B.Result := Run;
      Log : constant B.Evidence := B.Execution (Data);
      Row : constant R.Pair := B.Release_At (Data, 4);
      task type Reader is
         entry Done (OK : out Boolean);
      end Reader;
      task body Reader is
         Match : Boolean := True;
      begin
         for J in 1 .. 100 loop
            Match := Match and B.Release_At (Data, 4) = Row
              and B.Execution (Data).Comparison_ID = Log.Comparison_ID;
         end loop;
         accept Done (OK : out Boolean) do
            OK := Match;
         end Done;
      end Reader;
      Readers : array (1 .. 4) of Reader;
      OK : Boolean;
   begin
      for Job of Readers loop
         Job.Done (OK);
         Check (OK, "concurrent");
      end loop;
      Check (Log.Account.Intentions = 1 and Log.Desired.Origin.Sequence = 1, "once");
      Check (Log.Desired.Target = 9.9, "sizing");
      Check (Log.Fill.Present and then Log.Fill.Opening.Sequence = 5 and then Log.Account.Cash_Deferrals = 1,
             "opening");
      Check (Log.Account.Final.Commissions = U and Log.Account.Final.Cash = 0 and Log.Held = 9.9
             and Log.Account.Final.Equity = 1089 * U / 10 and not Log.Unresolved.Present, "fee");
      Check (Row.Benchmark.Last.Equity = 99 * U and Row.Benchmark.Stale_Held = 1
             and B.Session_At (Data, 1).Benchmark.Any_Stale and B.Summary_Of (Data).Releases.Count = 5, "missing");
      for Sessions in Boolean loop
         begin
            Check ((if Sessions then B.Session_At (Data, 2) else B.Release_At (Data, 6)) = Row, "index");
            Check (False, "bounds");
         exception
            when Constraint_Error => null;
         end;
      end loop;
   end Portfolio;
begin
   if Ada.Command_Line.Argument_Count = 3 and then Ada.Command_Line.Argument (1) = "--ownership" then
      Ownership;
      return;
   end if;
   if Ada.Command_Line.Argument_Count = 1 and then Ada.Command_Line.Argument (1) = "--stream" then
      Stream;
      return;
   end if;
   Dimensions;
   Typed;
   Portfolio;
   Ada.Text_IO.Put_Line ("minute benchmarks core passed");
end Test_Benchmarks_Minute;
