--  SPDX-License-Identifier: Apache-2.0

with Ada.Directories;
with Market.Backtest.Costs;
with Market.Backtest.Money;
with Market.Backtest.Performance;
with Market.Bars;
with Market.Filesystem.Paths;
with Market.Filesystem.Privacy;
with Market.Indicators;
with Market.Storage;
with Market.Strategies;
with Sparrow.Json;

package body Research_Config is
   package B renames Market.Bars;
   package C renames Market.Collection;
   package J renames Sparrow.Json;
   package M renames BT.Money;
   package S renames Market.Strategies;
   package I renames Market.Indicators;
   use type J.Kind, J.Node_Count, B.Price_Adjustment, M.Amount, S.Quantity, I.Value;
   use U;

   Max_Bytes : constant := 512 * 1_024;

   function Name (Kind : Strategy_Kind) return String is
     (case Kind is when Cash => "cash", when Buy_Hold => "buy_hold",
                   when Dual_SMA => "dual_sma", when RSI => "rsi");

   function Absolute_Path (Path : String) return String is
   begin
      if Path'Length not in 1 .. 4_096 or else Path (Path'First) /= '/' then
         raise Invalid_Config;
      end if;
      for Ch of Path loop
         if Ch < ' ' or else Ch = ASCII.DEL then
            raise Invalid_Config;
         end if;
      end loop;
      return Path;
   end Absolute_Path;

   generic
      Doc : in out J.Document;
      Web : Boolean := False;
   package Decode is
      procedure Shape (Node : J.Node_Count; Kind : J.Kind; First, Last : Natural);
      function Field (Node : J.Node_Count; Key : Sparrow.UTF8_String) return J.Node_Count;
      function Text (Node : J.Node_Count; Key : Sparrow.UTF8_String) return String;
      function Number (Node : J.Node_Count; Key : Sparrow.UTF8_String) return Natural;
      procedure Decode_Settings
        (Root : J.Node_Count; Cutoff : C.Timestamp; Scope : out R.Scope;
         Finance : out P.Configuration; Rule_Settings : out Rule);
   end Decode;

   package body Decode is
      procedure Shape (Node : J.Node_Count; Kind : J.Kind; First, Last : Natural) is
      begin
         if J.Kind_Of (Doc, Node) /= Kind or else J.Child_Count (Doc, Node) not in First .. Last then
            raise Invalid_Config;
         end if;
      end Shape;

      function Field (Node : J.Node_Count; Key : Sparrow.UTF8_String) return J.Node_Count is
         Result : constant J.Node_Count := J.Member (Doc, Node, Key);
      begin
         if Result = J.No_Node then
            raise Invalid_Config;
         end if;
         return Result;
      end Field;

      function Text (Node : J.Node_Count; Key : Sparrow.UTF8_String) return String is
         Item : constant J.Node_Count := Field (Node, Key);
      begin
         if J.Kind_Of (Doc, Item) /= J.String_Kind then
            raise Invalid_Config;
         end if;
         return String (J.Value (Doc, Item));
      end Text;

      function Number (Node : J.Node_Count; Key : Sparrow.UTF8_String) return Natural is
         Value : Long_Long_Integer;
         Valid : Boolean;
      begin
         J.Get_Integer (Doc, Field (Node, Key), Value, Valid);
         if not Valid then
            raise Invalid_Config;
         end if;
         return Natural (Value);
      end Number;

      function Exact (Node : J.Node_Count; Key : Sparrow.UTF8_String) return M.Amount is
         Value : constant String := Text (Node, Key);
         Amount : constant M.Amount := M.Parse (Value);
      begin
         if Amount < 0 or else M.Image (Amount) /= Value then
            raise Invalid_Config;
         end if;
         return Amount;
      end Exact;

      function Shares (Node : J.Node_Count; Key : Sparrow.UTF8_String) return S.Target_Quantity is
         Ticks : constant M.Amount := Exact (Node, Key);
      begin
         --  Divide on a fixed-point grid, never through a float.
         return S.Quantity'Fixed_Value (Long_Long_Integer (Ticks));
      end Shares;

      function Threshold (Node : J.Node_Count; Key : Sparrow.UTF8_String) return I.Value is
         Item : constant J.Node_Count := Field (Node, Key);
         Value : constant String := String (J.Value (Doc, Item));
      begin
         if J.Kind_Of (Doc, Item) /= (if Web then J.String_Kind else J.Number_Kind) or else Value'Length > 12 then
            raise Invalid_Config;
         end if;
         --  Decimal numeric thresholds, up to eight fractional places.
         declare
            Ticks : constant M.Amount := M.Parse (Value);
         begin
            if Ticks not in 0 .. 10_000_000_000 or else (Web and then M.Image (Ticks) /= Value) then
               raise Invalid_Config;
            end if;
            return I.Value'Value (M.Image (Ticks));
         end;
      end Threshold;

      function Strategy (Node : J.Node_Count; Ceiling : S.Target_Quantity) return Rule is
         Kind : constant String := Text (Node, "type");
         Params : constant J.Node_Count := Field (Node, "parameters");
         Target : S.Target_Quantity;
      begin
         Shape (Node, J.Object_Kind, 2, 2);
         if Kind = "cash" then
            Shape (Params, J.Object_Kind, 0, 0);
            return (Kind => Cash);
         end if;
         Target := Shares (Params, "target_shares");
         if Target > Ceiling then
            raise Invalid_Config;
         end if;
         if Kind = "buy_hold" then
            Shape (Params, J.Object_Kind, 1, 1);
            return (Buy_Hold, (Long_Target => Target));
         elsif Kind = "dual_sma" then
            Shape (Params, J.Object_Kind, 3, 3);
            declare
               Fast : constant I.Period_Type := Number (Params, "fast_period");
               Slow : constant I.Period_Type := Number (Params, "slow_period");
            begin
               if Fast >= Slow then
                  raise Invalid_Config;
               end if;
               return (Dual_SMA, (Fast, Slow, Target));
            end;
         elsif Kind = "rsi" then
            Shape (Params, J.Object_Kind, 4, 4);
            declare
               Entry_Level : constant I.Value := Threshold (Params, "entry_threshold");
               Exit_Level : constant I.Value := Threshold (Params, "exit_threshold");
            begin
               if Entry_Level >= Exit_Level then
                  raise Invalid_Config;
               end if;
               return (RSI, (Number (Params, "period"), Entry_Level, Exit_Level, Target));
            end;
         end if;
         raise Invalid_Config;
      end Strategy;

      procedure Decode_Settings
        (Root : J.Node_Count; Cutoff : C.Timestamp; Scope : out R.Scope;
         Finance : out P.Configuration; Rule_Settings : out Rule) is
      begin
         Scope := (Text (Root, "replay_start"), Text (Root, "evaluation_start"),
                          Text (Root, "replay_end"), Cutoff, R.Require_Complete);
         declare
            Policy : constant String := Text (Root, "missing_policy");
         begin
            if Policy = "allow-missing" then
               Scope.Missing := R.Allow_Missing;
            elsif Policy /= "complete" then
               raise Invalid_Config;
            end if;
         end;
         B.Validate_Timestamp (Scope.Replay_Start & "T00:00:00Z");
         B.Validate_Timestamp (Scope.Evaluation_Start & "T00:00:00Z");
         B.Validate_Timestamp (Scope.Replay_End & "T00:00:00Z");
         B.Validate_Timestamp (Scope.Availability_Cutoff);
         if Scope.Evaluation_Start < Scope.Replay_Start or else
           Scope.Evaluation_Start > Scope.Replay_End
         then
            raise Invalid_Config;
         end if;
         Finance :=
           (Exact (Root, "starting_capital"), Shares (Root, "maximum_target_quantity"),
            (Exact (Root, "fixed_commission"), Number (Root, "commission_bps")),
            Number (Root, "slippage_bps"), P.Cash_Constrained_Next_Open, Number (Root, "periods_per_year"));
         if Finance.Starting_Capital not in 1 .. P.Max_Starting_Capital then
            raise Invalid_Config;
         end if;
         BT.Costs.Validate (Finance.Commission);
         Rule_Settings := Strategy (Field (Root, "strategy"), Finance.Ceiling);
      end Decode_Settings;
   end Decode;

   function Read_Private (Path : String) return Configuration is
      Buffer : String (1 .. Max_Bytes);
      Last : Natural;
      Resolved : constant String := Market.Filesystem.Paths.Outside_Git_File (Absolute_Path (Path));
   begin
      Market.Filesystem.Privacy.Require_Private_Directory (Ada.Directories.Containing_Directory (Resolved));
      Market.Filesystem.Privacy.Read_Private_File (Resolved, Buffer, Last);
      declare
         Doc : J.Document (64 + 8 * R.Max_Series + 3 * R.Max_Sessions, Max_Bytes);

         package Parser is new Decode (Doc);
         use Parser;

         Root : constant J.Node_Index := J.Root;
         Valid : Boolean;
         Keys, Opens, Item : J.Node_Count;
      begin
         J.Parse (Doc, Buffer (1 .. Last), Valid);
         if not Valid then
            raise Invalid_Config;
         end if;
         --  Exact cardinality plus required lookups also rejects duplicates
         --  (including escaped names) and unknown names at every object level.
         Shape (Root, J.Object_Kind, 17, 17);
         if Number (Root, "schema_version") /= 1 then
            raise Invalid_Config;
         end if;
         Keys := Field (Root, "series");
         Opens := Field (Root, "openings");
         Shape (Keys, J.Array_Kind, 1, R.Max_Series);
         Shape (Opens, J.Array_Kind, 0, R.Max_Sessions);
         return Result : Configuration (J.Child_Count (Doc, Keys), J.Child_Count (Doc, Opens)) do
            Result.Database := To_Unbounded_String (Absolute_Path (Text (Root, "database")));
            Result.Calendar_Path := To_Unbounded_String (Absolute_Path (Text (Root, "calendar")));
            Decode_Settings (Root, Text (Root, "availability_cutoff"),
                             Result.Scope, Result.Finance, Result.Strategy);
            Item := J.First_Child (Doc, Keys);
            for Slot in Result.Keys'Range loop
               Shape (Item, J.Object_Kind, 7, 7);
               Result.Keys (Slot) :=
                 (B.Parse_Source (Text (Item, "provider")), To_Unbounded_String (Text (Item, "symbol")),
                  B.Parse_Feed (Text (Item, "feed")), B.Parse_Adjustment (Text (Item, "adjustment")),
                  To_Unbounded_String (Text (Item, "timeframe")), To_Unbounded_String (Text (Item, "currency")),
                  To_Unbounded_String (Text (Item, "asof")));
               Market.Storage.Validate (Result.Keys (Slot));
               if Result.Keys (Slot).Adjustment /= B.Raw or else Result.Keys (Slot).Currency /= "USD" or else
                 Result.Keys (Slot).Timeframe /= "1Day"
               then
                  raise Invalid_Config;
               end if;
               for Earlier in 1 .. Slot - 1 loop
                  if Result.Keys (Earlier).Symbol = Result.Keys (Slot).Symbol then
                     raise Invalid_Config;
                  end if;
               end loop;
               Item := J.Next_Sibling (Doc, Item);
            end loop;
            Item := J.First_Child (Doc, Opens);
            for Opening of Result.Schedule loop
               if J.Kind_Of (Doc, Item) /= J.Object_Kind or else J.Child_Count (Doc, Item) /= 2 then
                  raise Invalid_Schedule;
               end if;
               begin
                  Opening := (Text (Item, "date"), Text (Item, "opens_at"));
                  B.Validate_Timestamp (Opening.Opens_At);
               exception
                  when Invalid_Config | B.Invalid_Bar | Constraint_Error => raise Invalid_Schedule;
               end;
               Item := J.Next_Sibling (Doc, Item);
            end loop;
         end return;
      end;
   exception
      when Market.Filesystem.Unsafe_Path | Market.Filesystem.Unavailable | Market.Storage.Invalid_Input |
           B.Invalid_Bar | BT.Costs.Invalid_Commission | M.Invalid_Amount | Constraint_Error =>
         raise Invalid_Config;
   end Read_Private;

   function Select_Scope (Approved : Configuration; JSON : String) return Configuration is
      Doc : J.Document (64, 2_048);
      package Parser is new Decode (Doc, Web => True);
      use Parser;
      Root : constant J.Node_Index := J.Root;
      Valid : Boolean;
      Keys, Item : J.Node_Count;
      Scope : R.Scope;
      Finance : P.Configuration;
      Rule_Settings : Rule;
      Selected : array (1 .. Approved.Series) of Boolean := (others => False);
      Count, First, Sessions : Natural := 0;
   begin
      if JSON'Length not in 1 .. 2_048 then
         raise Invalid_Config;
      end if;
      J.Parse (Doc, JSON, Valid);
      if not Valid then
         raise Invalid_Config;
      end if;
      Shape (Root, J.Object_Kind, 13, 13);
      if Number (Root, "schema_version") /= 1 then
         raise Invalid_Config;
      end if;
      Decode_Settings (Root, Approved.Scope.Availability_Cutoff, Scope, Finance, Rule_Settings);
      if Scope.Replay_Start < Approved.Scope.Replay_Start or else Scope.Replay_End > Approved.Scope.Replay_End then
         raise Invalid_Config;
      end if;
      Keys := Field (Root, "series");
      Shape (Keys, J.Array_Kind, 1, Approved.Series);
      Item := J.First_Child (Doc, Keys);
      while Item /= J.No_Node loop
         declare
            ID : Long_Long_Integer;
         begin
            J.Get_Integer (Doc, Item, ID, Valid);
            if not Valid or else ID not in 1 .. Long_Long_Integer (Approved.Series)
              or else Selected (Positive (ID))
            then
               raise Invalid_Config;
            end if;
            Selected (Positive (ID)) := True;
         end;
         Item := J.Next_Sibling (Doc, Item);
      end loop;
      for Index in Approved.Schedule'Range loop
         if Approved.Schedule (Index).Day >= Scope.Replay_Start and then
            Approved.Schedule (Index).Day <= Scope.Replay_End
         then
            if Sessions = 0 then
               First := Index;
            end if;
            Sessions := Sessions + 1;
         end if;
      end loop;
      return Result : Configuration (J.Child_Count (Doc, Keys), Sessions) do
         Result.Database := Approved.Database;
         Result.Scope := Scope;
         Result.Finance := Finance;
         Result.Strategy := Rule_Settings;
         if Sessions > 0 then
            Result.Schedule := Approved.Schedule (First .. First + Sessions - 1);
         end if;
         for ID in Selected'Range loop
            if Selected (ID) then
               Count := Count + 1;
               Result.Keys (Count) := Approved.Keys (ID);
            end if;
         end loop;
      end return;
   exception
      when B.Invalid_Bar | BT.Costs.Invalid_Commission | M.Invalid_Amount | Constraint_Error =>
         raise Invalid_Config;
   end Select_Scope;

   procedure Validate_Schedule
     (Scope : R.Scope; Calendar : C.Session_Calendar; Schedule : BT.Execution_Schedule)
   is
      Prior : C.Timestamp := (others => ' ');
      Count : Natural := 0;
   begin
      if Scope.Replay_Start < C.First_Date (Calendar) or else Scope.Replay_End > C.Last_Date (Calendar) then
         raise Invalid_Schedule with "replay_outside_calendar";
      end if;
      for Index in 1 .. C.Session_Count (Calendar) loop
         declare
            Session : constant C.Session := C.Session_At (Calendar, Index);
         begin
            if Session.Day >= Scope.Replay_Start and then Session.Day <= Scope.Replay_End then
               Count := Count + 1;
               if Count > Schedule'Length then
                  raise Invalid_Schedule with "opening_schedule_count";
               end if;
               declare
                  Opening : BT.Session_Opening renames Schedule (Schedule'First + Count - 1);
               begin
                  if Opening.Day /= Session.Day or else Opening.Opens_At (1 .. 10) /= Session.Day then
                     raise Invalid_Schedule with "opening_session_mismatch";
                  elsif Opening.Opens_At < Session.Label_UTC or else Opening.Opens_At >= Session.Eligible_UTC or else
                    Opening.Opens_At <= Prior
                  then
                     raise Invalid_Schedule with "opening_outside_session_window";
                  elsif Session.Eligible_UTC > Scope.Availability_Cutoff then
                     raise Invalid_Schedule with "releases_after_cutoff";
                  end if;
                  Prior := Session.Eligible_UTC;
               end;
            end if;
         end;
      end loop;
      if Count /= Schedule'Length then
         raise Invalid_Schedule with "opening_schedule_count";
      end if;
   end Validate_Schedule;
end Research_Config;