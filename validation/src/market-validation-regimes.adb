--  SPDX-License-Identifier: Apache-2.0

with Ada.Numerics.Generic_Elementary_Functions;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with GNAT.SHA256;
with Market.Bars;
with Market.Validation.Training; use Market.Validation.Training;

package body Market.Validation.Regimes is
   subtype Real is Perf.Ratio;
   use type Real, Bars.Price_Adjustment;
   package Math is new Ada.Numerics.Generic_Elementary_Functions (Real);
   package H renames GNAT.SHA256;

   function Reference (Item : Timeline) return Storage.Series is (Item.Key);
   function Identity (Item : Timeline) return Optimization.Digest is (Item.ID);
   function Count (Item : Timeline) return Positive is (Positive (Item.Data.Length));
   function Row (Item : Timeline; Index : Positive) return Classification is (Item.Data.Element (Index));
   function Summary (Item : Timeline; Label : Regime) return Coverage is (Item.Stats (Label));
   function Frequency (Item : Timeline; Why : Reason) return Natural is (Item.Totals (Why));

   --  Translate the admission error here, before elaborating the classifier's
   --  dependent bounds (its statement handlers cannot catch elaboration errors).
   function Releases (Input : Replay.Snapshot) return Natural is
   begin
      return Replay.Release_Count (Input);
   exception
      when Replay.Not_Admitted => raise Invalid_Reference;
   end Releases;

   function Classify
     (Input : Replay.Snapshot; Slot : Positive; Schedule : Backtest.Execution_Schedule;
      First : Positive; Rules : Policy; Limits : Budget) return Timeline
   is
      --  18-digit prices times positive 32-bit basis points fit in 128 bits.
      type Units is range -(10 ** 29) .. 10 ** 29;
      N : constant Natural := Releases (Input);
      Length : constant Integer := N - First + 1;
      Capacity : constant Positive := 1 + Positive'Max (Rules.Trend, Rules.Window);
      type Buffer is array (Natural range <>) of Units;
      Hash : H.Context := H.Initial_Context;
      Previous : Regime := Unknown;
      Run : Natural := 0;
      Last_Missing : Natural := 0;
      Key : Storage.Series;

      procedure Record_Row (Result : in out Timeline; C : Classification) is
         S : Coverage renames Result.Stats (C.Label);
         Edges : Counts renames Result.Stats (Previous).To_Label;
      begin
         if C.Ordinal > 1 then
            Edges (C.Label) := Edges (C.Label) + 1;
         end if;
         if C.Ordinal = 1 or else Previous /= C.Label then
            Run := 0;
            S.Episodes := S.Episodes + 1;
         end if;
         Previous := C.Label;
         Run := Run + 1;
         S.Longest := Natural'Max (Run, S.Longest);
         if S.First = 0 then
            S.First := C.Ordinal;
         end if;
         S.Last := C.Ordinal;
         S.Sessions := S.Sessions + 1;
         for Why in Reason loop
            if (if Why = Ready then C.Label /= Unknown
                else C.Change.Status = Why or C.Sigma.Status = Why)
            then
               Result.Totals (Why) := Result.Totals (Why) + 1;
            end if;
         end loop;
         Frame (Hash, C.Change.Status'Image);
         Frame (Hash, C.Sigma.Status'Image);
         Frame (Hash, C.Trend'Image);
         Frame (Hash, C.Risk'Image);
         Frame (Hash, C.Label'Image);
         Result.Data.Append (C);
      end Record_Row;
   begin
      if Length < 1 or else Schedule'Length /= N or else Slot > Replay.Series_Count (Input) then
         raise Invalid_Reference;
      elsif N > Limits.Source or Length > Limits.Evaluation or Length > Limits.Rows
        or Limits.Regimes < 7 or Limits.Transitions < 49
      then
         raise Limit_Exceeded;
      end if;
      Key := Replay.Key_At (Input, Slot);
      if Key.Adjustment /= Bars.Raw or Key.Timeframe /= "1Day" or Key.Currency /= "USD" then
         raise Invalid_Reference;
      end if;
      Frame (Hash, "market-regimes-prior-open-v1");
      Frame (Hash, Replay.Digest (Input));
      Frame (Hash, Slot'Image);
      Frame (Hash, First'Image);
      Frame (Hash, Rules.Trend'Image);
      Frame (Hash, Rules.Trend_Bps'Image);
      Frame (Hash, Rules.Window'Image);
      Frame (Hash, Rules.Volatility_Bps'Image);
      Frame (Hash, Rules.Periods'Image);
      for I in 1 .. N loop
         declare
            O : Backtest.Session_Opening renames Schedule (Schedule'First + I - 1);
            D : constant Collection.Session := Replay.Scheduled_Session (Input, I);
         begin
            Bars.Validate_Timestamp (O.Opens_At);
            if O.Day /= D.Day or O.Opens_At (1 .. 10) /= D.Day or O.Opens_At < D.Label_UTC
              or O.Opens_At >= D.Eligible_UTC
            then
               raise Invalid_Reference;
            end if;
            Frame (Hash, O.Opens_At);
         end;
      end loop;
      return Result : Timeline do
         Result.Key := Key;
         Result.Data.Reserve_Capacity (Ada.Containers.Count_Type (Length));
         declare
            Ring : Buffer (0 .. Capacity - 1);
            function Price (I : Positive) return Units is (Ring (I mod Capacity));

            procedure Evaluate (I : Positive) is
               O : Backtest.Session_Opening renames Schedule (Schedule'First + I - 1);
               Last : constant Natural := I - 1;
               C : Classification := (I - First + 1, I, O, Replay.Scheduled_Session (Input, I), others => <>);
               function Window (Lag : Positive) return Reading is
               begin
                  if Last <= Lag then
                     return (Status => Insufficient_History);
                  elsif Replay.Scheduled_Session (Input, Last).Eligible_UTC >= O.Opens_At then
                     return (Status => Not_Released);
                  elsif Last_Missing >= Last - Lag then
                     return (Status => Missing_Bar);
                  end if;
                  return (Ready, 0.0, Replay.Scheduled_Session (Input, Last - Lag),
                          Replay.Scheduled_Session (Input, Last));
               end Window;
            begin
               C.Change := Window (Rules.Trend);
               C.Sigma := Window (Rules.Window);
               if C.Change.Status = Ready then
                  declare
                     Base : constant Units := Price (Last - Rules.Trend);
                     Move : constant Units := Price (Last) - Base;
                     Bound : constant Units := Base * Units (Rules.Trend_Bps);
                  begin
                     C.Change.Value := Real (Move) / Real (Base);
                     C.Trend := (if Move * 10_000 >= Bound then Rising
                                 elsif Move * 10_000 <= -Bound then Falling else Sideways);
                  end;
               end if;
               if C.Sigma.Status = Ready then
                  declare
                     Start : constant Positive := Last - Rules.Window;
                     Mean, M2 : Real := 0.0;
                  begin
                     --  Recenter each complete window; never subtract large
                     --  rolling squared sums or retain drift across a gap.
                     for J in Start + 1 .. Last loop
                        declare
                           X : constant Real := Real (Price (J) - Price (J - 1)) / Real (Price (J - 1));
                           Diff : constant Real := X - Mean;
                        begin
                           Mean := Mean + Diff / Real (J - Start);
                           M2 := M2 + Diff * (X - Mean);
                        end;
                     end loop;
                     C.Sigma.Value := Math.Sqrt (M2 / Real (Rules.Window - 1)) * Math.Sqrt (Real (Rules.Periods));
                     C.Risk := (if C.Sigma.Value >= Real (Rules.Volatility_Bps) / 10_000.0 then High else Low);
                  end;
               end if;
               if C.Trend /= Unclassified and C.Risk /= Unmeasured then
                  C.Label := (case C.Trend is
                                 when Rising => (if C.Risk = High then Rising_High else Rising_Low),
                                 when Falling => (if C.Risk = High then Falling_High else Falling_Low),
                                 when Sideways => (if C.Risk = High then Sideways_High else Sideways_Low),
                                 when Unclassified => Unknown);
               end if;
               Record_Row (Result, C);
            end Evaluate;
         begin
            for I in 1 .. N loop
               declare
                  Close : Units := 0;
                  procedure Read (Item : Bars.Bar) is
                  begin
                     Close := Units'Integer_Value (Bars.Close_Price (Item));
                  end Read;
               begin
                  --  Zero denotes absence, not a price. Read only after classification.
                  if I >= First then
                     Evaluate (I);
                  end if;
                  Replay.Visit_Observation (Input, I, Slot, Read'Access);
                  if Close = 0 then
                     Last_Missing := I;
                  end if;
                  Ring (I mod Capacity) := Close;
               end;
            end loop;
         end;
         for S of Result.Stats loop
            S.Fraction := (True, Real (S.Sessions) / Real (Length));
            if S.Episodes > 0 then
               S.Mean_Length := (True, Real (S.Sessions) / Real (S.Episodes));
            end if;
         end loop;
         Result.ID := H.Digest (Hash);
      end return;
   exception
      when Replay.Not_Admitted | Bars.Invalid_Bar => raise Invalid_Reference;
   end Classify;
end Market.Validation.Regimes;
