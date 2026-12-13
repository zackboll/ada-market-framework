--  SPDX-License-Identifier: Apache-2.0

with Ada.Calendar;
with Ada.Command_Line;
with Ada.Exceptions;
with Ada.Real_Time;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Example_Averages;
with Market.Strategies.Runner;
with Replay_Test_Data;

procedure Test_Strategies is
   package D renames Replay_Test_Data;
   package B renames D.B;
   package C renames D.C;
   package R renames D.R;
   package K renames D.S;
   package S renames Market.Strategies;
   package Runner renames S.Runner;
   use type B.Price, B.Volume, K.Series, R.Phase, S.Run_Outcome, S.Quantity;
   use type Runner.Intention;

   procedure Assert (Condition : Boolean; What : String) is
   begin
      if not Condition then
         raise Program_Error with What;
      end if;
   end Assert;

   function Pair return R.Series_List is
      Result : R.Series_List := D.Keys (2);
   begin
      Result (2).Symbol := Result (1).Symbol;
      Result (1).Currency := To_Unbounded_String ("CAD");
      Result (2).Asof := To_Unbounded_String ("2024-02-02");
      return Result;
   end Pair;

   Calendar : constant C.Session_Calendar := D.Schedule (6);
   Keys     : constant R.Series_List := Pair;
   Fraction : constant S.Target_Quantity := 100.12345678;

   procedure Fixture (Input : in out R.Snapshot; Reverse_Keys, Change_Future : Boolean := False) is
      type Close_List is array (1 .. 5) of B.Price;
      A : constant Close_List := (10.0, 12.0, 14.0, 8.0, 16.0);
      Z : constant Close_List := (30.0, 20.0, 10.0, 1.0, 12.0);
      Wanted : constant R.Series_List :=
        (if Reverse_Keys then (Keys (2), Keys (1)) else Keys);
      Scope : R.Scope := D.Settings (Calendar);
      procedure Read
        (Key : K.Series; First, Last : C.Timestamp; Limit : Positive;
         Visit : not null access procedure (Actual : K.Series; Item : B.Bar))
      is
         Remaining : Natural := Limit;
      begin
         for I in A'Range loop
            declare
               Label : constant C.Timestamp := C.Session_At (Calendar, I).Label_UTC;
               Close : constant B.Price :=
                 (if Key = Keys (2) then Z (I)
                  elsif Change_Future and then I = 5 then 2.0 else A (I));
            begin
               if Label >= First and then Label <= Last and then not (I = 4 and Key = Keys (2)) then
                  Visit (Key, B.Create (To_String (Key.Symbol), Label, Close - 0.01,
                         Close + 0.00000001, Close - 0.02, Close, 0.12345678,
                         Key.Provider, Key.Feed, Key.Adjustment));
                  Remaining := Remaining - 1;
                  exit when Remaining = 0;
               end if;
            end;
         end loop;
      end Read;
   begin
      Scope.Evaluation_Start := "2000-01-03";
      Scope.Missing := R.Allow_Missing;
      R.Admit (Input, Scope, Calendar, Wanted, Read'Access);
   end Fixture;

   type Trace is array (3 .. 6) of Unbounded_String;

   function Expected (Future_Changed : Boolean := False) return Trace is
      Prefix : constant String := "19:market-decisions-v1";
      Key_1  : constant String := "9:synthetic6:TESTA09:synthetic3:raw4:1Day3:CAD10:2024-01-01";
      Key_2  : constant String := "9:synthetic6:TESTA09:synthetic3:raw4:1Day3:USD10:2024-02-02";
      Flat   : constant String := "10:0.00000000";
      Long   : constant String := "12:100.12345678";
   begin
      --  Fast period 1 vs slow period 3, using present closes only:
      --  day 3: 14 > 12, 10 < 20; day 4: 8 < 34/3, second stream absent;
      --  day 5: 16 > 38/3 (or 2 < 24/3), 12 < 42/3 (12 would be above
      --  the average if day 4 had been filled with zero or carried forward).
      --  Day 6: both absent.
      return
        (3 => To_Unbounded_String (Prefix & "1:320:2000-01-03T21:10:00Z1:2" &
                                  Key_1 & Long & Key_2 & Flat),
         4 => To_Unbounded_String (Prefix & "1:420:2000-01-04T21:10:00Z1:1" & Key_1 & Flat),
         5 => To_Unbounded_String (Prefix & "1:520:2000-01-05T21:10:00Z1:2" &
                                  Key_1 & (if Future_Changed then Flat else Long) & Key_2 & Flat),
         6 => To_Unbounded_String (Prefix & "1:620:2000-01-06T21:10:00Z1:0"));
   end Expected;

   function Collect
     (Self : in out S.Strategy'Class; Session : in out R.Session;
      Slow : Boolean := False) return Trace
   is
      use type Ada.Real_Time.Time;
      Result : Trace;
      Next   : Natural := Result'First;
      procedure Consume (Batch : Runner.Decision_Batch) is
         Info : constant R.Release := Runner.Information (Batch);
         Copy : constant Runner.Decision_Batch := Batch;
      begin
         Assert (Info.Sequence = Next and then Info.Stage = R.Evaluation, "release order");
         if Slow then
            delay until Ada.Real_Time.Clock + Ada.Real_Time.Milliseconds (2);
         end if;
         Result (Next) := To_Unbounded_String (Runner.Canonical_Image (Copy));
         Next := Next + 1;
      end Consume;
   begin
      Runner.Run (Self, Session, Fraction, Consume'Access);
      Assert (Next = Result'Last + 1, "one consumer call per evaluation release");
      return Result;
   end Collect;

   procedure Reproducibility is
      Input, Permuted, Changed : aliased R.Snapshot;
      A, Z : Example_Averages.Instance;
   begin
      Fixture (Input);
      Fixture (Permuted, Reverse_Keys => True);
      Fixture (Changed, Change_Future => True);
      Example_Averages.Configure (A, (1, 3, Fraction, False));
      Example_Averages.Configure (Z, (1, 3, Fraction, True));
      declare
         Session_1 : R.Session := R.Initialize (Input'Access);
         Session_2 : R.Session := R.Initialize (Permuted'Access);
         Session_3 : R.Session := R.Initialize (Changed'Access);
         Baseline  : constant Trace := Collect (A, Session_1);

         task type Worker (Backwards : Boolean) is
            entry Result (Passed : out Boolean);
         end Worker;
         task body Worker is
            Local : Example_Averages.Instance;
            Session : R.Session := R.Initialize (Input'Access);
            OK : Boolean := False;
         begin
            begin
               Example_Averages.Configure (Local, (1, 3, Fraction, Backwards));
               OK := Collect (Local, Session, Slow => True) = Baseline;
            exception
               when others => null;
            end;
            accept Result (Passed : out Boolean) do
               Passed := OK;
            end Result;
         end Worker;
         Parallel_1 : Worker (False);
         Parallel_2 : Worker (True);
         OK_1, OK_2 : Boolean;
      begin
         Parallel_1.Result (OK_1);
         Parallel_2.Result (OK_2);
         Assert (OK_1 and OK_2, "independent tasks sharing only the admitted snapshot");
         Assert (Baseline = Expected, "independently calculated baseline bytes");
         R.Reset (Session_1);
         Assert (Collect (A, Session_1) = Baseline, "repeated run initializes fresh indicators");
         Assert (Collect (Z, Session_2, Slow => True) = Baseline,
                 "independent instance, permuted keys, reverse proposals and slow consumer");
         declare
            Other : constant Trace := Collect (A, Session_3);
         begin
            Assert (Other = Expected (True) and then Other (3 .. 4) = Baseline (3 .. 4) and then
                    Other (5) /= Baseline (5), "future price changes only its own/later releases");
         end;
      end;
   end Reproducibility;

   type Behavior is
     (Observe, Warm_Target, Below_Zero, Above_Ceiling, Duplicate, Unknown_Slot, Zero_Slot,
      Wrong_Provider, Wrong_Symbol, Wrong_Feed, Wrong_Adjustment,
      Wrong_Timeframe, Wrong_Currency, Wrong_Asof, Missing_Target,
      Start_Error, Release_Error, Consumer_Error, Finish_Error, Full);
   User_Error, Cleanup_Error : exception;

   type Probe is limited new S.Strategy with record
      Mode : Behavior := Observe;
      Starts, Releases, Finishes : Natural := 0;
      Outcome : S.Run_Outcome := S.Completed;
      Saw_Validation_Error : Boolean := False;
      Fail_Cleanup : Boolean := False;
   end record;

   overriding procedure Start (Self : in out Probe);
   overriding procedure On_Release
     (Self : in out Probe; Batch : R.Batch; Decisions : in out S.Decision_Set);
   overriding procedure Finish (Self : in out Probe; Outcome : S.Run_Outcome);

   overriding procedure Start (Self : in out Probe) is
   begin
      Self.Starts := Self.Starts + 1;
      Self.Releases := 0;
      Self.Saw_Validation_Error := False;
      if Self.Mode = Start_Error then
         raise User_Error with "start failure";
      end if;
   end Start;

   overriding procedure On_Release
     (Self : in out Probe; Batch : R.Batch; Decisions : in out S.Decision_Set)
   is
      Info : constant R.Release := R.Information (Batch);
      Key  : K.Series := R.Key_At (Batch, 1);
      Slot : Integer := 1;
      Target : S.Quantity := 0.0;
   begin
      Self.Releases := Self.Releases + 1;
      Assert (Info.Occurred and then Info.Sequence = Self.Releases, "whole callback/sequence");
      if Self.Mode = Full then
         for I in reverse 1 .. R.Series_Count (Batch) loop
            S.Set_Target (Decisions, I, R.Key_At (Batch, I), S.Quantity (I));
         end loop;
         return;
      end if;
      Assert (R.Series_Count (Batch) = 2 and then Key = Keys (1) and then
              R.Key_At (Batch, 2) = Keys (2), "whole release and stable seven-field slots");
      Assert (Info.Day = C.Session_At (Calendar, Info.Sequence).Day and then
              Info.Available_At = Info.Day & "T21:10:00Z" and then
              Info.Stage = (if Info.Sequence < 3 then R.Warm_Up else R.Evaluation),
              "replay metadata unchanged");
      Assert (R.Available (Batch, 1) = (Info.Sequence < 6) and then
              R.Available (Batch, 2) = (Info.Sequence not in 4 | 6), "exact presence");
      for I in 1 .. 2 loop
         if R.Available (Batch, I) then
            declare
               Bar : constant B.Bar := R.Observation (Batch, I);
               Close : constant B.Price := B.Close_Price (Bar);
            begin
               Assert (B.Timestamp (Bar) = Info.Day & "T05:00:00Z" and then
                       B.Open_Price (Bar) = Close - 0.01 and then
                       B.High_Price (Bar) = Close + 0.00000001 and then
                       B.Low_Price (Bar) = Close - 0.02 and then
                       B.Trade_Volume (Bar) = 0.12345678, "original exact OHLCV and label");
               if Info.Sequence = 1 then
                  Assert (Close = (if I = 1 then 10.0 else 30.0), "simultaneous initial closes");
               end if;
            end;
         end if;
      end loop;

      if Self.Mode = Release_Error and then Info.Sequence = 4 then
         S.Set_Target (Decisions, 1, Key, 0.0);
         raise User_Error with "release failure";
      elsif Self.Mode = Warm_Target and then Info.Sequence = 1 then
         null;
      elsif Info.Sequence = 4 and then Self.Mode = Missing_Target then
         --  Ensure there is a valid proposal before the invalid one.
         S.Set_Target (Decisions, 1, Key, 0.0);
         Slot := 2;
         Key := Keys (2);
      elsif Info.Sequence = 3 then
         S.Set_Target (Decisions, 1, Key, Fraction);
         if Self.Mode not in Below_Zero .. Wrong_Asof then
            return;
         end if;
         if Self.Mode /= Duplicate then
            Slot := 2;
            Key := Keys (2);
         end if;
         case Self.Mode is
            when Below_Zero       => Target := -0.00000001;
            when Above_Ceiling    => Target := Fraction + 0.00000001;
            when Unknown_Slot     => Slot := R.Max_Series + 1;
            when Zero_Slot        => Slot := 0;
            when Wrong_Provider   => Key.Provider := B.Alpaca;
            when Wrong_Symbol     => Key.Symbol := To_Unbounded_String ("OTHER");
            when Wrong_Feed       => Key.Feed := B.IEX;
            when Wrong_Adjustment => Key.Adjustment := B.Split;
            when Wrong_Timeframe  => Key.Timeframe := To_Unbounded_String ("1Hour");
            when Wrong_Currency   => Key.Currency := Keys (1).Currency;
            when Wrong_Asof       => Key.Asof := Keys (1).Asof;
            when others           => null;
         end case;
      else
         return;
      end if;

      begin
         S.Set_Target (Decisions, Slot, Key, Target);
         raise Program_Error with "invalid proposal accepted";
      exception
         when S.Invalid_Decision =>
            Self.Saw_Validation_Error := True;
            --  Suppression must not turn earlier proposals into publications.
      end;
   end On_Release;

   overriding procedure Finish (Self : in out Probe; Outcome : S.Run_Outcome) is
   begin
      Self.Finishes := Self.Finishes + 1;
      Self.Outcome := Outcome;
      if Self.Fail_Cleanup or else Self.Mode = Finish_Error then
         raise Cleanup_Error with "cleanup failure";
      end if;
   end Finish;

   procedure Lifecycle_And_Validation is
      Input : aliased R.Snapshot;
      Calls : Natural := 0;
      Mode  : Behavior := Observe;
      procedure Consume (Batch : Runner.Decision_Batch) is
         Info : constant R.Release := Runner.Information (Batch);
      begin
         Calls := Calls + 1;
         Assert (Info.Sequence = Calls + 2 and then Info.Stage = R.Evaluation, "publish order");
         if Calls = 1 then
            Assert (Runner.Intention_Count (Batch) = 1 and then
                    Runner.Intention_At (Batch, 1) = (Keys (1), Fraction), "ceiling equality");
         else
            Assert (Runner.Intention_Count (Batch) = 0, "new set empty after previous target");
         end if;
         if Mode = Consumer_Error and then Calls = 2 then
            raise User_Error with "consumer failure";
         end if;
      end Consume;
   begin
      Fixture (Input);
      for Choice in Observe .. Finish_Error loop
         declare
            use Ada.Exceptions;
            Self : Probe;
            Session : R.Session := R.Initialize (Input'Access);
            Validation : constant Boolean := Choice in Warm_Target .. Missing_Target;
            Expected_Release : constant Natural :=
              (case Choice is
               when Start_Error => 0,
               when Warm_Target => 1,
               when Below_Zero .. Wrong_Asof => 3,
               when Missing_Target | Release_Error | Consumer_Error => 4,
               when others => 6);
            Expected_Calls : constant Natural :=
              (case Choice is
               when Observe | Finish_Error => 4,
               when Missing_Target | Release_Error => 1,
               when Consumer_Error => 2,
               when others => 0);
            Expected_Error : constant Exception_Id :=
              (if Validation then S.Invalid_Decision'Identity
               elsif Choice = Finish_Error then Cleanup_Error'Identity
               elsif Choice = Observe then Null_Id else User_Error'Identity);
         begin
            Self.Mode := Choice;
            Self.Fail_Cleanup := Choice not in Observe | Finish_Error;
            Calls := 0;
            Mode := Choice;
            begin
               Runner.Run (Self, Session, Fraction, Consume'Access);
               Assert (Expected_Error = Null_Id, "expected terminal error: " & Choice'Image);
            exception
               when Error : others =>
                  Assert (Exception_Identity (Error) = Expected_Error,
                          "preserve initial error: " & Exception_Information (Error));
                  if Choice in Start_Error .. Consumer_Error then
                     Assert (Exception_Message (Error) =
                             (case Choice is
                              when Start_Error => "start failure",
                              when Release_Error => "release failure",
                              when others => "consumer failure"), "original exception message");
                  end if;
            end;
            Assert (Self.Starts = 1 and then Self.Finishes = 1 and then
                    Self.Releases = Expected_Release and then Calls = Expected_Calls and then
                    Self.Saw_Validation_Error = Validation and then
                    Self.Outcome = (if Choice in Observe | Finish_Error then S.Completed else S.Failed),
                    "terminal lifecycle: " & Choice'Image);
            Assert (R.Current (Session).Occurred = (Expected_Release /= 0), "cursor presence");
            if Expected_Release /= 0 then
               Assert (R.Current (Session).Sequence = Expected_Release, "cursor stopped on failure");
               begin
                  Runner.Run (Self, Session, Fraction, Consume'Access);
                  raise Program_Error with "advanced session was silently resumed";
               exception
                  when Runner.Session_Not_Fresh =>
                     Assert (Self.Starts = 1 and then Self.Finishes = 1, "preflight calls no hooks");
               end;
            end if;
            R.Reset (Session);
            Calls := 0;
            Mode := Observe;
            Self.Mode := Observe;
            Self.Fail_Cleanup := False;
            Runner.Run (Self, Session, Fraction, Consume'Access);
            Assert (Self.Starts = 2 and then Self.Releases = 6 and then Self.Finishes = 2 and then
                    Self.Outcome = S.Completed and then Calls = 4, "explicit fresh run after failure");
         end;
      end loop;
   end Lifecycle_And_Validation;

   procedure Boundaries is
      Zero : constant C.Session_Calendar := D.Schedule (0);
      One  : constant C.Session_Calendar := D.Schedule (1);
      All_Keys : constant R.Series_List := D.Keys (R.Max_Series);
      Empty, Filled : aliased R.Snapshot;
      No_Releases, Maximum : Probe;
      Calls : Natural := 0;
      procedure Consume (Batch : Runner.Decision_Batch) is
      begin
         Calls := Calls + 1;
         Assert (Runner.Intention_Count (Batch) = S.Max_Intentions, "maximum capacity");
         for I in All_Keys'Range loop
            Assert (Runner.Intention_At (Batch, I) = (All_Keys (I), S.Quantity (I)),
                    "maximum batch in canonical order");
         end loop;
         begin
            declare
               Unused : constant Runner.Intention := Runner.Intention_At (Batch, S.Max_Intentions + 1);
            begin
               raise Program_Error with "out-of-range intention was accepted";
            end;
         exception
            when Constraint_Error => null;
         end;
      end Consume;
   begin
      D.Generate (Empty, D.Settings (Zero), Zero, Keys);
      D.Generate (Filled, D.Settings (One), One, All_Keys);
      declare
         Empty_Run : R.Session := R.Initialize (Empty'Access);
         Max_Run   : R.Session := R.Initialize (Filled'Access);
      begin
         Runner.Run (No_Releases, Empty_Run, 0.0, Consume'Access);
         Assert (No_Releases.Starts = 1 and then No_Releases.Finishes = 1 and then
                 No_Releases.Outcome = S.Completed and then No_Releases.Releases = 0 and then
                 not R.Current (Empty_Run).Occurred and then Calls = 0, "empty replay lifecycle");
         Maximum.Mode := Full;
         Runner.Run (Maximum, Max_Run, S.Quantity'Last, Consume'Access);
         Assert (Maximum.Outcome = S.Completed and then Maximum.Releases = 1 and then Calls = 1,
                 "maximum-capacity completion");
      end;
   end Boundaries;
begin
   if Ada.Command_Line.Argument_Count = 1 then
      Assert (Ada.Calendar.Year (Ada.Calendar.Clock) >
              Integer'Value (Ada.Command_Line.Argument (1)) + 10,
              "the process-local wall clock must actually be shifted");
   end if;
   Reproducibility;
   Lifecycle_And_Validation;
   Boundaries;
   Ada.Text_IO.Put_Line ("strategy tests passed");
end Test_Strategies;
