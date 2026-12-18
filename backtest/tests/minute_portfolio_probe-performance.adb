--  SPDX-License-Identifier: Apache-2.0
--  Separate diagnostic stream; never inserted into the financial bytes.
separate (Minute_Portfolio_Probe)
procedure Performance (Item : X.Result) is
   package P renames Market.Backtest.Intraday.Performance;
   package D renames Market.Backtest.Performance;
   use type P.Summary, D.Ratio, D.Metric, D.Drawdown_Extent;
   Rate : constant := 250;
   Started : constant Time := Clock;
   function Num (N : Money.Amount) return String is (" " & N'Image);
   function F (Value : D.Ratio) return String is (" " & Value'Image);
   function Optional (Value : D.Metric) return String is
     (if Value.Available then F (Value.Value) else " -");
   function Loc (L : P.Location) return String is
     (L.Evaluation'Image & Metadata (L.Timing) & " " & L.At_Time & Num (L.Equity));
   procedure Print (Tag : String; Row : P.Point) is
   begin
      Put_Line ("@" & Tag & Row.First_Evaluation'Image & Row.Count'Image & Loc (Row.Last) &
                Row.Stale_Held'Image & Row.Stale_Flat'Image & " " & Row.Any_Stale'Image & Num (Row.Change) &
                Optional (Row.Period_Return) & Loc (Row.Peak) & Num (Row.Loss) & F (Row.Drawdown_Fraction));
   end Print;
   procedure Print (Tag : String; Stats : P.Statistics) is
      W : P.Drawdown renames Stats.Maximum_Drawdown;
   begin
      Put_Line ("@" & Tag & Stats.Count'Image & Stats.Defined'Image & Stats.Undefined'Image &
                Stats.Stale_Valuations'Image & Num (Stats.Net_Profit) & F (Stats.Total_Return) &
                Optional (Stats.Mean) & Optional (Stats.Deviation) & Optional (Stats.Sharpe) &
                Num (W.Loss) & F (W.Magnitude) & " " & W.Has_Loss'Image & " " & W.Recovered'Image &
                (if W.Has_Loss then Loc (W.Peak) & Loc (W.Trough) else "") &
                (if W.Recovered then Loc (W.Recovery) else ""));
   end Print;
   procedure Measure (S : P.Summary; Bytes : Long_Long_Integer; Elapsed : Duration) is
   begin
      pragma Assert (S.Releases.Count = X.Valuation_Count (Item) and S.Ending_Equity = X.Summary (Item).Final.Equity);
      Put_Line (Elapsed'Image & Peak_KiB'Image & Bytes'Image & S.Releases.Count'Image & S.Sessions.Count'Image &
                Num (S.Ending_Equity));
   end Measure;
begin
   if Mode = "summary" then
      declare
         S : constant P.Summary := P.Summarize (Item, Rate);
      begin
         Measure (S, S'Size / 8, To_Duration (Clock - Started));
      end;
      return;
   end if;
   declare
      Report : constant P.Report := P.Analyze (Item, Rate);
      Elapsed : constant Duration := To_Duration (Clock - Started);
      S : constant P.Summary := P.Summary_Of (Report);
   begin
      if Measuring then
         Measure (S, P.Retained_Bytes (Report), Elapsed);
         if Mode = "boundary" then
            pragma Assert (P.Summarize (Item, Rate) = S);
            pragma Assert (P.Session_At (Report, S.Sessions.Count).Last.Evaluation = S.Releases.Count);
            pragma Assert (P.Release_At (Report, S.Releases.Count).Last.Evaluation = S.Releases.Count);
         end if;
         return;
      end if;
      pragma Assert (P.Summarize (Item, Rate) = S and S.Replay_Digest = X.Replay_Digest (Item));
      pragma Assert (S.Ending_Equity = X.Summary (Item).Final.Equity and
                     S.Releases.Net_Profit = X.Summary (Item).Net_Profit and
                     S.Sessions.Net_Profit = S.Releases.Net_Profit);
      Put_Line ("@meta " & S.Replay_Digest & Loc (S.Baseline) & Num (S.Ending_Equity) &
                S.Stale_Held'Image & S.Stale_Flat'Image & S.Sessions_With_Stale'Image &
                S.Sessions_Per_Year'Image & Optional (S.Annualized_Volatility) &
                Optional (S.Annualized_Sharpe) & Optional (S.CAGR));
      Print ("releases", S.Releases);
      Print ("sessions", S.Sessions);
      for J in 1 .. S.Releases.Count loop
         Print ("r", P.Release_At (Report, J));
      end loop;
      --  Small oracle fixtures only. Cross-check the session projection
      --  against the real daily API without inventing daily release dates.
      declare
         Days : D.Observations (1 .. 64);
         function Match (Left, Right : D.Metric) return Boolean is
           (Left.Available = Right.Available and then
             (not Left.Available or else abs (Left.Value - Right.Value) <= 2.0E-12 * abs Right.Value));
      begin
         for J in 1 .. S.Sessions.Count loop
            declare
               Row : constant P.Point := P.Session_At (Report, J);
            begin
               Print ("s", Row);
               Days (J) := (Row.Last.Timing.Day, Row.Last.At_Time, Row.Last.Equity, Row.Stale_Held > 0);
            end;
         end loop;
         declare
            Other : constant D.Summary := D.Analyze
              (S.Baseline.Equity, S.Baseline.At_Time, Days (1 .. S.Sessions.Count), Rate);
            W : P.Drawdown renames S.Sessions.Maximum_Drawdown;
         begin
            pragma Assert (S.Sessions.Net_Profit = Other.Net_Profit and S.Sessions.Total_Return = Other.Total_Return
                           and S.Sessions.Undefined = Other.Undefined_Returns
                           and S.Sessions.Stale_Valuations = Other.Stale_Valuations);
            pragma Assert (Other.Maximum_Drawdown =
              (if W.Has_Loss then (True, W.Magnitude, W.Peak.At_Time, W.Trough.At_Time) else (False, 0.0)));
            pragma Assert (S.CAGR = Other.CAGR and Match (S.Annualized_Volatility, Other.Annualized_Volatility)
                           and Match (S.Annualized_Sharpe, Other.Sharpe));
         end;
      end;
   end;
end Performance;
