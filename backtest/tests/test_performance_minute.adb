--  SPDX-License-Identifier: Apache-2.0
--  Run without arguments for core and mutation checks (docs/intraday-performance.md).
--  Exit zero on success; any failed control propagates with its name.
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Ada.Command_Line;
with Market.Bars;
with Market.Backtest.Money;
with Market.Backtest.Performance;
with Market.Backtest.Intraday.Performance;
with Market.Backtest.Intraday.Portfolios;
with Market.Collection.Intraday;
with Market.Storage;
with Market.Strategies.Intraday;
with Market.Replay.Intraday;

procedure Test_Performance_Minute is
   package P renames Market.Backtest.Intraday.Performance;
   package X renames Market.Backtest.Intraday.Portfolios;
   package D renames Market.Backtest.Performance;
   package I renames Market.Strategies.Intraday;
   package M renames Market.Replay.Intraday;
   package C renames Market.Collection.Intraday;
   package B renames Market.Bars;
   subtype Amount is Market.Backtest.Money.Amount;
   use type Amount, P.Summary, D.Ratio, D.Metric, P.Location;
   Day : constant String := "2024-01-02";
   Tomorrow : constant String := "2024-01-03";
   function T (N : Positive) return Market.Collection.Timestamp is
     (Day & "T14:" & N'Image (2 .. 3) & ":00Z");
   procedure Check (OK : Boolean; Name : String) is
   begin
      if not OK then
         raise Program_Error with "performance:" & Name;
      end if;
   end Check;
   function Close (A, B : D.Ratio) return Boolean is
     (abs (A - B) <= 2.0E-12 * abs B);

   type Values is array (Positive range <>) of Amount;
   function Path (Initial : Amount; Equity : Values) return P.Report is
      Items : P.Observations (3 .. 2 + Equity'Length);
   begin
      for J in Items'Range loop
         Items (J) := ((True, J, Day, 1, T (30 + J), T (31 + J), Market.Replay.Evaluation),
                       Equity (Equity'First + J - 3), 0, 0);
      end loop;
      return P.Analyze (Initial, Items, 366);
   end Path;

   --  Standalone test stream: one observation per trading date. Unlike the
   --  portfolio probe, no price, strategy or SQLite constraints apply here.
   procedure Stream is
      use Ada.Text_IO;
      function Image (V : D.Metric) return String is
        (if V.Available then " " & V.Value'Image else " -");
   begin
      while not End_Of_File loop
         declare
            Initial : constant Amount := Amount'Value (Get_Line);
            N : constant Positive := Positive'Value (Get_Line);
            Items : P.Observations (1 .. N);
            Days : D.Observations (1 .. N);
         begin
            for J in Items'Range loop
               declare
                  Date : constant Market.Collection.Date := Get_Line;
                  Equity : constant Amount := Amount'Value (Get_Line);
               begin
                  Items (J) := ((True, J, Date, 1, Date & "T14:30:00Z", Date & "T14:31:00Z",
                                 Market.Replay.Evaluation), Equity, 0, 0);
                  Days (J) := (Date, Items (J).Timing.Available_At, Equity, False);
               end;
            end loop;
            declare
               Report : constant P.Report := P.Analyze (Initial, Items, 250);
               S : constant P.Summary := P.Summary_Of (Report);
               Other : constant D.Summary := D.Analyze (Initial, Items (1).Timing.Label, Days, 250);
            begin
               Put_Line (Image (S.Releases.Mean) & Image (S.Releases.Deviation) & Image (S.Releases.Sharpe)
                         & Image (S.Sessions.Mean) & Image (S.Sessions.Deviation) & Image (S.Sessions.Sharpe)
                         & Image (S.Annualized_Sharpe) & Image (S.CAGR) & Image (Other.CAGR));
            end;
         end;
      end loop;
   end Stream;

   procedure Cancellation is
      M : constant Amount := 10 ** 34;
      H : constant Amount := 10 ** 10;
      B : constant Amount := 92_400_000_000;
      procedure Require (Label : String; Cash : Amount; Steps : Values; Expected : D.Ratio) is
         Data : constant P.Report := Path (Cash, Steps);
         S : constant P.Statistics := P.Summary_Of (Data).Releases;
      begin
         Check (S.Mean.Available and then S.Sharpe.Available and then Close (S.Mean.Value, Expected)
                and then Close (S.Sharpe.Value, Expected / S.Deviation.Value), Label);
      end Require;
      function Annual (Ticks : Amount; Last : Market.Collection.Date) return D.Ratio is
         Data : constant D.Summary := D.Analyze
           (H, T (30), [(Day, T (31), H, False), (Last, Last & "T14:31:00Z", H + Ticks, False)], 250);
      begin
         return Data.CAGR.Value;
      end Annual;
   begin
      Require ("exact zero", H, [H, H, 11 * H / 10, 132 * H / 100, B / 10], 0.0);
      Require ("residual", 10 * H, [10 * H, 10 * H, 11 * H, 132 * H / 10, B, B + 1, B],
               1.0 / 7.0 / D.Ratio (B) / D.Ratio (B + 1));
      Require ("round trip", H, [H, H, H + 1, H], 1.0 / 400000000040000000000.0);
      Require ("opposing", H, [H, H, 15 * H / 10 + 1, 75 * H / 100 - 1], 1.0 / 600000000040000000000.0);
      Require ("large residual", M, [M + 1, M], 5.0E-69);
      Require ("negative", H, [H + 1, H - 1], (1.0 / D.Ratio (H) - 2.0 / D.Ratio (H + 1)) / 2.0);
      Check (Close (Annual (100, "2025-01-01"), 1.0E-8), "growth cutoff");
      Check (Close (Annual (5, "2024-01-12"), 1.825000016196875E-8), "short growth");
   end Cancellation;

   procedure Numerics is
      Large : constant Amount := 10 ** 34;
      Zero : constant P.Report := Path (100, [0, 0, 100, 101]);
      Z : constant P.Statistics := P.Summary_Of (Zero).Releases;
      Exact : constant P.Report := Path (Large, [Large / 2, Large + 1, Large / 2]);
      E : constant P.Drawdown := P.Summary_Of (Exact).Releases.Maximum_Drawdown;
      Ties : constant P.Report := Path (10, [20, 20, 10, 10, 19, 20, 30, 15]);
      L : constant P.Drawdown := P.Summary_Of (Ties).Releases.Maximum_Drawdown;
      Constant_Path : constant P.Report := Path (Large + 1, [2 * (Large + 1), 4 * (Large + 1)]);
      Flat : constant P.Statistics := P.Summary_Of (Constant_Path).Releases;
      Tiny : constant P.Report := Path (Large, [Large + 1, Large + 2]);
      Nearly : constant P.Statistics := P.Summary_Of (Tiny).Releases;
      Vary : constant P.Report := Path (100, [100, 150, 300]);
      Risk : constant P.Statistics := P.Summary_Of (Vary).Releases;
   begin
      Check (Z.Maximum_Drawdown.Peak.Evaluation = 0 and Z.Maximum_Drawdown.Loss = 100, "baseline");
      Check (Z.Defined = 2 and Z.Undefined = 2 and not Z.Mean.Available and not Z.Deviation.Available
             and not Z.Sharpe.Available and not P.Release_At (Zero, 2).Period_Return.Available
             and not P.Release_At (Zero, 3).Period_Return.Available, "zero");
      Check (E.Peak.Evaluation = 2 and E.Trough.Evaluation = 3 and E.Loss = Large / 2 + 1
             and not E.Recovered, "ordering");
      Check (L.Trough.Evaluation = 3, "trough tie");
      Check (L.Peak.Evaluation = 1, "peak tie");
      Check (L.Recovered and L.Recovery.Evaluation = 6, "recovery");
      Check (not Flat.Maximum_Drawdown.Has_Loss and Flat.Deviation = (True, 0.0)
             and not Flat.Sharpe.Available, "constant");
      Check (Close (Risk.Deviation.Value, 0.5), "sample");
      Check (Close (Nearly.Total_Return, 2.0E-34) and Close (Nearly.Mean.Value, 1.0E-34)
             and Close (Nearly.Deviation.Value, 7.071067811865475E-69), "tiny");
      Check (Close (Risk.Sharpe.Value, 1.0), "per period");
   end Numerics;

   procedure Sessions is
      Items : P.Observations :=
        [((True, 1, Day, 1, T (30), T (31), Market.Replay.Evaluation), 120, 0, 0),
         ((True, 2, Day, 2, Day & "T23:59:00Z", Tomorrow & "T00:00:00Z", Market.Replay.Evaluation), 110, 1, 0),
         ((True, 3, Tomorrow, 3, Tomorrow & "T01:00:00Z", Tomorrow & "T01:01:00Z",
           Market.Replay.Evaluation), 88, 0, 1)];
      Report : constant P.Report := P.Analyze (100, Items, 200);
      Summary : constant P.Summary := P.Summary_Of (Report);
      Daily : constant D.Summary := D.Analyze
        (100, T (30), [(Day, Items (2).Timing.Available_At, 110, True),
                       (Tomorrow, Items (3).Timing.Available_At, 88, False)], 200);
   begin
      Check (P.Release_At (Report, 1).Last.At_Time = T (31), "clock");
      Check (P.Session_At (Report, 1).Count = 2, "trading day");
      Check (P.Session_At (Report, 1).Last.Evaluation = 2, "endpoint");
      Check (Summary.Releases.Stale_Valuations = 1 and Summary.Sessions_With_Stale = 1, "flat");
      Check (Summary.Releases.Maximum_Drawdown.Loss = 32, "carry");
      Check (Daily.Annualized_Volatility.Available and then
             Close (Daily.Annualized_Volatility.Value, Summary.Annualized_Volatility.Value)
             and then Close (Daily.Sharpe.Value, Summary.Annualized_Sharpe.Value)
             and then Daily.CAGR = Summary.CAGR and then Daily.Maximum_Drawdown.Magnitude = 0.2
             and then Summary.Sessions.Maximum_Drawdown.Magnitude = 0.2, "daily");
      Items (3).Timing.Day := "2024-02-30";
      begin
         declare
            Partial : constant P.Report := P.Analyze (100, Items, 200);
         begin
            raise Program_Error with "partial publication";
         end;
      exception
         when D.Invalid_Series => null;
      end;
      Check (P.Summary_Of (Report) = Summary, "failure isolation");
   end Sessions;

   type Rule is limited new I.Strategy with null record;
   overriding procedure Start (Self : in out Rule) is null;
   overriding procedure Finish (Self : in out Rule; Outcome : Market.Strategies.Run_Outcome) is null;
   overriding procedure On_Release
     (Self : in out Rule; Batch : M.Batch; Decisions : in out I.Decision_Set) is null;

   function Missing return P.Report is
      Spans : C.Interval_Lists.Vector;
      Input : aliased M.Snapshot;
      Instance : Rule;
      Key : constant Market.Storage.Series :=
        (B.Synthetic, To_Unbounded_String ("A"), B.Synthetic_Feed, B.Raw,
         To_Unbounded_String ("1Min"), To_Unbounded_String ("USD"), To_Unbounded_String (Day));
      procedure Read
        (Series : Market.Storage.Series; First, Last : Market.Collection.Timestamp; Limit : Positive;
         Visit : not null access procedure (Actual : Market.Storage.Series; Item : B.Bar)) is
      begin
         if First <= T (30) then
            Visit (Series, B.Create ("A", T (30), 1.0, 1.0, 1.0, 1.0, 1.0,
                                     Series.Provider, Series.Feed, Series.Adjustment));
         end if;
      end Read;
   begin
      Spans.Append (C.Interval'(Day, T (30), T (34)));
      M.Admit (Input, (T (30), T (31), T (33), 60, T (35), Market.Replay.Allow_Missing),
               C.Create ("demo", "UTC", Day, Day, Spans), [Key], Read'Access);
      declare
         Source : constant X.Result := X.Run (Input'Access, Instance,
           (100, 1.0, (0, 0), 0, X.Cash_Constrained_Next_Eligible_Minute_Open));
         S : constant P.Summary := P.Summarize (Source, 1);
      begin
         Check (S.Baseline.At_Time = T (31) and S.Releases.Count <= 3, "warm");
         Check (S.Releases.Count = 3 and S.Stale_Flat = 3 and S.Releases.Defined = 3, "empty");
         return P.Analyze (Source, 1);
      end;
   end Missing;

   procedure Ownership is
      Data : constant P.Report := Missing;
      Summary : constant P.Summary := P.Summary_Of (Data);
      task type Reader is
         entry Done (OK : out Boolean);
      end Reader;
      task body Reader is
         Good : Boolean := True;
      begin
         for J in 1 .. 500 loop
            Good := Good and P.Summary_Of (Data) = Summary
              and P.Session_At (Data, 1).Last = P.Release_At (Data, 3).Last
              and P.Release_At (Data, 1).Last.Timing.Sequence = 2;
         end loop;
         accept Done (OK : out Boolean) do
            OK := Good;
         end Done;
      end Reader;
      Readers : array (1 .. 4) of Reader;
      OK : Boolean;
   begin
      for Client of Readers loop
         Client.Done (OK);
         Check (OK, "concurrent ownership");
      end loop;
      for Session in Boolean loop
         begin
            declare
               Invalid : constant P.Point :=
                 (if Session then P.Session_At (Data, 2) else P.Release_At (Data, 4));
            begin
               raise Program_Error with "unchecked index";
            end;
         exception
            when Constraint_Error => null;
         end;
      end loop;
   end Ownership;
begin
   if Ada.Command_Line.Argument_Count = 1 and then Ada.Command_Line.Argument (1) = "--stream" then
      Stream;
      return;
   end if;
   Numerics;
   Sessions;
   Ownership;
   Cancellation;
   Ada.Text_IO.Put_Line ("minute performance core passed");
end Test_Performance_Minute;
