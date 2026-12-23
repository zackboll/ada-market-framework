--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers;
with Ada.Strings.Fixed;
with Market.Bars;
with Market.Replay;

package body Market.Validation.Statistics is
   package Money renames Backtest.Money;
   package Ledger renames Backtest.Portfolios;
   package Relative renames Backtest.Performance.Relative;
   package Hashes renames GNAT.SHA256;
   use type Money.Amount;
   subtype Paired_Row is Observation (True);
   subtype Single_Row is Observation (False);

   procedure Frame (Hash : in out Hashes.Context; Value : String) is
   begin
      Hashes.Update (Hash, Ada.Strings.Fixed.Trim (Value'Length'Image, Ada.Strings.Left) & ":" & Value);
   end Frame;

   function Source_Evidence (Item : Source) return Evidence is (Item.Info);
   function At_Ordinal (Item : Source; Index : Positive) return Observation is (Item.Data (Index));
   function Session_Count (Item : Source) return Natural is (Natural (Item.Sessions.Length));
   function Session_At (Item : Source; Index : Positive) return Session_Evidence is (Item.Sessions (Index));
   --  Rows holds one pointer per reserved slot and one allocated element each.
   function Retained_Bytes (Item : Source) return Long_Long_Integer is
     (Long_Long_Integer (Item'Size + Natural (Item.Data.Capacity) * Standard'Address_Size) / 8
      + Long_Long_Integer (Item.Data.Length) *
        Long_Long_Integer ((if Item.Info.Paired then Paired_Row'Size else Single_Row'Size) / 8)
      + Long_Long_Integer (Item.Sessions.Capacity) * Long_Long_Integer (Session_Evidence'Size / 8));

   procedure Check_Count (Count, Max_Source : Natural) is
   begin
      if Count = 0 then
         raise Invalid_Source with "empty_series";
      elsif Count > Max_Source or else Count > Replay.Max_Sessions then
         raise Limit_Exceeded with "source_count";
      end if;
   end Check_Count;

   function Contract
     (Settings : Backtest.Portfolios.Configuration; Count : Positive;
      Read : not null access function (Index : Positive) return Backtest.Session_Opening) return Digest
   is
      H : Hashes.Context := Hashes.Initial_Context;
   begin
      Frame (H, "market-comparison-contract-v1");
      Frame (H, Settings.Model'Image);
      Frame (H, Settings.Slippage'Image);
      Frame (H, Settings.Commission.Fixed'Image);
      Frame (H, Settings.Commission.Rate'Image);
      for I in 1 .. Count loop
         declare
            O : constant Backtest.Session_Opening := Read (I);
         begin
            Frame (H, O.Day);
            Frame (H, O.Opens_At);
         end;
      end loop;
      return Hashes.Digest (H);
   end Contract;

   function Build
     (Count : Positive; Initial, Benchmark_Initial : Money.Amount; Funding : Collection.Timestamp;
      Periods : Performance.Periods_Per_Year; Policy : Stale_Policy; Parent, Origin : Digest;
      Strategy : not null access function (Index : Positive) return Mark;
      Benchmark : access function (Index : Positive) return Mark := null) return Source
   is
      H : Hashes.Context := Hashes.Initial_Context;
      Prior_S : Money.Amount := Initial;
      Prior_B : Money.Amount := Benchmark_Initial;
      Prior_Time : Collection.Timestamp := Funding;
      Prior_Day : Collection.Date := (others => ' ');
      Prior_Sequence : Natural := 0;
      Paired : constant Boolean := Benchmark /= null;
      procedure Add (Value : String) is
      begin
         Frame (H, Value);
      end Add;
   begin
      if Initial <= 0 or else (Paired and then Benchmark_Initial <= 0) then
         raise Invalid_Source with "nonpositive_funding";
      end if;
      if Origin /= No_Origin then
         for C of Origin loop
            if C not in '0' .. '9' | 'a' .. 'f' then
               raise Invalid_Source with "invalid_origin_digest";
            end if;
         end loop;
      end if;
      Bars.Validate_Timestamp (Funding);
      Add ("market-bootstrap-source-v1");
      Add (Parent);
      Add (Origin);
      Add (Funding);
      Add (Periods'Image);
      Add (Policy'Image);
      Add (Paired'Image);
      Add (Count'Image);
      Add (Money.Image (Initial));
      Add (Money.Image (Benchmark_Initial));
      return Output : Source do
         Output.Info := (Count, Paired, Funding, Periods, Policy, 0, 0, 0, 0, Parent, Origin, No_Origin);
         Output.Data.Reserve_Capacity (Ada.Containers.Count_Type (Count));
         for I in 1 .. Count loop
            declare
               S : constant Mark := Strategy (I);
               B : constant Mark := (if Paired then Benchmark (I) else (I, S.Day, S.At_Time, 0, 0));
               SR : constant Period_Return := (Prior_S, S.Equity, Performance.Period_Return (Prior_S, S.Equity), S.Stale);
               BR : constant Period_Return := (Prior_B, B.Equity, Performance.Period_Return (Prior_B, B.Equity), B.Stale);
            begin
               Bars.Validate_Timestamp (S.Day & "T00:00:00Z");
               Bars.Validate_Timestamp (S.At_Time);
               if S.Day <= Prior_Day or else S.At_Time <= Prior_Time or else S.Sequence <= Prior_Sequence then
                  raise Invalid_Source with "nonchronological_equity";
               elsif Paired and then (S.Day /= B.Day or else S.At_Time /= B.At_Time) then
                  raise Invalid_Source with "mismatched_releases";
               elsif Policy = Reject_Stale and then (S.Stale /= 0 or else B.Stale /= 0) then
                  raise Stale_Source with "retained_marks";
               end if;
               Output.Info.Strategy_Stale := Output.Info.Strategy_Stale + Boolean'Pos (S.Stale /= 0);
               Output.Info.Benchmark_Stale := Output.Info.Benchmark_Stale + Boolean'Pos (B.Stale /= 0);
               Output.Info.Either_Stale := Output.Info.Either_Stale + Boolean'Pos (S.Stale /= 0 or else B.Stale /= 0);
               Output.Info.Undefined := Output.Info.Undefined +
                 Boolean'Pos (not SR.Change.Available or else (Paired and then not BR.Change.Available));
               if Paired then
                  Output.Data.Append (Observation'(True, I, S.Sequence, S.Day, S.At_Time, SR, BR));
               else
                  Output.Data.Append (Observation'(False, I, S.Sequence, S.Day, S.At_Time, SR));
               end if;
               Add (I'Image);
               Add (S.Sequence'Image);
               Add (S.Day);
               Add (S.At_Time);
               Add (Money.Image (S.Equity));
               Add (S.Stale'Image);
               if Paired then
                  Add (Money.Image (B.Equity));
                  Add (B.Stale'Image);
               end if;
               Prior_S := S.Equity;
               Prior_B := B.Equity;
               Prior_Time := S.At_Time;
               Prior_Day := S.Day;
               Prior_Sequence := S.Sequence;
            end;
         end loop;
         Output.Info.ID := Hashes.Digest (H);
      end return;
   exception
      when Bars.Invalid_Bar | Performance.Invalid_Series =>
         raise Invalid_Source with "invalid_equity_or_timestamp";
   end Build;

   function Capture
     (Initial : Money.Amount; Baseline_At : Collection.Timestamp;
      Items : Performance.Observations; Periods : Performance.Periods_Per_Year;
      Policy : Stale_Policy; Max_Source : Natural; Origin : Digest := No_Origin) return Source
   is
      function Read (Index : Positive) return Mark is
         V : Performance.Observation renames Items (Items'First + (Index - 1));
      begin
         return (Index, V.Day, V.At_Time, V.Equity, Boolean'Pos (V.Stale));
      end Read;
   begin
      Check_Count (Items'Length, Max_Source);
      return Build (Items'Length, Initial, 0, Baseline_At, Periods, Policy, No_Origin, Origin, Read'Access);
   end Capture;

   function Capture_Paired
     (Strategy_Initial, Benchmark_Initial : Money.Amount; Baseline_At : Collection.Timestamp;
      Strategy, Benchmark : Performance.Observations;
      Strategy_Periods, Benchmark_Periods : Performance.Periods_Per_Year;
      Policy : Stale_Policy; Max_Source : Natural; Origin : Digest := No_Origin) return Source
   is
      function Read (Items : Performance.Observations; Index : Positive) return Mark is
         V : Performance.Observation renames Items (Items'First + (Index - 1));
      begin
         return (Index, V.Day, V.At_Time, V.Equity, Boolean'Pos (V.Stale));
      end Read;
      function Read_S (Index : Positive) return Mark is (Read (Strategy, Index));
      function Read_B (Index : Positive) return Mark is (Read (Benchmark, Index));
   begin
      Check_Count (Strategy'Length, Max_Source);
      if Strategy'Length /= Benchmark'Length or else Strategy_Periods /= Benchmark_Periods then
         raise Invalid_Source with "incompatible_series";
      end if;
      return Build (Strategy'Length, Strategy_Initial, Benchmark_Initial, Baseline_At, Strategy_Periods,
                    Policy, No_Origin, Origin, Read_S'Access, Read_B'Access);
   end Capture_Paired;

   function Capture
     (Item : Ledger.Result; Policy : Stale_Policy; Max_Source : Natural; Origin : Digest := No_Origin) return Source
   is
      Count : constant Natural := Ledger.Release_Count (Item, Replay.Evaluation);
      Settings : constant Ledger.Configuration := Ledger.Settings_Of (Item);
      H : Hashes.Context := Hashes.Initial_Context;
      function Opening (Index : Positive) return Backtest.Session_Opening is
        (Ledger.Session_At (Item, Ledger.Valuation_At (Item, Index).Sequence).Opening);
      procedure Append (Bytes : String) is
      begin
         Hashes.Update (H, Bytes);
      end Append;
      function Read (Index : Positive) return Mark is
         V : constant Ledger.Valuation := Ledger.Valuation_At (Item, Index);
      begin
         return (V.Sequence, V.Day, V.At_Time, V.Account.Equity, V.Stale_Holdings);
      end Read;
   begin
      Check_Count (Count, Max_Source);
      Ledger.Write_Trace (Item, Append'Access);
      return Result : Source := Build (Count, Settings.Starting_Capital, 0,
                    Ledger.Session_At (Item, Ledger.Valuation_At (Item, 1).Sequence).Opening.Opens_At,
                    Settings.Periods, Policy, Hashes.Digest (H), Origin, Read'Access) do
         Result.Alignment := Contract (Settings, Count, Opening'Access);
      end return;
   end Capture;

   function Capture
     (Item : Backtest.Benchmarks.Result; Policy : Stale_Policy; Max_Source : Natural;
      Origin : Digest := No_Origin) return Source
   is
      E : constant Backtest.Benchmarks.Evidence := Backtest.Benchmarks.Execution (Item);
   begin
      Check_Count (Backtest.Benchmarks.Scheduled_Count (Item), Max_Source);
      declare
         function Opening (Index : Positive) return Backtest.Session_Opening is
           (Backtest.Benchmarks.Opening_At (Item, Index));
         Curve : constant Relative.Result := Backtest.Benchmarks.Analytics (Item);
         R : constant Relative.Report := Relative.Summary_Of (Curve);
         function Read_S (Index : Positive) return Mark is
            V : constant Relative.Pair := Relative.Pair_At (Curve, Index);
         begin
            return (Index, V.Day, V.At_Time, V.Strategy_Equity, Boolean'Pos (V.Strategy_Stale));
         end Read_S;
         function Read_B (Index : Positive) return Mark is
            V : constant Relative.Pair := Relative.Pair_At (Curve, Index);
         begin
            return (Index, V.Day, V.At_Time, V.Benchmark_Equity, Boolean'Pos (V.Benchmark_Stale));
         end Read_B;
      begin
         return Result : Source := Build (R.Scheduled, R.Strategy_Start, R.Benchmark_Start, Relative.Funding_Time (Curve),
                       R.Periods, Policy, E.Comparison_ID, Origin, Read_S'Access, Read_B'Access) do
            Result.Alignment := Contract (E.Strategy_Settings, R.Scheduled, Opening'Access);
         end return;
      end;
   end Capture;
end Market.Validation.Statistics;