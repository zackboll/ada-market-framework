--  SPDX-License-Identifier: Apache-2.0
--  No arguments, or current year under shift_clock.so. See docs/intraday-strategies.md.
--  Check validation, ownership and lifecycle. Exit 0 or propagate failures.
with Ada.Calendar;
with Ada.Command_Line;
with Ada.Containers.Indefinite_Holders;
with Ada.Exceptions; use Ada.Exceptions;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Market.Bars;
with Market.Collection.Intraday;
with Market.Replay.Intraday;
with Market.Storage;
with Market.Strategies.Intraday.Runner;

procedure Test_Minute_Strategies is
   package B renames Market.Bars;
   package C renames Market.Collection.Intraday;
   package M renames Market.Replay.Intraday;
   package S renames Market.Strategies;
   package I renames S.Intraday;
   package R renames I.Runner;
   use type S.Run_Outcome, S.Quantity, Market.Storage.Series, R.Decision_Batch;
   package Copies is new Ada.Containers.Indefinite_Holders (R.Decision_Batch);
   Saved : Copies.Holder;
   Day : constant String := "2024-01-02";
   function Stamp (N : Positive) return Market.Collection.Timestamp is
     (Day & "T14:" & N'Image (2 .. 3) & ":00Z");
   Keys : Market.Replay.Series_List (1 .. 32);
   Spans : C.Interval_Lists.Vector;
   procedure Read
     (Key : Market.Storage.Series; First, Last : Market.Collection.Timestamp; Limit : Positive;
      Visit : not null access procedure (Actual : Market.Storage.Series; Item : B.Bar)) is
   begin
      pragma Assert (First = Stamp (30) and Last >= Stamp (33) and Limit >= 3);
      for J in 30 .. 33 loop
         if J /= 31 then
            Visit (Key, B.Create (To_String (Key.Symbol), Stamp (J), 1.0, 1.0, 1.0, 1.0,
                                  1.0, Key.Provider, Key.Feed, Key.Adjustment));
         end if;
      end loop;
   end Read;

   procedure Check (OK : Boolean; Name : String) is
   begin
      if not OK then
         raise Program_Error with "minute:" & Name;
      end if;
   end Check;

   type Mode is (Normal, Warm, Missing, Bad_Low, Bad_High, Wrong_Source, Wrong_Symbol,
                 Wrong_Feed, Wrong_Adjustment, Wrong_Frame, Wrong_Currency, Wrong_Asof,
                 Negative, Excess, Duplicate, Caught, Full, Extra, Zero, Maximal,
                 Init_Error, Release_Error, Consumer_Error, Finish_Error, Double_Error);
   Original, Cleanup : exception;
   type Rule is limited new I.Strategy with record
      Action : Mode := Normal;
      Starts, Calls, Finishes : Natural := 0;
      Outcome : S.Run_Outcome := S.Failed;
   end record;
   overriding procedure Start (Self : in out Rule);
   overriding procedure On_Release (Self : in out Rule; Batch : M.Batch; Decisions : in out I.Decision_Set);
   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome);

   overriding procedure Start (Self : in out Rule) is
   begin
      Self.Starts := Self.Starts + 1;
      Self.Calls := 0;
      if Self.Action = Init_Error then
         raise Original;
      end if;
   end Start;

   overriding procedure On_Release (Self : in out Rule; Batch : M.Batch; Decisions : in out I.Decision_Set) is
      Seq : constant Positive := M.Information (Batch).Sequence;
      Key : Market.Storage.Series := M.Key_At (Batch, 1);
      procedure Add (Slot : Integer; Target : S.Quantity := 0.0) is
      begin
         I.Set_Target (Decisions, Slot, Key, Target);
      end Add;
   begin
      Self.Calls := Self.Calls + 1;
      Check (Self.Calls = Seq, (if Self.Starts > 1 then "reset" else "callback"));
      if Seq = 1 then
         if Self.Action = Warm then
            Add (1);
         end if;
      elsif Seq = 2 then
         if Self.Action = Missing then
            Add (1);
         end if;
      elsif Seq = 3 then
         case Self.Action is
            when Wrong_Source .. Wrong_Asof =>
               case Self.Action is
                  when Wrong_Source => Key.Provider := B.Alpaca;
                  when Wrong_Symbol => Key.Symbol := To_Unbounded_String ("OTHER");
                  when Wrong_Feed => Key.Feed := B.IEX;
                  when Wrong_Adjustment => Key.Adjustment := B.Split;
                  when Wrong_Frame => Key.Timeframe := To_Unbounded_String ("1Day");
                  when Wrong_Currency => Key.Currency := To_Unbounded_String ("CAD");
                  when Wrong_Asof => Key.Asof := To_Unbounded_String ("2024-02-29");
                  when others => raise Program_Error;
               end case;
               Add (1);
            when Bad_Low => Add (0);
            when Bad_High => Add (33);
            when Negative => Add (1, S.Quantity'First);
            when Excess => Add (1, 1.25000002);
            when Duplicate => Add (1); Add (1);
            when Caught =>
               Add (1);
               begin
                  Add (0);
               exception
                  when S.Invalid_Decision => null;
               end;
            when Full | Extra =>
               for J in reverse Keys'Range loop
                  I.Set_Target (Decisions, J, Keys (J), S.Quantity (J));
               end loop;
               if Self.Action = Extra then
                  Add (33);
               end if;
            when Zero => Add (1);
            when Maximal => Add (1, S.Quantity'Last);
            when Release_Error | Double_Error => raise Original;
            when others => Add (1, 1.25000001);
         end case;
      end if;
   end On_Release;

   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome) is
   begin
      Self.Finishes := Self.Finishes + 1;
      Self.Outcome := Outcome;
      if Self.Action in Finish_Error | Double_Error then
         raise Cleanup;
      end if;
   end Finish;

   procedure Exercise (Input : aliased in M.Snapshot) is
      A : M.Session := M.Initialize (Input'Access);
      Other : M.Session := M.Initialize (Input'Access);
      Item : M.Batch;
      Published : Natural;
      Trace, Reference : Unbounded_String;
      Choice : Mode;
      First, Second : Rule;
      procedure Consume (Batch : R.Decision_Batch) is
         Seq : constant Positive := R.Information (Batch).Sequence;
      begin
         Published := Published + 1;
         Check (Seq = Published + 1, "empty");
         Append (Trace, R.Canonical_Image (Batch));
         if Seq = 2 and Choice = Missing then
            Check (False, "MISSING");
         elsif Seq = 3 then
            if Choice = Consumer_Error then
               raise Original;
            elsif Choice = Full then
               Check (R.Intention_Count (Batch) = 32, "capacity");
               for J in Keys'Range loop
                  Check (R.Intention_At (Batch, J).Key = Keys (J) and then
                         R.Intention_At (Batch, J).Target = S.Quantity (J), "order");
               end loop;
            elsif Choice in Normal | Zero | Maximal then
               Check (R.Intention_Count (Batch) = 1 and then R.Intention_At (Batch, 1).Target =
                      (case Choice is when Zero => 0.0, when Maximal => S.Quantity'Last,
                       when others => 1.25000001), "quantity");
               if Saved.Is_Empty then
                  Saved.Replace_Element (Batch);
               end if;
            end if;
         else
            Check (R.Intention_Count (Batch) = 0, "fresh set");
         end if;
      end Consume;
      procedure Stale is
         Probe : Rule;
         Rejected : Boolean := False;
      begin
         begin
            R.Run (Probe, A, 1.0, Consume'Access);
         exception
            when R.Session_Not_Fresh => Rejected := True;
            when others => Check (False, "stale");
         end;
         Check (Rejected and Probe.Starts = 0 and Probe.Finishes = 0, "stale");
      end Stale;
      procedure Repeat_Run (Self : in out Rule; Session : in out M.Session) is
      begin
         Trace := Null_Unbounded_String;
         Published := 0;
         R.Run (Self, Session, 1.25000001, Consume'Access);
         Check (Trace = Reference and Published = 3 and Self.Calls = 4, "rerun");
      end Repeat_Run;
   begin
      M.Advance (A, Item);
      Stale;
      for Action in Mode loop
         declare
            Self : Rule;
            Expected : constant Exception_Id :=
              (case Action is
                  when Warm .. Caught | Extra => S.Invalid_Decision'Identity,
                  when Init_Error | Release_Error | Consumer_Error | Double_Error => Original'Identity,
                  when Finish_Error => Cleanup'Identity,
                  when others => Null_Id);
            Position : constant Natural :=
              (case Action is
                  when Init_Error => 0, when Warm => 1, when Missing => 2,
                  when Normal | Full | Zero | Maximal | Finish_Error => 4, when others => 3);
            Calls : constant Natural :=
              (if Position <= 2 then 0 elsif Position = 4 then 3
               elsif Action = Consumer_Error then 2 else 1);
            Ceiling : constant S.Target_Quantity :=
              (case Action is when Zero => 0.0, when Maximal | Full | Extra => S.Quantity'Last,
               when others => 1.25000001);
            Seen : Exception_Id := Null_Id;
         begin
            M.Reset (A);
            Choice := Action;
            Self.Action := Action;
            Published := 0;
            Trace := Null_Unbounded_String;
            begin
               R.Run (Self, A, Ceiling, Consume'Access);
            exception
               when Program_Error => raise;
               when E : others =>
                  Seen := Exception_Identity (E);
                  if Action = Caught and Seen = Expected then
                     Check (Exception_Message (E) = "UNKNOWN_SLOT", "first fault");
                  end if;
            end;
            Check (Seen = Expected, Action'Image);
            Check (Self.Starts = 1 and Self.Finishes = 1 and Self.Calls = Position and
                   Self.Outcome = (if Position = 4 then S.Completed else S.Failed), "lifecycle");
            Check (Published = Calls, "atomic publication");
            Check ((if Position = 0 then not M.Current (A).Occurred else M.Current (A).Sequence = Position), "cursor");
            if Action = Normal then
               Reference := Trace;
               Stale;
            end if;
         end;
      end loop;
      Check (not M.Current (Other).Occurred, "independent");
      Choice := Normal;
      M.Reset (A);
      Repeat_Run (First, A);
      Repeat_Run (Second, Other);
      M.Reset (A);
      Repeat_Run (First, A);
   end Exercise;
begin
   if Ada.Command_Line.Argument_Count = 1 then
      Check (Ada.Calendar.Year (Ada.Calendar.Clock) > Integer'Value (Ada.Command_Line.Argument (1)) + 10, "clock");
   end if;
   for N in Keys'Range loop
      declare
         Code : constant Positive := 100 + N;
      begin
         Keys (N) := (B.Synthetic, To_Unbounded_String ("S" & Code'Image (2 .. 4)), B.Synthetic_Feed, B.Raw,
                      To_Unbounded_String ("1Min"), To_Unbounded_String ("USD"), To_Unbounded_String (Day));
      end;
   end loop;
   Spans.Append (C.Interval'(Day, Stamp (30), Stamp (34)));
   declare
      Input : aliased M.Snapshot;
   begin
      M.Admit (Input, (Stamp (30), Stamp (31), Stamp (33), 120, Stamp (36), Market.Replay.Allow_Missing),
               C.Create ("test", "UTC", Day, Day, Spans), Keys, Read'Access);
      Exercise (Input);
   end;
   declare
      Batch : constant R.Decision_Batch := Saved.Element;
      Bytes : constant String := R.Canonical_Image (Batch);
   begin
      Check (R.Information (Batch).Sequence = 3 and R.Intention_At (Batch, 1).Key = Keys (1), "retained");
      Check (Ada.Strings.Unbounded.Index (To_Unbounded_String (Bytes), "20:" & Stamp (32)) /= 0, "label");
      Check (Ada.Strings.Unbounded.Index (To_Unbounded_String (Bytes), "20:" & Stamp (35)) /= 0, "availability");
      begin
         declare
            Invalid : constant R.Intention := R.Intention_At (Batch, 2);
         begin
            raise Program_Error with "invalid index accepted";
         end;
      exception
         when Constraint_Error => null;
      end;
   end;
   Ada.Text_IO.Put_Line ("minute validation, lifecycle and ownership passed");
end Test_Minute_Strategies;
