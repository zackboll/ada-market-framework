--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers;
with Market.Backtest.Intraday.Performance.Relative;

package body Market.Validation.Statistics.Intraday is
   package P renames Backtest.Intraday.Portfolios;
   package B renames Backtest.Intraday.Benchmarks;
   package Relative renames Backtest.Intraday.Performance.Relative;
   package Hashes renames GNAT.SHA256;
   subtype Minute_Timing is Backtest.Intraday.Minute_Timing;

   --  Alignment evidence. Its own domain keeps a minute source from ever
   --  matching a daily one. It binds costs, model, annualization and every
   --  evaluation's shared clock, so equal session endpoints reached through
   --  different release schedules stay distinct. Share ceilings, sequences
   --  and interval ordinals are side-specific and excluded.
   procedure Begin_Terms
     (Hash : in out Hashes.Context; Settings : P.Configuration;
      Rate : Backtest.Intraday.Performance.Frequency; Evaluations, Sessions : Positive) is
   begin
      Frame (Hash, "market-comparison-contract-minute-v1");
      Frame (Hash, Settings.Model'Image);
      Frame (Hash, Settings.Slippage'Image);
      Frame (Hash, Settings.Commission.Fixed'Image);
      Frame (Hash, Settings.Commission.Rate'Image);
      Frame (Hash, Rate'Image);
      Frame (Hash, Evaluations'Image);
      Frame (Hash, Sessions'Image);
   end Begin_Terms;

   procedure Bind (Hash : in out Hashes.Context; T : Minute_Timing) is
   begin
      Frame (Hash, T.Day);
      Frame (Hash, T.Label);
      Frame (Hash, T.Available_At);
   end Bind;

   --  Fold one release into its session; the last call leaves the endpoint.
   procedure Note (Side : in out Session_Side; T : Minute_Timing; Held, Flat : Natural; First : Boolean) is
   begin
      Side.Sequence := T.Sequence;
      Side.Interval := T.Interval_Index;
      Side.Stale_Held := Held;
      Side.Stale_Flat := Flat;
      Side.Held_Releases := Side.Held_Releases + Boolean'Pos (Held > 0);
      Side.Flat_Releases := Side.Flat_Releases + Boolean'Pos (Flat > 0);
      Side.Minimum_Carried := (if First then Held + Flat else Natural'Min (Side.Minimum_Carried, Held + Flat));
   end Note;

   function Capture
     (Item : P.Result; Sessions_Per_Year : Backtest.Intraday.Performance.Frequency;
      Policy : Stale_Policy; Max_Source : Natural; Origin : Digest := No_Origin) return Source
   is
      N : constant Natural := P.Valuation_Count (Item);
      Days : Natural := 0;
      Prior : Collection.Date := (others => ' ');
   begin
      for I in 1 .. N loop
         declare
            Day : constant Collection.Date := P.Valuation_At (Item, I).Timing.Day;
         begin
            if I = 1 or else Day /= Prior then
               Days := Days + 1;
               Prior := Day;
            end if;
         end;
      end loop;
      Check_Count (Days, Max_Source);
      declare
         Trace, Terms : Hashes.Context := Hashes.Initial_Context;
         Groups : Session_Rows.Vector;
         Cursor : Natural := 0;

         procedure Append (Bytes : String) is
         begin
            Hashes.Update (Trace, Bytes);
         end Append;

         --  Build reads each index once, in order, so one cursor suffices.
         function Read (Index : Positive) return Mark is
            G : Session_Evidence;
            V : P.Valuation := P.Valuation_At (Item, Cursor + 1);
         begin
            G.First_Evaluation := Cursor + 1;
            loop
               Cursor := Cursor + 1;
               Bind (Terms, V.Timing);
               Note (G.Strategy, V.Timing, V.Stale_Held, V.Stale_Flat, Cursor = G.First_Evaluation);
               exit when Cursor = N;
               declare
                  Next : constant P.Valuation := P.Valuation_At (Item, Cursor + 1);
               begin
                  exit when Next.Timing.Day /= V.Timing.Day;
                  V := Next;
               end;
            end loop;
            G.Last_Evaluation := Cursor;
            G.Label := V.Timing.Label;
            Groups.Append (G);
            pragma Assert (Groups.Last_Index = Index);
            return (Cursor, V.Timing.Day, V.Timing.Available_At, V.Account.Equity, V.Stale_Held);
         end Read;
      begin
         P.Write_Trace (Item, Append'Access);
         Begin_Terms (Terms, P.Settings_Of (Item), Sessions_Per_Year, N, Days);
         Groups.Reserve_Capacity (Ada.Containers.Count_Type (Days));
         return Output : Source := Build
           (Days, P.Initial_Balances (Item).Equity, 0, P.Valuation_At (Item, 1).Timing.Label,
            Sessions_Per_Year, Policy, Hashes.Digest (Trace), Origin, Read'Access)
         do
            Output.Alignment := Hashes.Digest (Terms);
            Session_Rows.Move (Target => Output.Sessions, Source => Groups);
         end return;
      end;
   end Capture;

   function Capture
     (Item : B.Result; Policy : Stale_Policy; Max_Source : Natural; Origin : Digest := No_Origin) return Source
   is
      Whole : constant Relative.Comparison := B.Summary_Of (Item);
      Log : constant B.Evidence := B.Execution (Item);
      N : constant Natural := Whole.Releases.Count;
   begin
      Check_Count (Whole.Sessions.Count, Max_Source);
      declare
         Terms : Hashes.Context := Hashes.Initial_Context;
         Groups : Session_Rows.Vector;
         Cursor : Natural := 0;

         --  Build reads the strategy side of each index first, in order.
         function Read_Strategy (Index : Positive) return Mark is
            Pair : constant Relative.Pair := B.Session_At (Item, Index);
            G : Session_Evidence;
         begin
            if Pair.Strategy.First_Evaluation /= Cursor + 1
              or else Pair.Benchmark.First_Evaluation /= Pair.Strategy.First_Evaluation
              or else Pair.Benchmark.Last.Evaluation /= Pair.Strategy.Last.Evaluation
              or else Pair.Strategy.Last.Evaluation not in Cursor + 1 .. N
            then
               raise Invalid_Source with "mismatched_sessions";
            end if;
            G.First_Evaluation := Cursor + 1;
            G.Last_Evaluation := Pair.Strategy.Last.Evaluation;
            G.Label := Pair.Strategy.Last.Timing.Label;
            for E in G.First_Evaluation .. G.Last_Evaluation loop
               declare
                  Release : constant Relative.Pair := B.Release_At (Item, E);
                  First : constant Boolean := E = G.First_Evaluation;
               begin
                  Bind (Terms, Release.Strategy.Last.Timing);
                  Note (G.Strategy, Release.Strategy.Last.Timing, Release.Strategy.Stale_Held,
                        Release.Strategy.Stale_Flat, First);
                  Note (G.Benchmark, Release.Benchmark.Last.Timing, Release.Benchmark.Stale_Held,
                        Release.Benchmark.Stale_Flat, First);
               end;
            end loop;
            Cursor := G.Last_Evaluation;
            Groups.Append (G);
            return (Cursor, Pair.Strategy.Last.Timing.Day, Pair.Strategy.Last.At_Time,
                    Pair.Strategy.Last.Equity, Pair.Strategy.Stale_Held);
         end Read_Strategy;

         function Read_Benchmark (Index : Positive) return Mark is
            Point : constant Backtest.Intraday.Performance.Point := B.Session_At (Item, Index).Benchmark;
         begin
            return (Point.Last.Evaluation, Point.Last.Timing.Day, Point.Last.At_Time, Point.Last.Equity,
                    Point.Stale_Held);
         end Read_Benchmark;
      begin
         Begin_Terms (Terms, Log.Strategy_Settings, Whole.Strategy.Sessions_Per_Year, N, Whole.Sessions.Count);
         Groups.Reserve_Capacity (Ada.Containers.Count_Type (Whole.Sessions.Count));
         return Output : Source := Build
           (Whole.Sessions.Count, Whole.Strategy.Baseline.Equity, Whole.Benchmark.Baseline.Equity,
            Whole.Strategy.Baseline.At_Time, Whole.Strategy.Sessions_Per_Year, Policy, Log.Comparison_ID, Origin,
            Read_Strategy'Access, Read_Benchmark'Access)
         do
            if Cursor /= N then
               raise Invalid_Source with "mismatched_sessions";
            end if;
            Output.Alignment := Hashes.Digest (Terms);
            Session_Rows.Move (Target => Output.Sessions, Source => Groups);
         end return;
      end;
   end Capture;
end Market.Validation.Statistics.Intraday;
