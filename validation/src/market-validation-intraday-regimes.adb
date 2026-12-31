--  SPDX-License-Identifier: Apache-2.0

with Ada.Numerics.Generic_Elementary_Functions;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with GNAT.SHA256;
with Market.Bars;
with Market.Validation.Training; use Market.Validation.Training;

package body Market.Validation.Intraday.Regimes is
   use Daily;
   subtype Real is Perf.Ratio;
   use type Real, Bars.Price_Adjustment;
   package Math is new Ada.Numerics.Generic_Elementary_Functions (Real);
   package H renames GNAT.SHA256;

   function Reference (Item : Timeline) return Provenance is (Item.Key);
   function Identity (Item : Timeline) return Optimization.Digest is (Item.ID);
   function Count (Item : Timeline) return Positive is (Positive (Item.Data.Length));
   function Row (Item : Timeline; Index : Positive) return Classification is (Item.Data.Element (Index));
   function Summary (Item : Timeline; Label : Regime) return Coverage is (Item.Stats (Label));
   function Frequency (Item : Timeline; Why : Reason) return Natural is (Item.Totals (Why));

   --  Disjoint centered moments. A reversed suffix of the preceding
   --  block and a forward prefix of the current block span exactly Window
   --  returns. Never subtract a departing extreme from a running variance.
   type Moments is record
      N : Natural := 0;
      Mean, M2 : Real := 0.0;
   end record;

   procedure Push (M : in out Moments; X : Real) is
      Diff : constant Real := X - M.Mean;
   begin
      M.N := M.N + 1;
      M.Mean := M.Mean + Diff / Real (M.N);
      M.M2 := M.M2 + Diff * (X - M.Mean);
   end Push;

   function Squares (A, B : Moments) return Real is
     (A.M2 + B.M2 + (A.Mean - B.Mean) ** 2 * Real (A.N) * Real (B.N) / Real (A.N + B.N));

   function Classify
     (Input : not null access constant Minute.Snapshot; Slot, First, Last : Positive;
      Endpoints : Endpoint_Policy; Rules : Daily.Policy; Limits : Budget) return Timeline
   is
      --  At most 18 decimal price digits times a positive 32-bit threshold.
      type Units is range -(10 ** 29) .. 10 ** 29;
      Capacity : constant Positive := 1 + Positive'Max (Rules.Trend, Rules.Window);
      Hash, Clock : H.Context := H.Initial_Context;
      Days, Length, Run, Last_Missing : Natural := 0;
      Previous : Regime := Unknown;
      Key : Storage.Series;
      function Scheduled (I : Positive) return Minute.Release is (Minute.Scheduled (Input.all, I));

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
      if Last < First or else Last > Minute.Totals (Input.all).Releases or else Slot > Minute.Series_Count (Input.all) then
         raise Invalid_Reference;
      elsif Minute.Totals (Input.all).Releases > Limits.Source or Capacity > Limits.Lookback
        or Limits.Transitions < 49
      then
         raise Limit_Exceeded;
      end if;
      Key := Minute.Key_At (Input.all, Slot);
      if Key.Adjustment /= Bars.Raw or Key.Timeframe /= "1Min" or Key.Currency /= "USD" then
         raise Invalid_Reference;
      end if;
      Frame (Clock, "market-minute-regime-clock-v1");
      for I in 1 .. Last loop
         declare
            T : constant Minute.Release := Scheduled (I);
            New_Day : constant Boolean := I = 1 or else Scheduled (I - 1).Day /= T.Day;
         begin
            Days := Days + Boolean'Pos (New_Day);
            if I >= First then
               Length := Length + Boolean'Pos (I = First or New_Day);
               Frame (Clock, T.Day);
               Frame (Clock, T.Label);
               Frame (Clock, T.Available_At);
            end if;
         end;
      end loop;
      if Days > Limits.Sessions or Length > Limits.Rows then
         raise Limit_Exceeded;
      end if;
      Frame (Hash, "market-regimes-minute-prior-open-v1");
      Frame (Hash, Minute.Digest (Input.all));
      Frame (Hash, Slot'Image);
      Frame (Hash, First'Image);
      Frame (Hash, Last'Image);
      Frame (Hash, Endpoints'Image);
      Frame (Hash, H.Digest (Clock));
      Frame (Hash, Rules.Trend'Image);
      Frame (Hash, Rules.Trend_Bps'Image);
      Frame (Hash, Rules.Window'Image);
      Frame (Hash, Rules.Volatility_Bps'Image);
      Frame (Hash, Rules.Periods'Image);
      return Result : Timeline do
         Result.Key := (Key, Slot, Minute.Digest (Input.all), H.Digest (Clock), Rules, Endpoints);
         Result.Data.Reserve_Capacity (Ada.Containers.Count_Type (Length));
         declare
            Cursor : Minute.Session := Minute.Initialize (Input);
            Batch : Minute.Batch;
            --  Missing prices occupy their own slot. Missing returns are
            --  zero placeholders only inside windows barred by Last_Missing.
            Price : array (0 .. Capacity - 1) of Units;
            Ends : array (0 .. Capacity - 1) of Positive;
            Values : array (1 .. Rules.Window) of Real;
            Suffix : array (1 .. Rules.Window) of Moments;
            Prefix : Moments;
            Prior : Natural := 0;
            function Close (I : Positive) return Units is (Price (I mod Capacity));
            function Stamp (I : Positive) return Minute.Release is (Scheduled (Ends (I mod Capacity)));

            procedure Store (Sequence : Positive) is
               Value : constant Units := (if Minute.Available (Batch, Slot) then
                 Units'Integer_Value (Bars.Close_Price (Minute.Observation (Batch, Slot))) else 0);
               X : Real := 0.0;
               Tail : Moments;
            begin
               if Prior > 0 then
                  if Prefix.N = Rules.Window then
                     for J in reverse Values'Range loop
                        Push (Tail, Values (J));
                        Suffix (J) := Tail;
                     end loop;
                     Prefix := (others => <>);
                  end if;
                  if Value /= 0 and Close (Prior) /= 0 then
                     X := Real (Value - Close (Prior)) / Real (Close (Prior));
                  end if;
                  Push (Prefix, X);
                  Values (Prefix.N) := X;
               end if;
               Prior := Prior + 1;
               if Value = 0 then
                  Last_Missing := Prior;
               end if;
               Price (Prior mod Capacity) := Value;
               Ends (Prior mod Capacity) := Sequence;
            end Store;

            procedure Evaluate (I, J : Positive) is
               O : constant Minute.Release := Scheduled (I);
               C : Classification := (Result.Data.Last_Index + 1, O, Scheduled (J), others => <>);
               function Window (Lag : Positive) return Reading is
               begin
                  if Prior <= Lag then
                     return (others => <>);
                  end if;
                  --  One lag applies to the entire replay. The latest
                  --  endpoint therefore has the latest modeled publication.
                  return (Status => (if Stamp (Prior).Available_At >= O.Label then Not_Released
                                     elsif Last_Missing >= Prior - Lag then Missing_Bar else Ready),
                          First => Stamp (Prior - Lag), Last => Stamp (Prior), Value => <>);
               end Window;
            begin
               C.Change := Window (Rules.Trend);
               C.Sigma := Window (Rules.Window);
               if C.Change.Status = Ready then
                  declare
                     Base : constant Units := Close (Prior - Rules.Trend);
                     Move : constant Units := Close (Prior) - Base;
                     Bound : constant Units := Base * Units (Rules.Trend_Bps);
                  begin
                     C.Change.Value := (True, Real (Move) / Real (Base));
                     C.Trend := (if Move * 10_000 >= Bound then Rising
                                 elsif Move * 10_000 <= -Bound then Falling else Sideways);
                  end;
               end if;
               if C.Sigma.Status = Ready then
                  declare
                     M2 : constant Real := (if Prefix.N = Rules.Window then Prefix.M2
                                            else Squares (Suffix (Prefix.N + 1), Prefix));
                     Sigma : constant Real := Math.Sqrt (M2 / Real (Rules.Window - 1)) * Math.Sqrt (Real (Rules.Periods));
                  begin
                     C.Sigma.Value := (True, Sigma);
                     C.Risk := (if Sigma >= Real (Rules.Volatility_Bps) / 10_000.0 then High else Low);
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
            declare
               I : Positive := 1;
               J : Positive;
            begin
               while I <= Last loop
                  J := I;
                  while J < Last and then Scheduled (J + 1).Day = Scheduled (I).Day loop
                     J := J + 1;
                  end loop;
                  if J >= First then
                     Evaluate (Positive'Max (I, First), J);
                  end if;
                  exit when J = Last;
                  for K in I .. J loop
                     Minute.Advance (Cursor, Batch);
                  end loop;
                  Store (J);
                  I := J + 1;
               end loop;
            end;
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
end Market.Validation.Intraday.Regimes;
