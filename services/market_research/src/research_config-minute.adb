--  SPDX-License-Identifier: Apache-2.0

with Ada.Calendar.Formatting;
with Ada.Directories;
with Ada.Unchecked_Deallocation;
with Market.Backtest.Costs;
with Market.Backtest.Money;
with Market.Bars;
with Market.Collection.Intraday.Calendars;
with Market.Filesystem.Paths;
with Market.Filesystem.Privacy;
with Market.Storage;
with Market.Strategies;
with Research_Config.Fields;
with Sparrow.Json;

package body Research_Config.Minute is
   package B renames Market.Bars;
   package J renames Sparrow.Json;
   package M renames BT.Money;
   use type J.Node_Count, B.Price_Adjustment, M.Amount, Market.Strategies.Target_Quantity;
   use U;

   type Text_Access is access String;
   procedure Free is new Ada.Unchecked_Deallocation (String, Text_Access);

   --  Reads one private file of at most Limit bytes and passes on its text.
   procedure With_Private_File
     (Path : String; Limit : Positive; Use_Text : not null access procedure (Text : String))
   is
      Resolved : constant String := Market.Filesystem.Paths.Outside_Git_File (Absolute_Path (Path));
      Buffer : Text_Access := new String (1 .. Limit);
      Last : Natural;
   begin
      Market.Filesystem.Privacy.Require_Private_Directory (Ada.Directories.Containing_Directory (Resolved));
      Market.Filesystem.Privacy.Read_Private_File (Resolved, Buffer.all, Last);
      Use_Text (Buffer (1 .. Last));
      Free (Buffer);
   exception
      when others =>
         Free (Buffer);
         raise;
   end With_Private_File;

   generic
      Doc : in out J.Document;
      Web : Boolean;
   package Decode is
      package Values is new Fields (Doc, Web);
      --  The settings that the file and the browser grammar share. Lag and
      --  Cutoff are supplied by the caller.
      procedure Read
        (Root : J.Node_Count; Lag : MC.Delay_Seconds; Cutoff : Market.Collection.Timestamp;
         Scope : out MR.Scope; Finance : out MP.Configuration; Choice : out Rule; Frequency : out MF.Frequency);
   end Decode;

   package body Decode is
      use Values;
      procedure Read
        (Root : J.Node_Count; Lag : MC.Delay_Seconds; Cutoff : Market.Collection.Timestamp;
         Scope : out MR.Scope; Finance : out MP.Configuration; Choice : out Rule; Frequency : out MF.Frequency)
      is
         Policy : constant String := Text (Root, "missing_policy");
      begin
         if Number (Root, "schema_version") /= 2 or else Policy not in "complete" | "allow-missing" then
            raise Invalid_Config;
         end if;
         Scope := (Text (Root, "replay_start"), Text (Root, "evaluation_start"), Text (Root, "replay_end"),
                   Lag, Cutoff, (if Policy = "complete" then R.Require_Complete else R.Allow_Missing));
         Finance :=
           (Exact (Root, "starting_capital"), Shares (Root, "maximum_target_quantity"),
            (Exact (Root, "fixed_commission"), Number (Root, "commission_bps")),
            Number (Root, "slippage_bps"), MP.Cash_Constrained_Next_Eligible_Minute_Open);
         Frequency := Number (Root, "sessions_per_year");
         if Finance.Starting_Capital not in 1 .. P.Max_Starting_Capital then
            raise Invalid_Config;
         end if;
         BT.Costs.Validate (Finance.Commission);
         Choice := Strategy (Field (Root, "strategy"), Finance.Ceiling);
      end Read;
   end Decode;

   function Decode_File (Text_In : String) return Configuration is
      Doc : J.Document (64 + 8 * R.Max_Series, Text_In'Length);
      package Parser is new Decode (Doc, Web => False);
      use Parser.Values;
      Root : constant J.Node_Index := J.Root;
      Valid : Boolean;
      Keys, Item : J.Node_Count;
   begin
      J.Parse (Doc, Text_In, Valid);
      if not Valid then
         raise Invalid_Config;
      end if;
      Shape (Root, J.Object_Kind, 17, 17);
      Keys := Field (Root, "series");
      Shape (Keys, J.Array_Kind, 1, R.Max_Series);
      return Result : Configuration (J.Child_Count (Doc, Keys)) do
         Result.Database := To_Unbounded_String (Absolute_Path (Text (Root, "database")));
         Result.Calendar_Path := To_Unbounded_String (Absolute_Path (Text (Root, "calendar")));
         Parser.Read (Root, Number (Root, "availability_lag_seconds"), Text (Root, "availability_cutoff"),
                      Result.Scope, Result.Finance, Result.Strategy, Result.Frequency);
         Item := J.First_Child (Doc, Keys);
         for Slot in Result.Keys'Range loop
            Result.Keys (Slot) := Series_Key (Item);
            if Result.Keys (Slot).Adjustment /= B.Raw or else Result.Keys (Slot).Currency /= "USD"
              or else Result.Keys (Slot).Timeframe /= "1Min" or else Length (Result.Keys (Slot).Symbol) > 32
              or else Length (Result.Keys (Slot).Asof) /= 10
              or else (for some Earlier in 1 .. Slot - 1 => Result.Keys (Earlier).Symbol = Result.Keys (Slot).Symbol)
            then
               raise Invalid_Config;
            end if;
            Item := J.Next_Sibling (Doc, Item);
         end loop;
      end return;
   end Decode_File;

   function Read_Private (Path : String) return Configuration is
      type Owner is access Configuration;
      procedure Release is new Ada.Unchecked_Deallocation (Configuration, Owner);
      Held : Owner;
      procedure Take (Text : String) is
      begin
         Held := new Configuration'(Decode_File (Text));
      end Take;
   begin
      With_Private_File (Path, 65_536, Take'Access);
      return Result : constant Configuration := Held.all do
         Release (Held);
      end return;
   exception
      when Market.Filesystem.Unsafe_Path | Market.Filesystem.Unavailable | Market.Storage.Invalid_Input |
           B.Invalid_Bar | BT.Costs.Invalid_Commission | M.Invalid_Amount | Constraint_Error =>
         raise Invalid_Config;
   end Read_Private;

   function Read_Calendar (Path : String) return MC.Schedule is
      Result : MC.Schedule;
      procedure Take (Text : String) is
      begin
         Result := MC.Calendars.Decode (Text, Market.Collection.Max_Sessions, MC.Max_Intervals);
      end Take;
   begin
      With_Private_File (Path, MC.Calendars.Max_Bytes, Take'Access);
      return Result;
   exception
      when Market.Filesystem.Unsafe_Path | Market.Filesystem.Unavailable | Market.Collection.Invalid_Input |
           Constraint_Error =>
         raise Invalid_Config;
   end Read_Calendar;

   function Measure (Scope : MR.Scope; Calendar : MC.Schedule) return Geometry is
      use Ada.Calendar;

      function UTC (Label : Market.Collection.Timestamp) return Time is
         Text : constant String := Label (1 .. 10) & ' ' & Label (12 .. 19);
      begin
         return Formatting.Value (Text, Time_Zone => 0);
      end UTC;

      --  Scheduled labels from First through Scope.Last. Both must lie in an
      --  interval. Differences stay within one interval of at most 24 hours.
      function Count (First : Market.Collection.Timestamp) return Natural is
         Total : Natural := 0;
         First_OK, Last_OK : Boolean := False;
      begin
         for Index in 1 .. MC.Interval_Count (Calendar) loop
            declare
               Span : constant MC.Interval := MC.Interval_At (Calendar, Index);
            begin
               First_OK := First_OK or else (Span.Open_UTC <= First and then First < Span.Close_UTC);
               Last_OK := Last_OK or else (Span.Open_UTC <= Scope.Last and then Scope.Last < Span.Close_UTC);
               if Span.Open_UTC <= Scope.Last and then First < Span.Close_UTC then
                  declare
                     From : Time := UTC (Span.Open_UTC);
                     To : Time := UTC (Span.Close_UTC);
                  begin
                     if Span.Open_UTC < First then
                        From := UTC (First);
                     end if;
                     if Scope.Last < Span.Close_UTC then
                        To := UTC (Scope.Last) + 60.0;
                     end if;
                     Total := Total + Natural (To - From) / 60;
                  end;
               end if;
            end;
         end loop;
         if not (First_OK and Last_OK) then
            raise Invalid_Config;
         end if;
         return Total;
      end Count;

      procedure Check (Label : Market.Collection.Timestamp) is
      begin
         B.Validate_Timestamp (Label);
         if Label (1 .. 4) < "1901" or else Label (1 .. 4) > "2399" then
            raise Invalid_Config;
         end if;
      end Check;

      Result : Geometry;
   begin
      Check (Scope.First);
      Check (Scope.Evaluation_Start);
      Check (Scope.Last);
      Check (Scope.Availability_Cutoff);
      if Scope.First > Scope.Evaluation_Start or else Scope.Evaluation_Start > Scope.Last
        or else Scope.First (18 .. 19) /= "00" or else Scope.Evaluation_Start (18 .. 19) /= "00"
        or else MC.Release_At (Scope.Last, Scope.Lag) > Scope.Availability_Cutoff
      then
         raise Invalid_Config;
      end if;
      Result.Releases := Count (Scope.First);
      Result.Warm_Up := Result.Releases - Count (Scope.Evaluation_Start);
      return Result;
   exception
      when B.Invalid_Bar | Market.Collection.Invalid_Input | Constraint_Error | Time_Error =>
         raise Invalid_Config;
   end Measure;

   function Select_Scope
     (Approved : Configuration; Calendar : MC.Schedule; JSON : String) return Configuration
   is
      Doc : J.Document (64, 2_048);
      package Parser is new Decode (Doc, Web => True);
      use Parser.Values;
      Root : constant J.Node_Index := J.Root;
      Valid : Boolean;
      Keys, Item : J.Node_Count;
      Selected : array (1 .. Approved.Series) of Boolean := (others => False);
      ID : Long_Long_Integer;
      Slot : Natural := 0;
      Benchmark : J.Node_Count;

      --  Read after the series list: only a selected series can be bought.
      function Read_Benchmark (Ceiling : Market.Strategies.Target_Quantity) return Passive is
         Mode : constant String := Text (Benchmark, "mode");

         function Key return Market.Storage.Series is
            Chosen : constant Natural := Number (Benchmark, "series");
         begin
            if Chosen not in Selected'Range or else not Selected (Chosen) then
               raise Invalid_Config;
            end if;
            return Approved.Keys (Chosen);
         end Key;
      begin
         if Mode = "cash" then
            Shape (Benchmark, J.Object_Kind, 1, 1);
            return (Enabled => True, Mode => MB.Cash, Choice => (Mode => MB.Cash));
         end if;
         Shape (Benchmark, J.Object_Kind, 3, 3);
         if Mode = "fixed_shares" then
            declare
               Quantity : constant Market.Strategies.Target_Quantity := Shares (Benchmark, "shares");
            begin
               if Quantity > Ceiling then
                  raise Invalid_Config;
               end if;
               return (True, MB.Fixed_Shares, (MB.Fixed_Shares, Key, Quantity));
            end;
         elsif Mode = "allocated_capital" then
            return (True, MB.Allocated_Capital, (MB.Allocated_Capital, Key, Number (Benchmark, "allocation_bps")));
         end if;
         raise Invalid_Config;
      end Read_Benchmark;
   begin
      if JSON'Length not in 1 .. 2_048 then
         raise Invalid_Config;
      end if;
      J.Parse (Doc, JSON, Valid);
      if not Valid then
         raise Invalid_Config;
      end if;
      Shape (Root, J.Object_Kind, 13, 14);
      --  Every other member is required, so a fourteenth one that is not
      --  the benchmark is unknown or a duplicate.
      Benchmark := J.Member (Doc, Root, "benchmark");
      if (Benchmark /= J.No_Node) /= (J.Child_Count (Doc, Root) = 14) then
         raise Invalid_Config;
      end if;
      Keys := Field (Root, "series");
      Shape (Keys, J.Array_Kind, 1, Approved.Series);
      Item := J.First_Child (Doc, Keys);
      while Item /= J.No_Node loop
         J.Get_Integer (Doc, Item, ID, Valid);
         if not Valid or else ID not in 1 .. Long_Long_Integer (Approved.Series)
           or else Selected (Positive (ID))
         then
            raise Invalid_Config;
         end if;
         Selected (Positive (ID)) := True;
         Item := J.Next_Sibling (Doc, Item);
      end loop;
      return Result : Configuration (J.Child_Count (Doc, Keys)) do
         Result.Database := Approved.Database;
         Parser.Read (Root, Approved.Scope.Lag, Approved.Scope.Availability_Cutoff,
                      Result.Scope, Result.Finance, Result.Strategy, Result.Frequency);
         if Benchmark /= J.No_Node then
            Result.Benchmark := Read_Benchmark (Result.Finance.Ceiling);
         end if;
         if Result.Scope.First < Approved.Scope.First or else Result.Scope.Last > Approved.Scope.Last then
            raise Invalid_Config;
         end if;
         for Index in Selected'Range loop
            if Selected (Index) then
               Slot := Slot + 1;
               Result.Keys (Slot) := Approved.Keys (Index);
            end if;
         end loop;
         if not Fits (Measure (Result.Scope, Calendar), Result.Series) then
            raise Too_Large;
         end if;
      end return;
   exception
      when B.Invalid_Bar | BT.Costs.Invalid_Commission | M.Invalid_Amount | Constraint_Error =>
         raise Invalid_Config;
   end Select_Scope;
end Research_Config.Minute;
