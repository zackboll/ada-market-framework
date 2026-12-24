--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Market.Bars;
with Market.Indicators.SMA;
with Market.Indicators.EMA;
with Market.Indicators.Bollinger;
with Market.Indicators.RSI;
with Market.Indicators.MACD;
with Market.Indicators.ATR;

package body Market.Analysis is
   package I renames Indicators;

   procedure Validate (Options : Settings) is
      Averages : Natural := 0;
   begin
      if Options'Length not in 1 .. Max_Instances then
         raise I.Invalid_Parameter;
      end if;
      for J in Options'Range loop
         declare
            C : Configuration renames Options (J);
         begin
            if C.Method in SMA | EMA then
               Averages := Averages + 1;
            end if;
            if Averages > 4 or else (C.Method = MACD and then C.Fast >= C.Slow)
              or else (for some Prev of Options (Options'First .. J - 1) =>
                         Prev.Method = C.Method and then (C.Method not in SMA | EMA or else Prev.Period = C.Period))
            then
               raise I.Invalid_Parameter;
            end if;
         end;
      end loop;
   end Validate;

   --  Bar interval of one evaluation.
   type Interval is (Day, Minute);

   --  The one replay behind both public functions. Only the timeframe and
   --  the label rule depend on Step.
   function Run
     (Step : Interval; Reader : Storage.Bounded_Reader'Class; Key : Storage.Series;
      Start_At, End_At : String; Options : Settings; Calculate_From : String) return Snapshot
   is
      Lower : constant String := (if Calculate_From = "" then "0001-01-01T00:00:00Z" else Calculate_From);
      History : Fixtures.Bar_Vectors.Vector;
      Preceding : Natural := 0;
      Simple : array (1 .. 4) of I.SMA.State;
      Exponential : array (1 .. 4) of I.EMA.State;
      Bands : I.Bollinger.State;
      Strength : I.RSI.State;
      Convergence : I.MACD.State;
      True_Range : I.ATR.State;
      Average : Natural := 0;

      procedure Collect (Item : Bars.Bar) is
      begin
         --  Before the limits, so that the excess bar is checked too.
         if Step = Minute then
            if not Valid_Minute_Label (Bars.Timestamp (Item)) then
               raise Storage.Invalid_Database with "invalid_minute_label";
            elsif not History.Is_Empty and then Bars.Timestamp (Item) <= Bars.Timestamp (History.Last_Element) then
               raise Storage.Invalid_Database with "unordered_minute_label";
            end if;
         end if;
         if History.Last_Index = Max_History then
            raise History_Limit;
         elsif Bars.Timestamp (Item) < Start_At then
            Preceding := Preceding + 1;
         elsif History.Last_Index - Preceding = Max_Display then
            raise Display_Limit;
         end if;
         History.Append (Item);
      end Collect;

      procedure Replay (Item : Bars.Bar; Result : in out Snapshot) is
         Row : Samples;
         Column : Natural := 0;
         procedure Take (Reading : I.Sample) is
         begin
            Column := Column + 1;
            Row (Column) := Reading;
         end Take;
      begin
         Average := 0;
         for C of Options loop
            case C.Method is
               when SMA =>
                  Average := Average + 1;
                  I.SMA.Update (Simple (Average), Item);
                  Take (I.SMA.Current (Simple (Average)));
               when EMA =>
                  Average := Average + 1;
                  I.EMA.Update (Exponential (Average), Item);
                  Take (I.EMA.Current (Exponential (Average)));
               when RSI =>
                  I.RSI.Update (Strength, Item);
                  Take (I.RSI.Current (Strength));
               when ATR =>
                  I.ATR.Update (True_Range, Item);
                  Take (I.ATR.Current (True_Range));
               when MACD =>
                  I.MACD.Update (Convergence, Item);
                  declare
                     M : constant I.MACD.Reading := I.MACD.Current (Convergence);
                  begin
                     Take (M.Line);
                     Take (M.Signal);
                     Take (M.Histogram);
                  end;
               when Bollinger =>
                  I.Bollinger.Update (Bands, Item);
                  declare
                     B : constant I.Bollinger.Reading := I.Bollinger.Current (Bands);
                  begin
                     if B.Ready then
                        Take ((True, B.At_Time, B.Middle));
                        Take ((True, B.At_Time, B.Upper));
                        Take ((True, B.At_Time, B.Lower));
                        Take ((True, B.At_Time, B.Standard_Deviation));
                     else
                        Column := Column + 4;
                     end if;
                  end;
            end case;
         end loop;
         if Bars.Timestamp (Item) >= Start_At then
            Result.Display.Append (Item);
            Result.Rows.Append (Row);
         end if;
      end Replay;
   begin
      Validate (Options);
      Storage.Validate (Key);
      Storage.Validate_Range (Lower, Start_At);
      Storage.Validate_Range (Start_At, End_At);
      if Key.Timeframe /= (case Step is when Day => "1Day", when Minute => "1Min")
        or else (Step = Minute
                 and then not (Valid_Minute_Label (Lower) and then Valid_Minute_Label (Start_At)
                               and then Valid_Minute_Label (End_At)))
      then
         raise Storage.Invalid_Input;
      end if;
      for C of Options loop
         case C.Method is
            when SMA =>
               Average := Average + 1;
               I.SMA.Initialize (Simple (Average), C.Period);
            when EMA =>
               Average := Average + 1;
               I.EMA.Initialize (Exponential (Average), C.Period);
            when Bollinger => I.Bollinger.Initialize (Bands, C.Period, C.Multiplier);
            when RSI => I.RSI.Initialize (Strength, C.Period);
            when MACD => I.MACD.Initialize (Convergence, C.Fast, C.Slow, C.Signal);
            when ATR => I.ATR.Initialize (True_Range, C.Period);
         end case;
      end loop;

      --  One statement; release the snapshot before the O(period) scans.
      Reader.Query (Key, Lower, End_At, Max_History + 1, Collect'Access);
      return Result : Snapshot do
         Result.Full_Stored_Prefix := Calculate_From = "";
         Result.Preceding := Preceding;
         if not History.Is_Empty then
            Result.First_Timestamp := To_Unbounded_String (Bars.Timestamp (History.First_Element));
         end if;
         Result.Rows.Reserve_Capacity (Ada.Containers.Count_Type (History.Last_Index - Preceding));
         for Item of History loop
            Replay (Item, Result);
         end loop;
      end return;
   end Run;

   function Evaluate
     (Reader : Storage.Bounded_Reader'Class; Key : Storage.Series;
      Start_At, End_At : String; Options : Settings; Calculate_From : String := "") return Snapshot
   is (Run (Day, Reader, Key, Start_At, End_At, Options, Calculate_From));

   function Evaluate_Minutes
     (Reader : Storage.Bounded_Reader'Class; Key : Storage.Series;
      Start_At, End_At : String; Options : Settings; Calculate_From : String := "") return Snapshot
   is (Run (Minute, Reader, Key, Start_At, End_At, Options, Calculate_From));
end Market.Analysis;