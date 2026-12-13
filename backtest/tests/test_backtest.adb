--  SPDX-License-Identifier: Apache-2.0

with Ada.Exceptions;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Market.Backtest;
with Market.Strategies.Runner;
with Replay_Test_Data;

procedure Test_Backtest is
   package D renames Replay_Test_Data;
   package R renames D.R;
   package C renames D.C;
   package B renames D.B;
   package K renames D.S;
   package S renames Market.Strategies;
   package BT renames Market.Backtest;
   package Runner renames S.Runner;
   use type B.Price, K.Series, R.Phase, S.Quantity, S.Run_Outcome;
   use type BT.Side, BT.Opening_Disposition, BT.Opening_Event, BT.Execution_Model, BT.Target_Intent,
     BT.Execution_Schedule;

   function Openings (Calendar : C.Session_Calendar) return BT.Execution_Schedule is
      Result : BT.Execution_Schedule (1 .. C.Session_Count (Calendar));
   begin
      for I in Result'Range loop
         declare
            Day : constant C.Date := C.Session_At (Calendar, I).Day;
         begin
            Result (I) := (Day, Day & "T14:30:00Z");
         end;
      end loop;
      return Result;
   end Openings;

   function Trace (Item : BT.Result) return String is
      Text : Unbounded_String;
      procedure Write (Bytes : String) is
      begin
         Append (Text, Bytes);
      end Write;
   begin
      BT.Write_Trace (Item, Write'Access);
      return To_String (Text);
   end Trace;

   type Behavior is (Hand, Observe, Alternate, Extremes, Bad_Start, Bad_Release, Bad_Decision,
                     Bad_Finish, Bad_Warmup, Above_Ceiling);
   type Observed_Batches is array (1 .. 8) of R.Batch;
   Original, Cleanup : exception;
   type Probe is limited new S.Strategy with record
      Mode : Behavior := Hand;
      Starts, Releases, Finishes : Natural := 0;
      Outcome : S.Run_Outcome := S.Completed;
      Cleanup_Fails, Slow : Boolean := False;
      Record_Batches : Boolean := False;
      Log : Observed_Batches;
   end record;

   overriding procedure Start (Self : in out Probe);
   overriding procedure On_Release (Self : in out Probe; Batch : R.Batch; Decisions : in out S.Decision_Set);
   overriding procedure Finish (Self : in out Probe; Outcome : S.Run_Outcome);

   overriding procedure Start (Self : in out Probe) is
   begin
      Self.Starts := Self.Starts + 1;
      Self.Releases := 0;
      if Self.Mode = Bad_Start then
         raise Original with "start";
      end if;
   end Start;

   overriding procedure On_Release (Self : in out Probe; Batch : R.Batch; Decisions : in out S.Decision_Set) is
      Info : constant R.Release := R.Information (Batch);
   begin
      Self.Releases := Self.Releases + 1;
      pragma Assert (Info.Occurred and then Info.Sequence = Self.Releases);
      if Self.Record_Batches then
         Self.Log (Info.Sequence) := Batch;
      end if;
      if Self.Slow then
         delay 0.001; --  Qualification only: the simulation never consults elapsed time.
      end if;
      if Self.Mode = Bad_Release and then Info.Sequence = 2 then
         raise Original with "release";
      end if;
      if Info.Stage = R.Warm_Up and then Self.Mode /= Bad_Warmup then
         return;
      end if;
      --  Deliberately propose in reverse canonical order.
      for Slot in reverse 1 .. R.Series_Count (Batch) loop
         if R.Available (Batch, Slot) then
            pragma Assert (B.Timestamp (R.Observation (Batch, Slot)) (1 .. 10) = Info.Day);
            declare
               Key : constant K.Series := R.Key_At (Batch, Slot);
               Target : constant S.Quantity :=
                 (case Self.Mode is
                     when Observe => -1.0,
                     when Alternate => (if Info.Sequence mod 2 = 1 then 0.00000001 else 0.0),
                     when Extremes => (if Info.Sequence = 1 then S.Quantity'Last else 0.0),
                     when Above_Ceiling => 0.00000001,
                     when others =>
                       (case Info.Sequence is
                           when 1 | 2 => 100.0, when 3 => 150.0, when 4 => 40.0,
                           when 6 => 0.0, when 7 => 0.00000001, when 8 => 1.12345678,
                           when others => -1.0));
            begin
               if Target >= 0.0 then
                  S.Set_Target (Decisions, Slot, Key, Target);
               end if;
               if Self.Mode = Bad_Decision and then Info.Sequence = 2 then
                  begin
                     S.Set_Target (Decisions, Slot, Key, Target);
                     raise Program_Error with "duplicate proposal accepted";
                  exception
                     when S.Invalid_Decision => null; --  Runner must reject the poisoned batch.
                  end;
               end if;
            end;
         end if;
      end loop;
   end On_Release;

   overriding procedure Finish (Self : in out Probe; Outcome : S.Run_Outcome) is
   begin
      Self.Finishes := Self.Finishes + 1;
      Self.Outcome := Outcome;
      if Outcome = S.Completed and then Self.Mode = Bad_Finish then
         raise Original with "finish";
      elsif Outcome = S.Failed and then Self.Cleanup_Fails then
         raise Cleanup with "cleanup";
      end if;
   end Finish;

   Calendar : constant C.Session_Calendar := D.Schedule (8);
   Schedule : constant BT.Execution_Schedule := Openings (Calendar);
   type Presence is array (1 .. 8) of Boolean;
   Two : constant R.Series_List := D.Keys (2);

   procedure Capture
     (Input : in out R.Snapshot; Keys : R.Series_List; Seen : Presence := (others => True);
      Changed_OHLCV, Changed_Open, Warm, Strict : Boolean := False)
   is
      Scope : R.Scope := D.Settings (Calendar);
      procedure Read
        (Key : K.Series; First, Last : C.Timestamp; Limit : Positive;
         Visit : not null access procedure (Actual : K.Series; Item : B.Bar))
      is
         Remaining : Natural := Limit;
      begin
         for I in Seen'Range loop
            declare
               Label : constant C.Timestamp := C.Session_At (Calendar, I).Label_UTC;
               Open : constant B.Price := (if I = 2 then 103.0 elsif I = 7 and Changed_Open then 199.12345678
                                           else 100.0 + B.Price (I));
               Changed : constant Boolean := I = 2 and Changed_OHLCV;
            begin
               if Seen (I) and then Label >= First and then Label <= Last then
                  Visit (Key, B.Create (To_String (Key.Symbol), Label, Open,
                         (if Changed then 210.0 else 200.0), (if Changed then 80.0 else 90.0),
                         (if Changed then 150.0 else 100.0), (if Changed then 0.0 else 0.12345678),
                         Key.Provider, Key.Feed, Key.Adjustment));
                  Remaining := Remaining - 1;
                  exit when Remaining = 0;
               end if;
            end;
         end loop;
      end Read;
   begin
      if not Strict then
         Scope.Missing := R.Allow_Missing;
      end if;
      if Warm then
         Scope.Evaluation_Start := Schedule (2).Day;
      end if;
      R.Admit (Input, Scope, Calendar, Keys, Read'Access);
   end Capture;

   procedure Hand_Cases is
      Self, Other : Probe;
      Base, Permuted, Nonopening_Change, Open_Change : aliased R.Snapshot;
   begin
      Capture (Base, Two);
      Capture (Permuted, (Two (2), Two (1)));
      Capture (Nonopening_Change, Two, Changed_OHLCV => True);
      Capture (Open_Change, Two, Changed_Open => True);
      declare
         Run : constant BT.Result := BT.Run (Base'Access, Self, Schedule, 150.0, BT.Next_Session_Open);
         Again : constant BT.Result := BT.Run (Base'Access, Self, Schedule, 150.0, BT.Next_Session_Open);
         procedure Verify (Slot, Ordinal, Session, Origin : Positive; Direction : BT.Side;
                           Quantity, Before, After : S.Quantity; Price : B.Price) is
            Event : constant BT.Simulated_Fill := BT.Event_At (Run, (Ordinal - 1) * 2 + Slot);
         begin
            pragma Assert (Event.Key = Two (Slot) and Event.Session_Sequence = Session and
              Event.Origin.Sequence = Origin and Event.Day = Schedule (Session).Day and
              Event.Opens_At = Schedule (Session).Opens_At and
              Event.Origin.Available_At = Schedule (Origin).Day & "T21:10:00Z" and
              Event.Opens_At > Event.Origin.Available_At and
              Event.Observation_Label = Schedule (Session).Day & "T05:00:00Z" and
              Event.Direction = Direction and Event.Quantity = Quantity and Event.Price = Price and
              Event.Before = Before and Event.After = After and Event.Desired = After);
         end Verify;
      begin
         pragma Assert (Self.Starts = 2 and Self.Releases = 8 and Self.Finishes = 2);
         pragma Assert (BT.Event_Count (Run) = 10 and BT.Instrument_Count (Run) = 2 and
           BT.Model_Of (Run) = BT.Next_Session_Open and BT.Replay_Digest (Run) = R.Digest (Base));
         for Slot in 1 .. 2 loop
            Verify (Slot, 1, 2, 1, BT.Buy, 100.0, 0.0, 100.0, 103.0);
            Verify (Slot, 2, 4, 3, BT.Buy, 50.0, 100.0, 150.0, 104.0);
            Verify (Slot, 3, 5, 4, BT.Sell, 110.0, 150.0, 40.0, 105.0);
            Verify (Slot, 4, 7, 6, BT.Sell, 40.0, 40.0, 0.0, 107.0);
            Verify (Slot, 5, 8, 7, BT.Buy, 0.00000001, 0.0, 0.00000001, 108.0);
            declare
               Position : constant BT.Simulated_Position := BT.Position_At (Run, Slot);
               Pending : constant BT.Pending_Target := BT.Unfulfilled (Position);
            begin
               pragma Assert (Position.Initial = 0.0 and then Position.Final = 0.00000001 and then
                 Pending.Present and then Pending.Origin.Sequence = 8 and then Pending.Target = 1.12345678);
               pragma Assert (not BT.Decision_At (Run, 5, Slot).Present and then
                 BT.Decision_At (Run, 6, Slot).Target = 0.0);
            end;
         end loop;
         Other.Slow := True;
         declare
            Reordered : constant BT.Result := BT.Run (Permuted'Access, Other, Schedule, 150.0, BT.Next_Session_Open);
            OHLCV : constant BT.Result := BT.Run (Nonopening_Change'Access, Self, Schedule, 150.0, BT.Next_Session_Open);
            Future : constant BT.Result := BT.Run (Open_Change'Access, Self, Schedule, 150.0, BT.Next_Session_Open);
         begin
            pragma Assert (Trace (Reordered) = Trace (Run) and Trace (Again) = Trace (Run));
            pragma Assert (BT.Replay_Digest (OHLCV) /= BT.Replay_Digest (Run));
            for I in 1 .. BT.Event_Count (Run) loop
               declare
                  Expected : BT.Opening_Event := BT.Event_At (Run, I);
               begin
                  pragma Assert (BT.Event_At (OHLCV, I) = Expected);
                  if I in 7 .. 8 then
                     Expected.Price := 199.12345678;
                  end if;
                  pragma Assert (BT.Event_At (Future, I) = Expected);
               end;
            end loop;
         end;
      end;
   end Hand_Cases;

   procedure Runner_Equivalence is
      use type R.Release;
      Base : aliased R.Snapshot;
      Plain, Simulated : Probe;
      Accepted : Natural := 0;
   begin
      Capture (Base, Two, (4 | 8 => False, others => True), Warm => True);
      Plain.Record_Batches := True;
      Simulated.Record_Batches := True;
      declare
         Cursor : R.Session := R.Initialize (Base'Access);
         Run : constant BT.Result := BT.Run (Base'Access, Simulated, Schedule, 150.0, BT.Next_Session_Open);
         procedure Compare (Batch : Runner.Decision_Batch) is
            Info : constant R.Release := Runner.Information (Batch);
            Index : Natural := 0;
         begin
            Accepted := Accepted + 1;
            pragma Assert (Info.Sequence = Accepted + 1);
            for Slot in Two'Range loop
               declare
                  Decision : constant BT.Target_Intent := BT.Decision_At (Run, Info.Sequence, Slot);
               begin
                  if Decision.Present then
                     Index := Index + 1;
                     pragma Assert (Runner.Intention_At (Batch, Index).Key = Two (Slot) and
                       Runner.Intention_At (Batch, Index).Target = Decision.Target and
                       Decision.Origin.Available_At = Info.Available_At);
                  end if;
               end;
            end loop;
            pragma Assert (Index = Runner.Intention_Count (Batch));
         end Compare;
      begin
         Runner.Run (Plain, Cursor, 150.0, Compare'Access);
         pragma Assert (Plain.Releases = Simulated.Releases and Plain.Releases = 8 and Accepted = 7);
         for I in Plain.Log'Range loop
            declare
               A : R.Batch renames Plain.Log (I);
               Z : R.Batch renames Simulated.Log (I);
            begin
               pragma Assert (R.Information (A) = R.Information (Z) and
                 R.Series_Count (A) = R.Series_Count (Z));
               for Slot in 1 .. R.Series_Count (A) loop
                  pragma Assert (R.Key_At (A, Slot) = R.Key_At (Z, Slot) and
                    R.Available (A, Slot) = R.Available (Z, Slot));
                  if R.Available (A, Slot) then
                     pragma Assert (B.To_CSV (R.Observation (A, Slot)) = B.To_CSV (R.Observation (Z, Slot)));
                  end if;
               end loop;
            end;
         end loop;
      end;
   end Runner_Equivalence;

   procedure Missing_And_Empty is
      Deferred, All_Missing, Empty, Strict : aliased R.Snapshot;
      Empty_Calendar : constant C.Session_Calendar := D.Schedule (0);
      Self : Probe;
      Seen : constant Presence := (2 | 3 | 8 => False, others => True);
   begin
      Capture (Deferred, Two (1 .. 1), Seen);
      Capture (All_Missing, Two (1 .. 1), (others => False), Warm => True);
      D.Generate (Empty, D.Settings (Empty_Calendar), Empty_Calendar, Two);
      begin
         Capture (Strict, Two (1 .. 1), Seen, Strict => True);
         raise Program_Error with "strict policy accepted missing input";
      exception
         when R.Incomplete_Coverage => null;
      end;
      declare
         A : constant BT.Result := BT.Run (Deferred'Access, Self, Schedule, 150.0, BT.Next_Session_Open);
         Z : constant BT.Result := BT.Run (All_Missing'Access, Self, Schedule, 150.0, BT.Next_Session_Open);
         E : constant BT.Result := BT.Run (Empty'Access, Self, Openings (Empty_Calendar), 0.0, BT.Next_Session_Open);
         Fill : constant BT.Simulated_Fill := BT.Event_At (A, 3);
      begin
         pragma Assert (Self.Starts = 3 and Self.Finishes = 3 and Self.Releases = 0 and Self.Outcome = S.Completed);
         pragma Assert (BT.Event_Count (A) = 6 and BT.Event_Count (Z) = 8 and BT.Event_Count (E) = 0);
         for I in 1 .. 2 loop
            declare
               Missing : constant BT.Opening_Event := BT.Event_At (A, I);
            begin
               pragma Assert (Missing.Disposition = BT.Missing_Opening and then Missing.Session_Sequence = I + 1 and then
                 Missing.Pending.Present and then Missing.Pending.Origin.Sequence = 1 and then
                 Missing.Pending.Target = 100.0);
            end;
         end loop;
         pragma Assert (Fill.Session_Sequence = 4 and Fill.Origin.Sequence = 1 and Fill.Price = 104.0);
         pragma Assert (BT.Event_At (A, 6).Pending.Target = 0.00000001 and
           BT.Unfulfilled (BT.Position_At (A, 1)).Target = 0.00000001);
         pragma Assert (BT.Release_Count (Z, R.Warm_Up) = 1 and BT.Release_Count (Z, R.Evaluation) = 7 and
           BT.Release_Count (E, R.Evaluation) = 0 and BT.Position_At (E, 2).Final = 0.0);
         for I in 1 .. 8 loop
            pragma Assert (BT.Event_At (Z, I).Disposition = BT.Missing_Opening and then
              not BT.Event_At (Z, I).Pending.Present and then not BT.Decision_At (Z, I, 1).Present);
         end loop;
      end;
   end Missing_And_Empty;

   procedure Admission is
      Base, Adjusted, Foreign, Duplicate, Delayed, Unadmitted : aliased R.Snapshot;
      Self : Probe;
      Keys : R.Series_List := Two;
      Bad : BT.Execution_Schedule := Schedule;
      Rows : C.Session_Lists.Vector;
      procedure Reject (Input : aliased R.Snapshot; Proposed : BT.Execution_Schedule; Reason : String) is
         use Ada.Exceptions;
      begin
         declare
            Unexpected : constant BT.Result := BT.Run (Input'Access, Self, Proposed, 150.0, BT.Next_Session_Open);
         begin
            raise Program_Error with "admission accepted " & Reason;
         end;
      exception
         when X : BT.Invalid_Configuration =>
            pragma Assert (Exception_Message (X) = Reason and Self.Starts = 0 and Self.Finishes = 0);
      end Reject;
   begin
      Capture (Base, Two);
      Keys (1).Adjustment := B.Split;
      Capture (Adjusted, Keys);
      Keys := Two;
      Keys (1).Currency := To_Unbounded_String ("CAD");
      Capture (Foreign, Keys);
      Keys := Two;
      Keys (2).Symbol := Keys (1).Symbol;
      Keys (2).Asof := To_Unbounded_String ("2024-02-02");
      Capture (Duplicate, Keys);
      Reject (Adjusted, Schedule, "requires_raw_usd_daily_series");
      Reject (Foreign, Schedule, "requires_raw_usd_daily_series");
      Reject (Duplicate, Schedule, "duplicate_economic_symbol");
      Reject (Base, Schedule (2 .. 8), "opening_schedule_count");
      Reject (Base, Schedule & Schedule (8), "opening_schedule_count");
      Bad (2) := Bad (1);
      Reject (Base, Bad, "opening_session_mismatch");
      Bad (1) := Schedule (2);
      Bad (2) := Schedule (1);
      Reject (Base, Bad, "opening_session_mismatch");
      Bad := Schedule;
      Bad (2).Opens_At (20) := 'X';
      Reject (Base, Bad, "invalid_opening_timestamp");
      Bad (2).Opens_At := Bad (2).Day & "T04:59:59Z";
      Reject (Base, Bad, "opening_outside_session_window");
      Bad (2).Opens_At := Bad (2).Day & "T21:10:00Z";
      Reject (Base, Bad, "opening_outside_session_window");
      for I in Schedule'Range loop
         Rows.Append (C.Session_At (Calendar, I));
      end loop;
      Rows (1).Eligible_UTC := Schedule (2).Opens_At;
      declare
         Custom : constant C.Session_Calendar := C.Create_Calendar
           ("delayed", "UTC", Schedule (1).Day, Schedule (8).Day, Rows, C.Max_Sessions);
      begin
         D.Generate (Delayed, D.Settings (Custom), Custom, Two);
      end;
      Reject (Delayed, Schedule, "overlapping_release_and_opening");
      Bad := Schedule;
      Bad (2).Opens_At := Bad (2).Day & "T14:29:59Z";
      Reject (Delayed, Bad, "overlapping_release_and_opening");
      begin
         Reject (Unadmitted, Schedule, "not admitted");
         raise Program_Error with "unadmitted input accepted";
      exception
         when R.Not_Admitted => pragma Assert (Self.Starts = 0);
      end;
      --  A scoped release index need not be a calendar index; array lower
      --  bounds also need not be 1.
      declare
         Scoped : aliased R.Snapshot;
         Scope : R.Scope := D.Settings (Calendar);
      begin
         Scope.Replay_Start := Schedule (2).Day;
         Scope.Evaluation_Start := Scope.Replay_Start;
         D.Generate (Scoped, Scope, Calendar, Two);
         Self.Mode := Observe;
         declare
            OK : constant BT.Result := BT.Run (Scoped'Access, Self, Schedule (2 .. 8), 0.0, BT.Next_Session_Open);
         begin
            pragma Assert (BT.Session_At (OK, 1).Opening.Day = Schedule (2).Day and Self.Releases = 7);
         end;
      end;
   end Admission;

   procedure Failures is
      use Ada.Exceptions;
      Input, Warm : aliased R.Snapshot;
      Self : Probe;
      procedure Attempt (Mode : Behavior; Expected : Exception_Id; Message : String; Releases : Natural;
                         Source : aliased R.Snapshot; Ceiling : S.Target_Quantity := 150.0) is
         Starts : constant Natural := Self.Starts;
         Finishes : constant Natural := Self.Finishes;
      begin
         Self.Mode := Mode;
         Self.Cleanup_Fails := True;
         declare
            Unexpected : constant BT.Result := BT.Run (Source'Access, Self, Schedule, Ceiling, BT.Next_Session_Open);
         begin
            raise Program_Error with "failed simulation returned a successful result";
         end;
      exception
         when X : others =>
            if Exception_Identity (X) /= Expected or else Exception_Message (X) /= Message then
               raise;
            end if;
            pragma Assert (Self.Starts = Starts + 1 and Self.Finishes = Finishes + 1 and Self.Releases = Releases and
              Self.Outcome = (if Mode = Bad_Finish then S.Completed else S.Failed));
      end Attempt;
   begin
      Capture (Input, Two);
      Capture (Warm, Two, Warm => True);
      Attempt (Bad_Start, Original'Identity, "start", 0, Input);
      Attempt (Bad_Release, Original'Identity, "release", 2, Input);
      Attempt (Bad_Decision, S.Invalid_Decision'Identity, "DUPLICATE_TARGET", 2, Input);
      Attempt (Bad_Finish, Original'Identity, "finish", 8, Input);
      Attempt (Bad_Warmup, S.Invalid_Decision'Identity, "WARM_UP_TARGET", 1, Warm);
      Attempt (Above_Ceiling, S.Invalid_Decision'Identity, "ABOVE_CEILING", 1, Input, 0.0);
      --  Inject a trusted opening driver failure via the same Runner path used
      --  by the backtest. Validated public inputs cannot create inconsistent
      --  internal execution state; no test fault switch is added to production.
      declare
         Cursor : R.Session := R.Initialize (Input'Access);
         Published, Opened : Natural := 0;
         procedure Consume (Batch : Runner.Decision_Batch) is
         begin
            pragma Assert (Runner.Information (Batch).Sequence = 1);
            Published := Published + 1;
         end Consume;
         procedure Fail_Open (Batch : R.Batch) is
         begin
            Opened := Opened + 1;
            if R.Information (Batch).Sequence = 2 then
               raise BT.Execution_Failure with "injected opening failure";
            end if;
         end Fail_Open;
      begin
         Self.Mode := Hand;
         begin
            Runner.Run (Self, Cursor, 150.0, Consume'Access, Fail_Open'Access);
            raise Program_Error with "runner ignored failed opening";
         exception
            when X : BT.Execution_Failure =>
               pragma Assert (Exception_Message (X) = "injected opening failure" and Self.Outcome = S.Failed and
                 Self.Releases = 1 and Published = 1 and Opened = 2 and R.Current (Cursor).Sequence = 2);
         end;
      end;
      declare
         Fresh : constant BT.Result := BT.Run (Warm'Access, Self, Schedule, 150.0, BT.Next_Session_Open);
      begin
         pragma Assert (Self.Outcome = S.Completed and Self.Releases = 8 and BT.Release_Count (Fresh, R.Warm_Up) = 1 and
           BT.Event_At (Fresh, 1).Origin.Sequence = 2 and BT.Event_At (Fresh, 1).Before = 0.0);
      end;
   end Failures;

   procedure Extremes_And_Maximum is
      Self : Probe;
      Max : constant C.Session_Calendar := D.Schedule (R.Max_Sessions);
      Input : aliased R.Snapshot;
   begin
      Self.Mode := Extremes;
      Capture (Input, Two);
      declare
         Run : constant BT.Result := BT.Run (Input'Access, Self, Schedule, S.Quantity'Last, BT.Next_Session_Open);
      begin
         pragma Assert (BT.Event_Count (Run) = 4 and BT.Event_At (Run, 1).Quantity = S.Quantity'Last and
           BT.Event_At (Run, 3).Direction = BT.Sell and BT.Event_At (Run, 3).Quantity = S.Quantity'Last and
           BT.Position_At (Run, 1).Final = 0.0);
      end;
      Self.Mode := Alternate;
      declare
         --  The result survives the local snapshot's finalization.
         function Owned_Run return BT.Result is
            Large : aliased R.Snapshot;
         begin
            D.Generate (Large, D.Settings (Max), Max, D.Keys (R.Max_Series));
            return BT.Run (Large'Access, Self, Openings (Max), 0.00000001, BT.Next_Session_Open);
         end Owned_Run;
         Run : constant BT.Result := Owned_Run;
         Count : constant Natural := R.Max_Observations - R.Max_Series;
      begin
         pragma Assert (Self.Releases = R.Max_Sessions and BT.Event_Count (Run) = Count and
           BT.Release_Count (Run, R.Evaluation) = R.Max_Sessions and BT.Instrument_Count (Run) = R.Max_Series);
         pragma Assert (BT.Event_At (Run, Count).Session_Sequence = R.Max_Sessions and
           BT.Event_At (Run, Count).Origin.Sequence = R.Max_Sessions - 1 and
           BT.Event_At (Run, Count).Key = BT.Position_At (Run, R.Max_Series).Key and
           BT.Unfulfilled (BT.Position_At (Run, R.Max_Series)).Target = 0.0);
      end;
   end Extremes_And_Maximum;
begin
   Hand_Cases;
   Runner_Equivalence;
   Missing_And_Empty;
   Admission;
   Failures;
   Extremes_And_Maximum;
   Ada.Text_IO.Put_Line ("PASS: deterministic daily simulated execution");
end Test_Backtest;