--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Unchecked_Deallocation;
with Market.Strategies.Intraday.Runner;

package body Market.Backtest.Intraday is
   package M renames Replay.Intraday;
   package S renames Strategies.Intraday;
   package R renames S.Runner;
   use type Bars.Price_Adjustment, Bars.Price, Strategies.Quantity, Storage.Series, Replay.Phase;

   --  Negative shares are not admissible, leaving an exact omission marker.
   Absent : constant Strategies.Quantity := -1.0;
   type Grid is array (Positive range <>, Positive range <>) of Strategies.Quantity;
   type Positions is array (Positive range <>) of Simulated_Position;
   type Step is record
      Timing : Minute_Timing;
      --  Last opening processed before dispatch. Retain the actual merge
      --  boundary so serialization cannot silently choose a different tie rule.
      Through : Positive;
   end record;
   type Timeline is array (Positive range <>) of Step;
   type Entry_Row is record
      Sequence, Slot : Positive;
      Origin : Natural;  --  Zero if no unresolved target at this opening.
      Price : Bars.Price;  --  Zero only for missing observations.
      Before : Strategies.Target_Quantity;
   end record;
   type Journal is array (Positive range <>) of Entry_Row;
   type Result_Data (Keys, Minutes, Capacity : Positive) is record
      Digest : String (1 .. 64);
      Model : Execution_Model;
      Ceiling : Strategies.Target_Quantity;
      Counts : Phase_Counts := [others => 0];
      Last : Natural := 0;
      Holdings : Positions (1 .. Keys);
      Times : Timeline (1 .. Minutes);
      Decisions : Grid (1 .. Minutes, 1 .. Keys) := [others => [others => Absent]];
      Log : Journal (1 .. Capacity);
   end record;

   procedure Free is new Ada.Unchecked_Deallocation (Result_Data, Result_Pointer);
   overriding procedure Finalize (Item : in out Result) is
   begin
      Free (Item.Data);
   end Finalize;

   function Unfulfilled (Position : Simulated_Position) return Pending_Target is
     (if Position.Desired.Present and then Position.Desired.Target /= Position.Final
      then Position.Desired else (Present => False));

   function Run
     (Input : not null access constant Replay.Intraday.Snapshot;
      Self : in out Strategies.Intraday.Strategy'Class;
      Ceiling : Strategies.Target_Quantity; Model : Execution_Model) return Result
   is
      Width : constant Positive := M.Series_Count (Input.all);
      Total : constant M.Coverage := M.Totals (Input.all);
      Minutes : constant Positive := Total.Releases;
   begin
      if Model /= Next_Eligible_Minute_Open or else Width > Replay.Max_Series
        or else Minutes > M.Max_Releases or else Minutes > M.Max_Slots / Width
        or else Total.Expected /= Minutes * Width
      then
         raise Invalid_Configuration with "unsupported_minute_configuration";
      end if;
      return Item : Result do
         --  Assign ownership immediately: a failed key copy or hook must
         --  finalize this allocation just like a successful result.
         Item.Data := new Result_Data (Width, Minutes, Total.Expected);
         declare
            Data : Result_Data renames Item.Data.all;
            Releases : M.Session := M.Initialize (Input);
            Openings : M.Session := M.Initialize (Input);
            Next : M.Batch;
            Opened, Released : Natural := 0;

            procedure Reconcile (Info : Minute_Timing) is
            begin
               for Slot in Data.Holdings'Range loop
                  declare
                     P : Simulated_Position renames Data.Holdings (Slot);
                     Pending : constant Pending_Target := Unfulfilled (P);
                     Present : constant Boolean := M.Available (Next, Slot);
                  begin
                     if Pending.Present and then Pending.Origin.Available_At >= Info.Label then
                        raise Execution_Failure with "noncausal_minute_target";
                     end if;
                     if not Present or else Pending.Present then
                        Data.Last := Data.Last + 1;
                        Data.Log (Data.Last) :=
                          (Sequence => Info.Sequence, Slot => Slot,
                           Origin => (if Pending.Present then Pending.Origin.Sequence else 0),
                           Price => (if Present then Bars.Open_Price (M.Observation (Next, Slot)) else 0.0),
                           Before => P.Final);
                        if Present then
                           P.Final := Pending.Target;
                        end if;
                     end if;
                  end;
               end loop;
            end Reconcile;

            --  Forward inside the runner's failure boundary, including during
            --  warm-up. The user sees only the runner's original arguments.
            type Bridge is limited new S.Strategy with null record;
            overriding procedure Start (Driver : in out Bridge);
            overriding procedure On_Release
              (Driver : in out Bridge; Batch : M.Batch; Decisions : in out S.Decision_Set);
            overriding procedure Finish (Driver : in out Bridge; Outcome : Strategies.Run_Outcome);
            overriding procedure Start (Driver : in out Bridge) is
            begin
               S.Start (Self);
               M.Advance (Openings, Next);
            end Start;
            overriding procedure Finish (Driver : in out Bridge; Outcome : Strategies.Run_Outcome) is
            begin
               S.Finish (Self, Outcome);
            end Finish;
            overriding procedure On_Release
              (Driver : in out Bridge; Batch : M.Batch; Decisions : in out S.Decision_Set)
            is
               Info : constant Minute_Timing := M.Information (Batch);
            begin
               --  Invariant: desired contains precisely the last validated
               --  target per key from preceding releases. Drain every opening
               --  through this release (ties included) BEFORE accepting it.
               --  The last release necessarily drains the entire schedule.
               while Opened < Minutes and then M.Information (Next).Label <= Info.Available_At loop
                  Reconcile (M.Information (Next));
                  Opened := Opened + 1;
                  if Opened < Minutes then
                     M.Advance (Openings, Next);
                  end if;
               end loop;
               Released := Released + 1;
               if Released /= Info.Sequence or else Opened < Released then
                  raise Execution_Failure with "inconsistent_minute_clock";
               end if;
               Data.Times (Released) := (Info, Opened);
               Data.Counts (Info.Stage) := Data.Counts (Info.Stage) + 1;
               S.On_Release (Self, Batch, Decisions);
            end On_Release;

            procedure Accept_Batch (Batch : R.Decision_Batch) is
               Info : constant Minute_Timing := R.Information (Batch);
               Origin : constant Decision_Origin := (Info.Sequence, Info.Label, Info.Available_At);
               Slot : Positive := 1;
            begin
               if Info.Sequence /= Released or else Info.Stage /= Replay.Evaluation then
                  raise Execution_Failure with "unexpected_minute_publication";
               end if;
               --  Merge canonical proposals and keys once; omissions leave
               --  desired intact, including across missing openings and breaks.
               for Index in 1 .. R.Intention_Count (Batch) loop
                  declare
                     Intent : constant R.Intention := R.Intention_At (Batch, Index);
                  begin
                     while Slot <= Width and then Data.Holdings (Slot).Key /= Intent.Key loop
                        Slot := Slot + 1;
                     end loop;
                     if Slot > Width or else Intent.Target > Ceiling then
                        raise Execution_Failure with "unexpected_minute_target";
                     end if;
                     Data.Decisions (Released, Slot) := Intent.Target;
                     Data.Holdings (Slot).Desired := (True, Origin, Intent.Target);
                     Slot := Slot + 1;
                  end;
               end loop;
            end Accept_Batch;
            Driver : Bridge;
         begin
            Data.Digest := M.Digest (Input.all);
            Data.Model := Model;
            Data.Ceiling := Ceiling;
            for Slot in Data.Holdings'Range loop
               declare
                  Key : constant Storage.Series := M.Key_At (Input.all, Slot);
               begin
                  if Key.Adjustment /= Bars.Raw or else Key.Currency /= "USD" or else Key.Timeframe /= "1Min"
                    or else (for some J in 1 .. Slot - 1 => Data.Holdings (J).Key.Symbol = Key.Symbol)
                  then
                     raise Invalid_Configuration with "requires_unique_raw_usd_minute_symbols";
                  end if;
                  Data.Holdings (Slot) := (Key, 0.0, 0.0, (Present => False));
               end;
            end loop;
            R.Run (Driver, Releases, Ceiling, Accept_Batch'Access);
         end;
      end return;
   end Run;

   function Replay_Digest (Item : Result) return String is (Item.Data.Digest);
   function Model_Of (Item : Result) return Execution_Model is (Item.Data.Model);
   function Release_Count (Item : Result; Stage : Replay.Phase) return Natural is (Item.Data.Counts (Stage));
   function Minute_At (Item : Result; Sequence : Positive) return Minute_Timing is (Item.Data.Times (Sequence).Timing);
   function Instrument_Count (Item : Result) return Positive is (Item.Data.Keys);
   function Position_At (Item : Result; Slot : Positive) return Simulated_Position is (Item.Data.Holdings (Slot));
   function Event_Count (Item : Result) return Natural is (Item.Data.Last);

   function Decision_At (Item : Result; Sequence, Slot : Positive) return Target_Intent is
      Value : constant Strategies.Quantity := Item.Data.Decisions (Sequence, Slot);
      Info : Minute_Timing renames Item.Data.Times (Sequence).Timing;
   begin
      return (if Value = Absent then (Present => False)
              else (True, (Sequence, Info.Label, Info.Available_At), Value));
   end Decision_At;

   function Event_At (Item : Result; Index : Positive) return Opening_Event is
   begin
      if Index > Item.Data.Last then
         raise Constraint_Error;
      end if;
      declare
         Row : Entry_Row renames Item.Data.Log (Index);
         Info : Minute_Timing renames Item.Data.Times (Row.Sequence).Timing;
         Key : Storage.Series renames Item.Data.Holdings (Row.Slot).Key;
         Intent : constant Target_Intent :=
           (if Row.Origin = 0 then (Present => False) else Decision_At (Item, Row.Origin, Row.Slot));
      begin
         if Row.Price = 0.0 then
            return (Missing_Opening, Key, Row.Sequence, Row.Slot, Info.Interval_Index, Info.Day, Info.Label, Intent);
         end if;
         --  Both nonnegative endpoints are in range; the signed difference
         --  and its magnitude therefore fit on the same decimal grid.
         return (Filled, Key, Row.Sequence, Row.Slot, Info.Interval_Index, Info.Day, Info.Label,
                 Intent.Origin, (if Intent.Target > Row.Before then Buy else Sell),
                 abs (Intent.Target - Row.Before), Row.Price, Row.Before, Intent.Target, Intent.Target);
      end;
   end Event_At;

   procedure Write_Trace (Item : Result; Write : not null access procedure (Bytes : String)) is
      Data : Result_Data renames Item.Data.all;
      Index, Opening : Positive := 1;
      function Trim (Value : String) return String is (Ada.Strings.Fixed.Trim (Value, Ada.Strings.Left));
      procedure Field (Value : String) is
      begin
         Write (Trim (Value'Length'Image) & ":" & Value);
      end Field;
      procedure Number (Value : Natural) is
      begin
         Field (Trim (Value'Image));
      end Number;
      procedure Shares (Value : Strategies.Target_Quantity) is
      begin
         Field (Trim (Value'Image));
      end Shares;
      procedure Intent (Value : Target_Intent) is
      begin
         Number (if Value.Present then Value.Origin.Sequence else 0);
         if Value.Present then
            Field (Value.Origin.Label);
            Field (Value.Origin.Available_At);
            Shares (Value.Target);
         end if;
      end Intent;
      procedure Emit (Event : Opening_Event) is
      begin
         Field (if Event.Disposition = Filled then "fill" else "missing");
         Number (Event.Slot);
         if Event.Disposition = Filled then
            Intent ((True, Event.Origin, Event.Desired));
            Field (if Event.Direction = Buy then "buy" else "sell");
            Shares (Event.Quantity);
            Field (Trim (Event.Price'Image));
            Shares (Event.Before);
            Shares (Event.After);
         else
            Intent (Event.Pending);
         end if;
      end Emit;
   begin
      Field ("market-backtest-minute-v1");
      Field (Data.Digest);
      Field (case Data.Model is when Next_Eligible_Minute_Open => "next-eligible-minute-open");
      Number (Model_Version);
      Shares (Data.Ceiling);
      Number (Data.Keys);
      for P of Data.Holdings loop
         Field (Bars.Image (P.Key.Provider));
         Field (To_String (P.Key.Symbol));
         Field (Bars.Image (P.Key.Feed));
         Field (Bars.Image (P.Key.Adjustment));
         Field (To_String (P.Key.Timeframe));
         Field (To_String (P.Key.Currency));
         Field (To_String (P.Key.Asof));
         Shares (P.Initial);
      end loop;
      Number (Data.Minutes);
      for Release of Data.Times loop
         while Opening <= Release.Through loop
            declare
               Info : Minute_Timing renames Data.Times (Opening).Timing;
            begin
               Field ("opening");
               Number (Opening);
               Field (Info.Day);
               Number (Info.Interval_Index);
               Field (Info.Label);
               while Index <= Data.Last and then Data.Log (Index).Sequence = Opening loop
                  Emit (Event_At (Item, Index));
                  Index := Index + 1;
               end loop;
            end;
            Opening := Opening + 1;
         end loop;
         Field ("release");
         Number (Release.Timing.Sequence);
         Field (Release.Timing.Available_At);
         Field (Release.Timing.Stage'Image);
         if Release.Timing.Stage = Replay.Evaluation then
            for Slot in Data.Holdings'Range loop
               declare
                  Value : constant Strategies.Quantity := Data.Decisions (Release.Timing.Sequence, Slot);
               begin
                  Field (if Value = Absent then "" else Trim (Value'Image));
               end;
            end loop;
         end if;
      end loop;
      Field ("final");
      Number (Data.Counts (Replay.Warm_Up));
      Number (Data.Counts (Replay.Evaluation));
      for P of Data.Holdings loop
         Shares (P.Final);
         Intent (P.Desired);
         Intent (Unfulfilled (P));
      end loop;
   end Write_Trace;
end Market.Backtest.Intraday;
