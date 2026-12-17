--  SPDX-License-Identifier: Apache-2.0

with Ada.Exceptions;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Market.Collection.Intraday;
with Market.Indicators.SMA;
with Market.Indicators.EMA;
with Market.Indicators.RSI;
with Replay_Test_Data; use Replay_Test_Data;

procedure Test_Replay is
   package Minutes renames Market.Collection.Intraday;
   January_July : constant Minutes.Schedule := Minutes.Create
     ("example", "America/New_York", "2024-01-01", "2024-07-31", Minutes.Interval_Lists.Empty_Vector);
   pragma Assert (Minutes.Covers (January_July, "2024-02-29", "2024-02-29"));
   pragma Assert (not Minutes.Covers (January_July, "2024-02-30", "2024-02-30"), "impossible February 30");
   pragma Assert (not Minutes.Covers (January_July, "2024-02-29", "2024-03-XX"));
   pragma Assert (not Minutes.Covers (January_July, "2024-03-01", "2024-02-29"));
   package I renames Market.Indicators;
   use type I.Sample;
   use type R.Release, R.Phase, S.Series;
   use type Ada.Exceptions.Exception_Id;

   Calendar : constant C.Session_Calendar := Schedule (70);
   Targets : R.Series_List := Keys (3);
   Request : R.Scope := Settings (Calendar);

   type Mode is (Regular, Empty, Gaps, Duplicate, Reversed, Off_Calendar, Out_Of_Range,
                 Wrong_Currency, Wrong_Asof, Wrong_Frame, Wrong_Bar, Changed_Future, Shorter);
   Scenario : Mode := Regular;
   Calls : Natural := 0;

   procedure Read
     (Key : S.Series; First, Last : C.Timestamp; Limit : Positive;
      Visit : not null access procedure (Actual : S.Series; Item : B.Bar))
   is
      Remaining : Natural := Limit;
      Actual : S.Series := Key;
      function Label (N : Positive) return C.Timestamp is (C.Session_At (Calendar, N).Label_UTC);
   begin
      Calls := Calls + 1;
      case Scenario is
         when Empty => return;
         when Duplicate =>
            Visit (Key, Bar (Key, Label (1), 1));
            Visit (Key, Bar (Key, Label (1), 2));
         when Reversed =>
            Visit (Key, Bar (Key, Label (2), 2));
            Visit (Key, Bar (Key, Label (1), 1));
         when Off_Calendar => Visit (Key, Bar (Key, First (1 .. 10) & "T00:01:00Z", 1));
         when Out_Of_Range => Visit (Key, Bar (Key, "1999-12-31T05:00:00Z", 1));
         when Wrong_Currency | Wrong_Asof | Wrong_Frame =>
            case Scenario is
               when Wrong_Currency => Actual.Currency := To_Unbounded_String ("EUR");
               when Wrong_Asof => Actual.Asof := To_Unbounded_String ("2023-01-01");
               when Wrong_Frame => Actual.Timeframe := To_Unbounded_String ("1Min");
               when others => null;
            end case;
            Visit (Actual, Bar (Key, Label (1), 1));
         when Wrong_Bar => Visit (Key, Bar (Targets (3), Label (1), 1));
         when others =>
            for N in 1 .. C.Session_Count (Calendar) loop
               if Label (N) >= First and then Label (N) <= Last and then
                 not (Scenario = Gaps and then (N = 2 or else (N = 3 and then Key = Targets (2)))) and then
                 not (Scenario = Shorter and then N > 60)
               then
                  Visit (Key, Bar (Key, Label (N), N + (if Scenario = Changed_Future and N > 60 then 1 else 0)));
                  Remaining := Remaining - 1;
                  exit when Remaining = 0;
               end if;
            end loop;
      end case;
   end Read;

   procedure Expect_Failure
     (Expected : Ada.Exceptions.Exception_Id; Settings : R.Scope; Selected : R.Series_List;
      Limits : R.Bounds := (others => <>); Before_Read : Boolean := False)
   is
      Input : aliased R.Snapshot;
      Before : constant Natural := Calls;
   begin
      begin
         R.Admit (Input, Settings, Calendar, Selected, Read'Access, Limits);
         raise Program_Error with "unexpected admission";
      exception
         when E : others =>
            if Ada.Exceptions.Exception_Identity (E) /= Expected then
               raise;
            end if;
      end;
      pragma Assert (not Before_Read or else Calls = Before);
      declare
      begin
         declare
            Run : R.Session := R.Initialize (Input'Access);
         begin
            raise Program_Error with "partial snapshot published";
         end;
      exception
         when R.Not_Admitted => null;
      end;
   end Expect_Failure;

   type Indicators is limited record
      SMA : I.SMA.State;
      EMA : I.EMA.State;
      RSI : I.RSI.State;
   end record;
   procedure Start (State : in out Indicators) is
   begin
      I.SMA.Initialize (State.SMA, 20);
      I.EMA.Initialize (State.EMA, 50);
      I.RSI.Initialize (State.RSI, 14);
   end Start;
   procedure Update (State : in out Indicators; Item : B.Bar) is
   begin
      I.SMA.Update (State.SMA, Item);
      I.EMA.Update (State.EMA, Item);
      I.RSI.Update (State.RSI, Item);
   end Update;
   procedure Equal (Left, Right : Indicators) is
   begin
      pragma Assert (I.SMA.Current (Left.SMA) = I.SMA.Current (Right.SMA));
      pragma Assert (I.EMA.Current (Left.EMA) = I.EMA.Current (Right.EMA));
      pragma Assert (I.RSI.Current (Left.RSI) = I.RSI.Current (Right.RSI));
   end Equal;

   procedure Check_Batches is
      Input, Changed, Prefix, Permuted : aliased R.Snapshot;
      Items, Other, Earlier : R.Batch;
      Replay_State, Direct_State, Baseline_State, Future_State : array (1 .. 3) of Indicators;
      Prior : C.Timestamp := (others => ' ');
      First : R.Batch;
   begin
      Scenario := Gaps;
      R.Admit (Input, Request, Calendar, Targets, Read'Access);
      R.Admit (Permuted, Request, Calendar, (Targets (3), Targets (1), Targets (2)), Read'Access);
      pragma Assert (R.Digest (Input) = R.Digest (Permuted));
      Scenario := Changed_Future;
      --  Compare future changes against complete and shorter histories below.
      R.Admit (Changed, Request, Calendar, Targets, Read'Access);
      Scenario := Shorter;
      R.Admit (Prefix, Request, Calendar, Targets, Read'Access);
      pragma Assert (R.Digest (Changed) /= R.Digest (Prefix));
      Scenario := Regular;
      declare
         Full : aliased R.Snapshot;
      begin
         R.Admit (Full, Request, Calendar, Targets, Read'Access);
         pragma Assert (R.Digest (Full) /= R.Digest (Changed));
         declare
            Run : R.Session := R.Initialize (Input'Access);
            Independent : R.Session := R.Initialize (Input'Access);
            Baseline : R.Session := R.Initialize (Full'Access);
            Future : R.Session := R.Initialize (Changed'Access);
            Short : R.Session := R.Initialize (Prefix'Access);
            Reordered : R.Session := R.Initialize (Permuted'Access);
         begin
            pragma Assert (not R.Current (Run).Occurred and not R.Information (Items).Occurred);
            pragma Assert (R.Series_Count (Items) = 0);
            for Slot in 1 .. 3 loop
               Start (Replay_State (Slot));
               Start (Direct_State (Slot));
               Start (Baseline_State (Slot));
               Start (Future_State (Slot));
            end loop;
            for N in 1 .. 70 loop
               pragma Assert (R.Has_Next (Run));
               R.Advance (Run, Items);
               R.Advance (Reordered, Other);
               pragma Assert (R.Current (Run) = R.Information (Items));
               pragma Assert (R.Information (Items) = R.Information (Other));
               pragma Assert (R.Current (Run).Sequence = N and R.Series_Count (Items) = 3);
               pragma Assert (R.Current (Run).Available_At > Prior);
               Prior := R.Current (Run).Available_At;
               pragma Assert (Prior = C.Session_At (Calendar, N).Eligible_UTC);
               pragma Assert (R.Current (Run).Stage = (if N < 51 then R.Warm_Up else R.Evaluation));
               if N = 1 then
                  First := Items;
               end if;
               for Slot in 1 .. 3 loop
                  declare
                     Key : constant S.Series := R.Key_At (Items, Slot);
                     Expected : S.Series renames Targets (Slot);
                     Present : constant Boolean := N /= 2 and then not (N = 3 and Slot = 2);
                  begin
                     pragma Assert (Key = Expected and R.Available (Items, Slot) = Present);
                     pragma Assert (Key = R.Key_At (Other, Slot) and R.Available (Other, Slot) = Present);
                     if Present then
                        pragma Assert (B.To_CSV (R.Observation (Items, Slot)) = B.To_CSV (R.Observation (Other, Slot)));
                        Update (Replay_State (Slot), R.Observation (Items, Slot));
                        Update (Direct_State (Slot), Bar (Key, C.Session_At (Calendar, N).Label_UTC, N));
                     else
                        begin
                           declare
                              Lost : constant B.Bar := R.Observation (Items, Slot);
                           begin
                              raise Program_Error with B.Timestamp (Lost);
                           end;
                        exception
                           when R.Absent_Observation => null;
                        end;
                     end if;
                     Equal (Replay_State (Slot), Direct_State (Slot));
                  end;
               end loop;
               if N <= 60 then
                  R.Advance (Baseline, Items);
                  R.Advance (Future, Other);
                  R.Advance (Short, Earlier);
                  pragma Assert (R.Information (Items) = R.Information (Other));
                  pragma Assert (R.Information (Items) = R.Information (Earlier));
                  for Slot in 1 .. 3 loop
                     pragma Assert (B.To_CSV (R.Observation (Items, Slot)) = B.To_CSV (R.Observation (Other, Slot)));
                     pragma Assert (B.To_CSV (R.Observation (Items, Slot)) = B.To_CSV (R.Observation (Earlier, Slot)));
                     Update (Future_State (Slot), R.Observation (Other, Slot));
                     Update (Baseline_State (Slot), R.Observation (Items, Slot));
                     Equal (Future_State (Slot), Baseline_State (Slot));
                  end loop;
               end if;
            end loop;
            pragma Assert (not R.Has_Next (Run) and not R.Current (Independent).Occurred);
            begin
               R.Advance (Run, Items);
               raise Program_Error;
            exception
               when R.End_Of_Replay => pragma Assert (R.Current (Run).Sequence = 70);
            end;
            R.Reset (Run);
            pragma Assert (not R.Current (Run).Occurred);
            while R.Has_Next (Run) loop
               R.Advance (Run, Items);
               R.Advance (Independent, Other);
               pragma Assert (R.Information (Items) = R.Information (Other));
               if R.Current (Run).Sequence = 1 then
                  pragma Assert (R.Information (Items) = R.Information (First));
               end if;
               for Slot in 1 .. 3 loop
                  pragma Assert (R.Available (Items, Slot) = R.Available (Other, Slot));
                  if R.Available (Items, Slot) then
                     pragma Assert (B.To_CSV (R.Observation (Items, Slot)) = B.To_CSV (R.Observation (Other, Slot)));
                     if R.Current (Run).Sequence = 1 then
                        pragma Assert (B.To_CSV (R.Observation (Items, Slot)) = B.To_CSV (R.Observation (First, Slot)));
                     end if;
                  end if;
               end loop;
            end loop;
            pragma Assert (not R.Has_Next (Independent));
         end;
      end;
   end Check_Batches;

   procedure Check_Scope_Digest is
      Input : R.Snapshot;
      Key : constant R.Series_List := Targets (1 .. 1);
      Full : constant R.Scope := Settings (Calendar);
      Selected : constant R.Scope :=
        (Full with delta Replay_Start => C.Session_At (Calendar, 2).Day,
         Evaluation_Start => C.Session_At (Calendar, 3).Day,
         Replay_End => C.Session_At (Calendar, 5).Day,
         Availability_Cutoff => C.Session_At (Calendar, 5).Eligible_UTC);
      Chosen : aliased R.Snapshot;
   begin
      Generate (Input, Full, Calendar, Key);
      Generate (Chosen, Selected, Calendar, Key);
      pragma Assert (R.Digest (Input) /= R.Digest (Chosen));
      declare
         Run : R.Session := R.Initialize (Chosen'Access);
         Batch : R.Batch;
      begin
         for N in 2 .. 5 loop
            R.Advance (Run, Batch);
            pragma Assert (R.Current (Run).Day = C.Session_At (Calendar, N).Day);
            pragma Assert (R.Current (Run).Sequence = N - 1);
         end loop;
         pragma Assert (not R.Has_Next (Run));
      end;
      declare
         Prior : constant String := R.Digest (Input);
         type Changes is (Cutoff, Boundary, Policy, Key_Field, Calendar_Field, Release_Time, Bounds_Only);
      begin
         for Change in Changes loop
            declare
               Other : R.Snapshot;
               Scope : R.Scope := Full;
               New_Key : R.Series_List := Key;
               New_Calendar : C.Session_Calendar := Calendar;
               Limits : R.Bounds;
            begin
               case Change is
                  when Cutoff => Scope.Availability_Cutoff := C.Session_At (Calendar, 70).Eligible_UTC;
                  when Boundary => Scope.Evaluation_Start := C.Session_At (Calendar, 2).Day;
                  when Policy => Scope.Missing := R.Allow_Missing;
                  when Key_Field => New_Key (1).Asof := To_Unbounded_String ("2024-02-01");
                  when Calendar_Field | Release_Time =>
                     declare
                        Days : C.Session_Lists.Vector;
                     begin
                        for N in 1 .. 70 loop
                           declare
                              Day : C.Session := C.Session_At (Calendar, N);
                           begin
                              if Change = Release_Time then
                                 Day.Eligible_UTC := Day.Day & "T22:00:00Z";
                              end if;
                              Days.Append (Day);
                           end;
                        end loop;
                        New_Calendar := C.Create_Calendar
                          ((if Change = Calendar_Field then "other-calendar" else C.Identity (Calendar)),
                           C.Timezone (Calendar), C.First_Date (Calendar), C.Last_Date (Calendar), Days, 70);
                     end;
                  when Bounds_Only => Limits := (1, 1, 70, 70, 70);
               end case;
               Generate (Other, Scope, New_Calendar, New_Key, Limits);
               pragma Assert ((R.Digest (Other) = Prior) = (Change = Bounds_Only));
            end;
         end loop;
         begin
            Generate (Input, Full, Calendar, Key);
            raise Program_Error with "immutable snapshot replaced";
         exception
            when R.Already_Admitted => pragma Assert (R.Digest (Input) = Prior);
         end;
      end;
   end Check_Scope_Digest;
begin
   --  Refuse the requested key itself before asking any reader for rows.
   Expect_Failure (R.Invalid_Request'Identity, Request,
                   (1 => (Targets (1) with delta Timeframe => To_Unbounded_String ("1Min"))), Before_Read => True);
   Targets (2).Symbol := Targets (1).Symbol;
   Targets (1).Currency := To_Unbounded_String ("CAD");
   Expect_Failure (R.Invalid_Request'Identity, Request, (Targets (1), Targets (1)), Before_Read => True);
   Expect_Failure (R.Invalid_Request'Identity, (Request with delta Availability_Cutoff => "2000-01-01T21:10:00Z"),
                   Targets, Before_Read => True);
   Expect_Failure (R.Invalid_Request'Identity, (Request with delta Evaluation_Start => "1999-12-31"),
                   Targets, Before_Read => True);
   Expect_Failure (R.Invalid_Request'Identity, (Request with delta Replay_End => "2001-01-01"),
                   Targets, Before_Read => True);
   Expect_Failure (R.Invalid_Request'Identity, (Request with delta Evaluation_Start => "2000-02-30"),
                   Targets, Before_Read => True);
   Expect_Failure (R.Limit_Exceeded'Identity, Request, Keys (33), Before_Read => True);
   Expect_Failure (R.Limit_Exceeded'Identity, Request, Targets, (Sessions => 69, others => <>), True);
   Expect_Failure (R.Limit_Exceeded'Identity, Request, Targets, (Per_Series => 69, others => <>));
   Expect_Failure (R.Limit_Exceeded'Identity, Request, Targets, (Observations => 70, others => <>));
   Expect_Failure (R.Limit_Exceeded'Identity, Request, Targets, (Events_Per_Batch => 2, others => <>));
   for Test in Duplicate .. Wrong_Bar loop
      Scenario := Test;
      Expect_Failure (R.Invalid_Observation'Identity, Request, Targets);
   end loop;
   Scenario := Empty;
   Expect_Failure (R.Incomplete_Coverage'Identity, Request, Targets);
   Request.Missing := R.Allow_Missing;
   Request.Evaluation_Start := C.Session_At (Calendar, 51).Day;
   declare
      Input, Closed : aliased R.Snapshot;
      No_Sessions : constant C.Session_Calendar := Schedule (0);
   begin
      R.Admit (Input, Request, Calendar, Targets (1 .. 1), Read'Access);
      Generate (Closed, Settings (No_Sessions), No_Sessions, Targets (1 .. 1));
      declare
         Run : R.Session := R.Initialize (Input'Access);
         None : R.Session := R.Initialize (Closed'Access);
         Batch : R.Batch;
      begin
         pragma Assert (not R.Has_Next (None) and not R.Current (None).Occurred);
         R.Advance (Run, Batch);
         pragma Assert (R.Series_Count (Batch) = 1 and then not R.Available (Batch, 1));
      end;
   end;
   Check_Batches;
   Check_Scope_Digest;
   declare
      Maximum : aliased R.Snapshot;
      All_Days : constant C.Session_Calendar := Schedule (R.Max_Sessions);
   begin
      Generate (Maximum, Settings (All_Days), All_Days, Keys (R.Max_Series));
      declare
         Run : R.Session := R.Initialize (Maximum'Access);
         Batch : R.Batch;
         Rows : Natural := 0;
      begin
         while R.Has_Next (Run) loop
            R.Advance (Run, Batch);
            pragma Assert (R.Series_Count (Batch) = R.Max_Series);
            for Slot in 1 .. R.Series_Count (Batch) loop
               pragma Assert (R.Available (Batch, Slot));
               Rows := Rows + 1;
            end loop;
         end loop;
         pragma Assert (Rows = R.Max_Observations);
      end;
   end;
   Ada.Text_IO.Put_Line ("replay tests passed");
end Test_Replay;