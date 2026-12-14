# Historical bootstrap and block sensitivity

Run `make demo-validation-statistics` from the repository root. This program
uses invented equity and a fixed seed. The paired strategy earns a profit but
lags its benchmark. Compare the 95th percentile of drawdown across methods;
the 24-period scenario is not a confidence interval. See the
[robustness guide](https://github.com/zackboll/ada-market-framework/blob/main/docs/statistical-robustness.md).

```ada
--  SPDX-License-Identifier: Apache-2.0
--  Demonstrate synthetic historical and scenario distributions. Run without
--  arguments; success exits zero. See docs/guides/example-statistics.md.

with Ada.Calendar; use Ada.Calendar;
with Ada.Calendar.Formatting;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Backtest;
with Market.Backtest.Money;
with Market.Collection;
with Market.Validation.Statistics.Bootstrap;

procedure Example_Statistics is
   package S renames Market.Validation.Statistics;
   package B renames S.Bootstrap;
   package F renames S.Performance;
   package M renames Market.Backtest.Money;
   use type F.Ratio;
   type Amounts is array (Market.Backtest.Schedule_Index range <>) of M.Amount;
   type Display is delta 0.001 digits 10;
   Start : constant Market.Collection.Timestamp := "2024-01-01T14:30:00Z";
   First : constant Time := Ada.Calendar.Formatting.Time_Of (2024, 1, 1);
   Limits : constant B.Budget := (12, 500, 24, 12_000, 3, 2, 0, 10_600);

   function Series (Equity : Amounts) return F.Observations is
   begin
      return Rows : F.Observations (Equity'Range) do
         for I in Rows'Range loop
            declare
               Day : constant Market.Collection.Date := Ada.Calendar.Formatting.Image (First + Duration (86_400 * (I - 1))) (1 .. 10);
            begin
               Rows (I) := (Day, Day & "T21:00:00Z", Equity (I), False);
            end;
         end loop;
      end return;
   end Series;

   function Show (X : F.Metric) return String is
     (if X.Available then Display'Image (Display (X.Value)) else " unavailable");

   procedure Report (Item : S.Source; Block, Horizon : Positive; Infer : Boolean) is
      C : constant B.Configuration :=
        (Boolean'Pos (Infer), 2, 2, (if Block = 1 then B.Independent else B.Circular_Block),
         500, Horizon, Block, 271_828, 252, S.Reject_Stale, 5_000, False,
         (if Infer then [1 => 9_500] else [1 .. 0 => 0]), [5_000, 9_500],
         [(B.Negative_Return, 0), (B.Negative_Excess, 0)]);
      E : constant B.Result := B.Run (Item, C, Limits);
      procedure Show_Interval (K : B.Statistic) is
         CI : constant B.Confidence_Interval := B.Interval (E, K, 1);
         Width : constant F.Metric := (if CI.Lower.Available and CI.Upper.Available then
              (True, CI.Upper.Value - CI.Lower.Value) else (Available => False));
      begin
         Put_Line ("  95% " & K'Image & " interval:" & Show (CI.Lower) & " to" & Show (CI.Upper) &
                   " width:" & Show (Width));
      end Show_Interval;
   begin
      Put_Line ("Block" & Block'Image & ", horizon" & Horizon'Image & ": " & B.Interpretation_Of (E)'Image);
      Put_Line ("  Historical return:" & Show (B.Historical (E) (B.Total_Return)) &
                "  bootstrap median:" & Show (B.Distribution (E, B.Total_Return).Median));
      Put_Line ("  Drawdown median / P95:" & Show (B.Percentile (E, B.Maximum_Drawdown, 1)) &
                " /" & Show (B.Percentile (E, B.Maximum_Drawdown, 2)));
      Put_Line ("  Loss frequency:" & Show (B.Frequency_At (E, 1).Fraction) &
                "  benchmark underperformance:" & Show (B.Frequency_At (E, 2).Fraction));
      if Infer then
         Show_Interval (B.Total_Return);
         Show_Interval (B.Sharpe);
         if S.Source_Evidence (Item).Paired then
            Show_Interval (B.Information_Ratio);
         end if;
      end if;
   end Report;

   Constant_Gain : constant S.Source := S.Capture
     (10_000, Start, Series ([11_000, 12_100, 13_310, 14_641]), 252, S.Reject_Stale, 12);
   Clustered : constant S.Source := S.Capture_Paired
     (10_000, 20_000, Start,
      Series ([11_000, 12_100, 13_310, 14_641, 13_176, 11_858, 10_672, 9_605, 10_566, 11_622, 12_785, 14_064]),
      Series ([22_202, 24_666, 27_455, 30_365, 27_781, 25_155, 22_985, 20_664, 22_999, 25_455, 28_336, 31_340]),
      252, 252, S.Reject_Stale, 12);
begin
   Put_Line ("Synthetic data only; fixed seed 271828; fractions, not percents");
   Put_Line ("Constant positive return; a constant sample has no Sharpe ratio");
   Report (Constant_Gain, 1, 4, True);
   Put_Line ("Volatile profitable strategy with clustered losses; rising matched benchmark outperforms");
   for Block of B.Indices'[1, 3, 5] loop
      Report (Clustered, Block, 12, True);
   end loop;
   Put_Line ("Different-horizon scenario (not a confidence interval)");
   Report (Clustered, 3, 24, False);
end Example_Statistics;
```

```text
Synthetic data only; fixed seed 271828; fractions, not percents
Constant positive return; a constant sample has no Sharpe ratio
Block 1, horizon 4: HISTORICAL_HORIZON
  Historical return: 0.464  bootstrap median: 0.464
  Drawdown median / P95: 0.000 / 0.000
  Loss frequency: 0.000  benchmark underperformance: unavailable
  95% TOTAL_RETURN interval: 0.464 to 0.464 width: 0.000
  95% SHARPE interval: unavailable to unavailable width: unavailable
Volatile profitable strategy with clustered losses; rising matched benchmark outperforms
Block 1, horizon 12: HISTORICAL_HORIZON
  Historical return: 0.406  bootstrap median: 0.406
  Drawdown median / P95: 0.190 / 0.363
  Loss frequency: 0.182  benchmark underperformance: 1.000
  95% TOTAL_RETURN interval:-0.229 to 1.568 width: 1.797
  95% SHARPE interval:-2.572 to 22.911 width: 25.483
  95% INFORMATION_RATIO interval:-65.529 to-19.225 width: 46.304
Block 3, horizon 12: HISTORICAL_HORIZON
  Historical return: 0.406  bootstrap median: 0.406
  Drawdown median / P95: 0.271 / 0.484
  Loss frequency: 0.258  benchmark underperformance: 1.000
  95% TOTAL_RETURN interval:-0.484 to 2.138 width: 2.623
  95% SHARPE interval:-8.774 to 45068.958 width: 45077.732
  95% INFORMATION_RATIO interval:-54.985 to-19.754 width: 35.231
Block 5, horizon 12: HISTORICAL_HORIZON
  Historical return: 0.406  bootstrap median: 0.406
  Drawdown median / P95: 0.271 / 0.484
  Loss frequency: 0.260  benchmark underperformance: 1.000
  95% TOTAL_RETURN interval:-0.369 to 2.138 width: 2.508
  95% SHARPE interval:-5.375 to 43944.258 width: 43949.634
  95% INFORMATION_RATIO interval:-53.673 to-20.167 width: 33.505
Different-horizon scenario (not a confidence interval)
Block 3, horizon 24: SCENARIO
  Historical return: 0.406  bootstrap median: 0.977
  Drawdown median / P95: 0.347 / 0.612
  Loss frequency: 0.158  benchmark underperformance: 1.000
```
