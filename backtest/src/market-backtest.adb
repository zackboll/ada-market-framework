--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Unchecked_Deallocation;
with Market.Strategies.Runner;

package body Market.Backtest is
   package Runner renames Strategies.Runner;
   use type Bars.Price_Adjustment, Bars.Price, Strategies.Quantity, Replay.Phase, Storage.Series;

   procedure Free is new Ada.Unchecked_Deallocation (Result_Data, Result_Pointer);

   overriding procedure Finalize (Item : in out Result) is
   begin
      Free (Item.Data);
   end Finalize;

   function Unfulfilled (Position : Simulated_Position) return Pending_Target is
     (if Position.Desired.Present and then Position.Desired.Target /= Position.Final
      then Position.Desired else (Present => False));

   procedure Validate (Input : Replay.Snapshot; Schedule : Execution_Schedule; Keys : Replay.Series_List) is
      Prior_Release : Collection.Timestamp := (others => ' ');
   begin
      for Slot in Keys'Range loop
         if Keys (Slot).Adjustment /= Bars.Raw or else Keys (Slot).Currency /= "USD" or else
           Keys (Slot).Timeframe /= "1Day"
         then
            raise Invalid_Configuration with "requires_raw_usd_daily_series";
         end if;
         for Earlier in Keys'First .. Slot - 1 loop
            if Keys (Earlier).Symbol = Keys (Slot).Symbol then
               raise Invalid_Configuration with "duplicate_economic_symbol";
            end if;
         end loop;
      end loop;
      if Schedule'Length /= Replay.Release_Count (Input) then
         raise Invalid_Configuration with "opening_schedule_count";
      end if;
      for Sequence in 1 .. Schedule'Length loop
         declare
            Opening : Session_Opening renames Schedule (Schedule'First + (Sequence - 1));
            Session : constant Collection.Session := Replay.Scheduled_Session (Input, Sequence);
         begin
            Bars.Validate_Timestamp (Opening.Opens_At);
            if Opening.Day /= Session.Day or else Opening.Opens_At (1 .. 10) /= Session.Day then
               raise Invalid_Configuration with "opening_session_mismatch";
            end if;
            if Opening.Opens_At < Session.Label_UTC or else Opening.Opens_At >= Session.Eligible_UTC then
               raise Invalid_Configuration with "opening_outside_session_window";
            end if;
            if Opening.Opens_At <= Prior_Release then
               raise Invalid_Configuration with "overlapping_release_and_opening";
            end if;
            Prior_Release := Session.Eligible_UTC;
         end;
      end loop;
   exception
      when Bars.Invalid_Bar =>
         raise Invalid_Configuration with "invalid_opening_timestamp";
   end Validate;

   --  Causal order per scheduled session, driven by `Strategies.Runner`:
   --  the runner advances the replay and calls `Open_Session` before the
   --  strategy sees the session, so targets staged from earlier releases
   --  fill at this session's opening price only; then the strategy decides
   --  on the released bars, and `Stage_Targets` records its targets for the
   --  next opening. A target whose opening bar is missing stays pending and
   --  is logged as `Missing_Opening`. The causality and sequence checks
   --  repeat what `Validate` and the runner guarantee, so an internal
   --  defect fails with `Execution_Failure` instead of producing a
   --  look-ahead result. The trace holds at most one event per session and
   --  series, which sizes the bounded event log.
   function Run
     (Input : not null access constant Replay.Snapshot; Self : in out Strategies.Strategy'Class;
      Schedule : Execution_Schedule; Ceiling : Strategies.Target_Quantity;
      Model : Execution_Model) return Result
   is
      Keys : Replay.Series_List (1 .. Replay.Series_Count (Input.all));
   begin
      for Slot in Keys'Range loop
         Keys (Slot) := Replay.Key_At (Input.all, Slot);
      end loop;
      Validate (Input.all, Schedule, Keys);

      return Item : Result do
         Item.Data := new Result_Data (Keys'Length, Schedule'Length,
                                       Ada.Containers.Count_Type (Keys'Length * Schedule'Length));
         declare
            Data : Result_Data renames Item.Data.all;
            Cursor : Replay.Session := Replay.Initialize (Input);
            Processed : Natural := 0;
            Accepted : Natural := 0;

            procedure Open_Session (Batch : Replay.Batch) is
               Info : constant Replay.Release := Replay.Information (Batch);
               Sequence : constant Schedule_Index := Info.Sequence;
               Timing : Session_Timing renames Data.Times (Sequence);
               Opens_At : Collection.Timestamp renames Timing.Opening.Opens_At;
            begin
               if Sequence /= Processed + 1 or else Info.Day /= Timing.Opening.Day or else
                 Info.Available_At /= Timing.Completed_Bar.Eligible_UTC or else
                 Replay.Series_Count (Batch) /= Data.Keys
               then
                  raise Execution_Failure with "unexpected_replay_release";
               end if;

               for Slot in Data.Positions'Range loop
                  declare
                     Position : Simulated_Position renames Data.Positions (Slot);
                     Pending : constant Pending_Target := Unfulfilled (Position);
                  begin
                     if Pending.Present and then
                       (Pending.Origin.Sequence >= Sequence or else Pending.Origin.Available_At >= Opens_At)
                     then
                        raise Execution_Failure with "noncausal_pending_target";
                     end if;
                     if not Replay.Available (Batch, Slot) then
                        Data.Log.Append (Event_Row'(Missing_Opening, Sequence, Slot,
                          (if Pending.Present then Pending.Origin.Sequence else 0)));
                     elsif Pending.Present then
                        --  Only the admitted open is read for pricing. The label
                        --  is already exact by replay admission; no OHLCV filters.
                        declare
                           Price : constant Bars.Price := Bars.Open_Price (Replay.Observation (Batch, Slot));
                           Change : constant Strategies.Quantity := Pending.Target - Position.Final;
                        begin
                           if Price <= 0.0 or else Change = 0.0 then
                              raise Execution_Failure with "invalid_opening_fill";
                           end if;
                           Data.Log.Append (Event_Row'(Filled, Sequence, Slot, Pending.Origin.Sequence,
                                                      Price, Position.Final, Change));
                           Position.Final := Pending.Target;
                        end;
                     end if;
                  end;
               end loop;
               Timing.Stage := Info.Stage;
               Data.Counts (Info.Stage) := Data.Counts (Info.Stage) + 1;
               Processed := Sequence;
            end Open_Session;

            procedure Stage_Targets (Batch : Runner.Decision_Batch) is
               Info : constant Replay.Release := Runner.Information (Batch);
               Origin : constant Decision_Origin := (Info.Sequence, Info.Available_At);
               Slot : Positive := 1;
            begin
               if Info.Sequence /= Processed or else Info.Stage /= Replay.Evaluation then
                  raise Execution_Failure with "unexpected_decision_release";
               end if;
               --  The runner already validated the whole batch and sorted it by
               --  replay slot; merge it with the canonical keys in one pass.
               for Index in 1 .. Runner.Intention_Count (Batch) loop
                  declare
                     Intent : constant Runner.Intention := Runner.Intention_At (Batch, Index);
                  begin
                     while Slot <= Data.Keys and then Keys (Slot) /= Intent.Key loop
                        Slot := Slot + 1;
                     end loop;
                     if Slot > Data.Keys or else Intent.Target > Ceiling then
                        raise Execution_Failure with "unexpected_validated_target";
                     end if;
                     Data.Decisions (Info.Sequence, Slot) := (True, Intent.Target);
                     Data.Positions (Slot).Desired := (True, Origin, Intent.Target);
                     Slot := Slot + 1;
                  end;
               end loop;
               Accepted := Accepted + 1;
            end Stage_Targets;
         begin
            Data.Model := Model;
            Data.Ceiling := Ceiling;
            Data.Digest := Replay.Digest (Input.all);
            for Slot in Keys'Range loop
               Data.Positions (Slot) := (Keys (Slot), 0.0, 0.0, (Present => False));
            end loop;
            for Sequence in Data.Times'Range loop
               Data.Times (Sequence) := (Schedule (Schedule'First + (Sequence - 1)),
                                         Replay.Scheduled_Session (Input.all, Sequence), Replay.Warm_Up);
            end loop;
            Runner.Run (Self, Cursor, Ceiling, Stage_Targets'Access, Open_Session'Access);
            if Processed /= Data.Sessions or else Accepted /= Data.Counts (Replay.Evaluation) then
               raise Execution_Failure with "incomplete_execution_result";
            end if;
         end;
      end return;
   end Run;

   function Replay_Digest (Item : Result) return String is (Item.Data.Digest);

   function Model_Of (Item : Result) return Execution_Model is (Item.Data.Model);

   function Release_Count (Item : Result; Stage : Replay.Phase) return Natural is
     (Item.Data.Counts (Stage));

   function Session_At (Item : Result; Sequence : Positive) return Session_Timing is
     (Item.Data.Times (Sequence));

   function Instrument_Count (Item : Result) return Positive is (Item.Data.Keys);

   function Position_At (Item : Result; Slot : Positive) return Simulated_Position is
     (Item.Data.Positions (Slot));

   function Decision_At (Item : Result; Sequence, Slot : Positive) return Target_Intent is
      Cell : Decision_Cell renames Item.Data.Decisions (Sequence, Slot);
   begin
      return (if Cell.Present then (True, (Sequence, Item.Data.Times (Sequence).Completed_Bar.Eligible_UTC),
                                          Cell.Target) else (Present => False));
   end Decision_At;

   function Event_Count (Item : Result) return Natural is (Natural (Item.Data.Log.Length));

   function Event_At (Item : Result; Index : Positive) return Opening_Event is
      Row : constant Event_Row := Item.Data.Log (Index);
      Timing : Session_Timing renames Item.Data.Times (Row.Sequence);
      Key : Storage.Series renames Item.Data.Positions (Row.Slot).Key;
      Intent : constant Target_Intent :=
        (if Row.Origin = 0 then (Present => False) else Decision_At (Item, Row.Origin, Row.Slot));
   begin
      if Row.Disposition = Missing_Opening then
         return (Missing_Opening, Key, Row.Sequence, Timing.Opening.Day, Timing.Opening.Opens_At,
                 Timing.Completed_Bar.Label_UTC, Intent);
      else
         --  All positions and targets are in [0, Quantity'Last], so their
         --  signed difference and its absolute value both fit exactly.
         return (Filled, Key, Row.Sequence, Timing.Opening.Day, Timing.Opening.Opens_At,
                 Timing.Completed_Bar.Label_UTC, Intent.Origin, (if Row.Change > 0.0 then Buy else Sell),
                 abs Row.Change, Row.Price, Row.Before, Intent.Target, Intent.Target);
      end if;
   end Event_At;

   procedure Write_Trace (Item : Result; Write : not null access procedure (Bytes : String)) is
      Data : Result_Data renames Item.Data.all;
      Index : Positive := 1;
      Last : constant Natural := Event_Count (Item);

      function Trim (Value : String) return String is (Ada.Strings.Fixed.Trim (Value, Ada.Strings.Left));
      procedure Field (Value : String) is
      begin
         Write (Trim (Value'Length'Image) & ":" & Value);
      end Field;
      procedure Number (Value : Natural) is
      begin
         Field (Trim (Value'Image));
      end Number;
      procedure Quantity (Value : Strategies.Target_Quantity) is
      begin
         Field (Trim (Value'Image));
      end Quantity;
      procedure Intent (Value : Target_Intent) is
      begin
         Number (if Value.Present then Value.Origin.Sequence else 0);
         if Value.Present then
            Field (Value.Origin.Available_At);
            Quantity (Value.Target);
         end if;
      end Intent;
   begin
      Field ("market-backtest-v1");
      Field (Data.Digest);
      Field (case Data.Model is when Next_Session_Open => "next-session-open");
      Number (Model_Version);
      Quantity (Data.Ceiling);
      Number (Data.Keys);
      for Position of Data.Positions loop
         Field (Bars.Image (Position.Key.Provider));
         Field (To_String (Position.Key.Symbol));
         Field (Bars.Image (Position.Key.Feed));
         Field (Bars.Image (Position.Key.Adjustment));
         Field (To_String (Position.Key.Timeframe));
         Field (To_String (Position.Key.Currency));
         Field (To_String (Position.Key.Asof));
         Quantity (Position.Initial);
      end loop;
      Number (Data.Sessions);
      for Sequence in Data.Times'Range loop
         declare
            Timing : Session_Timing renames Data.Times (Sequence);
         begin
            Field ("opening");
            Number (Sequence);
            Field (Timing.Opening.Day);
            Field (Timing.Opening.Opens_At);
            Field (Timing.Completed_Bar.Label_UTC);
            while Index <= Last and then Data.Log (Index).Sequence = Sequence loop
               declare
                  Event : constant Opening_Event := Event_At (Item, Index);
               begin
                  Field (if Event.Disposition = Filled then "fill" else "missing");
                  Number (Data.Log (Index).Slot);
                  if Event.Disposition = Filled then
                     Intent ((True, Event.Origin, Event.Desired));
                     Field (if Event.Direction = Buy then "buy" else "sell");
                     Quantity (Event.Quantity);
                     Field (Trim (Event.Price'Image));
                     Quantity (Event.Before);
                     Quantity (Event.After);
                  else
                     Intent (Event.Pending);
                  end if;
               end;
               Index := Index + 1;
            end loop;
            Field ("release");
            Field (Timing.Completed_Bar.Eligible_UTC);
            Field (if Timing.Stage = Replay.Warm_Up then "warm-up" else "evaluation");
            for Slot in Data.Positions'Range loop
               declare
                  Cell : Decision_Cell renames Data.Decisions (Sequence, Slot);
               begin
                  Field (if Cell.Present then Trim (Cell.Target'Image) else "");
               end;
            end loop;
         end;
      end loop;
      Field ("final");
      Number (Data.Counts (Replay.Warm_Up));
      Number (Data.Counts (Replay.Evaluation));
      for Position of Data.Positions loop
         Quantity (Position.Final);
         Intent (Position.Desired);
         Intent (Unfulfilled (Position));
      end loop;
   end Write_Trace;
end Market.Backtest;