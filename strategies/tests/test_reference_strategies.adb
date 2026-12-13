--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with GNAT.SHA256;
with Market.Backtest.Portfolios;
with Market.Indicators;
with Market.Reference.Buy_Hold;
with Market.Reference.Cash;
with Market.Reference.Dual_SMA;
with Market.Reference.RSI;
with Market.Strategies.Runner;
with Replay_Test_Data;

procedure Test_Reference_Strategies is
   package Data renames Replay_Test_Data;
   package R renames Data.R;
   package C renames Data.C;
   package S renames Market.Strategies;
   package Driver renames S.Runner;
   package Ref renames Market.Reference;
   package BT renames Market.Backtest;
   package P renames BT.Portfolios;
   use type S.Run_Outcome, S.Quantity;

   type Probe (Subject : not null access S.Strategy'Class) is limited new S.Strategy with record
      Starts, Calls, Finishes, Empty : Natural := 0;
   end record;
   overriding procedure Start (Self : in out Probe);
   overriding procedure On_Release (Self : in out Probe; Batch : R.Batch; Decisions : in out S.Decision_Set);
   overriding procedure Finish (Self : in out Probe; Outcome : S.Run_Outcome);

   overriding procedure Start (Self : in out Probe) is
   begin
      Self.Starts := Self.Starts + 1;
      Self.Calls := 0;
      Self.Empty := 0;
      Self.Subject.Start;
   end Start;

   overriding procedure On_Release (Self : in out Probe; Batch : R.Batch; Decisions : in out S.Decision_Set) is
   begin
      Self.Calls := Self.Calls + 1;
      pragma Assert (R.Information (Batch).Sequence = Self.Calls);
      if not R.Available (Batch, 1) and then not R.Available (Batch, 2) then
         Self.Empty := Self.Empty + 1;
      end if;
      Self.Subject.On_Release (Batch, Decisions);
   end On_Release;

   overriding procedure Finish (Self : in out Probe; Outcome : S.Run_Outcome) is
   begin
      pragma Assert (Outcome = S.Completed);
      Self.Finishes := Self.Finishes + 1;
      Self.Subject.Finish (Outcome);
   end Finish;

   Calendar : constant C.Session_Calendar := Data.Schedule (14);
   Scope : R.Scope := Data.Settings (Calendar);
   Keys : constant R.Series_List := Data.Keys (2);
   Input : aliased R.Snapshot;
   Financial : aliased R.Snapshot;
   Cash_A, Cash_B : aliased Ref.Cash.Instance;
   Buy_A, Buy_B : aliased Ref.Buy_Hold.Instance;
   SMA_A, SMA_B : aliased Ref.Dual_SMA.Instance;
   RSI_A, RSI_B : aliased Ref.RSI.Instance;

   procedure Read
     (Key : Data.S.Series; First, Last : C.Timestamp; Limit : Positive;
      Visit : not null access procedure (Actual : Data.S.Series; Item : Data.B.Bar))
   is
      pragma Unreferenced (First, Last, Limit);
   begin
      for N in 1 .. C.Session_Count (Calendar) loop
         --  Entire release 5 missing. The full keys also intentionally share a symbol.
         if N /= 5 then
            Visit (Key, Data.Bar (Key, C.Session_At (Calendar, N).Label_UTC,
                                  (if Key.Asof = Keys (1).Asof then N else 2 * N)));
         end if;
      end loop;
   end Read;

   procedure Compare (First, Fresh : not null access S.Strategy'Class; Expect : Natural := Natural'Last) is
      A : Probe (First);
      B : Probe (Fresh);
      type Images is array (Positive range <>) of Unbounded_String;
      Baseline : Images (1 .. 11);
      N, Accepted : Natural := 0;

      procedure Consume (Batch : Driver.Decision_Batch) is
      begin
         N := N + 1;
         pragma Assert (Driver.Information (Batch).Sequence = N + 3);
         Accepted := Accepted + Driver.Intention_Count (Batch);
         if N = 2 then
            pragma Assert (Driver.Intention_Count (Batch) = 0);
         end if;
         Baseline (N) := To_Unbounded_String (Driver.Canonical_Image (Batch));
      end Consume;

      procedure Match (Batch : Driver.Decision_Batch) is
      begin
         N := N + 1;
         pragma Assert (Baseline (N) = Driver.Canonical_Image (Batch));
      end Match;

      Cursor : R.Session := R.Initialize (Input'Access);
      Schedule : BT.Execution_Schedule (1 .. C.Session_Count (Calendar));
      Settings : constant P.Configuration := (8_500_000_000, 2.0, (33_000_000, 37), 23,
                                                P.Cash_Constrained_Next_Open, 252);

      function Trace_Hash (Strategy : in out S.Strategy'Class) return String is
         Result : constant P.Result := P.Run (Financial'Access, Strategy, Schedule, Settings);
         Context : GNAT.SHA256.Context := GNAT.SHA256.Initial_Context;
         procedure Hash (Bytes : String) is
         begin
            GNAT.SHA256.Update (Context, Bytes);
         end Hash;
      begin
         P.Write_Trace (Result, Hash'Access);
         return GNAT.SHA256.Digest (Context);
      end Trace_Hash;
   begin
      Driver.Run (A, Cursor, 2.0, Consume'Access);
      pragma Assert (N = 11 and then (Expect = Natural'Last or else Accepted = Expect));
      for Pass in 1 .. 2 loop
         R.Reset (Cursor);
         N := 0;
         if Pass = 1 then
            Driver.Run (A, Cursor, 2.0, Match'Access);
         else
            Driver.Run (B, Cursor, 2.0, Match'Access);
         end if;
         pragma Assert (N = 11);
      end loop;
      pragma Assert (A.Starts = 2 and A.Finishes = 2 and B.Starts = 1 and B.Finishes = 1);
      pragma Assert (A.Calls = 14 and B.Calls = 14 and A.Empty = 1 and B.Empty = 1);
      for Slot in Schedule'Range loop
         declare
            Day : constant C.Date := C.Session_At (Calendar, Slot).Day;
         begin
            Schedule (Slot) := (Day, Day & "T14:30:00Z");
         end;
      end loop;
      declare
         Before : constant String := Trace_Hash (A);
         Again : constant String := Trace_Hash (A);
         Other : constant String := Trace_Hash (B);
      begin
         pragma Assert (Before = Again and then Before = Other);
      end;
   end Compare;

   Identities : R.Series_List := Keys;
begin
   Scope.Evaluation_Start := C.Session_At (Calendar, 4).Day;
   Scope.Missing := R.Allow_Missing;
   Identities (2).Symbol := Keys (1).Symbol;
   Identities (2).Asof := To_Unbounded_String ("2024-02-01");
   R.Admit (Input, Scope, Calendar, Identities, Read'Access);
   R.Admit (Financial, Scope, Calendar, Keys, Read'Access);
   Ref.Buy_Hold.Configure (Buy_A, (Long_Target => 1.25));
   Ref.Buy_Hold.Configure (Buy_B, (Long_Target => 1.25));
   Ref.Dual_SMA.Configure (SMA_A, (2, 4, 1.25));
   Ref.Dual_SMA.Configure (SMA_B, (2, 4, 1.25));
   Ref.RSI.Configure (RSI_A, (2, 30.0, 70.0, 1.25));
   Ref.RSI.Configure (RSI_B, (2, 30.0, 70.0, 1.25));
   begin
      Ref.Dual_SMA.Configure (SMA_A, (4, 4, 1.25));
      raise Program_Error;
   exception
      when Market.Indicators.Invalid_Parameter => null;
   end;
   begin
      Ref.RSI.Configure (RSI_A, (2, 30.0, 101.0, 1.25));
      raise Program_Error;
   exception
      when Market.Indicators.Invalid_Parameter => null;
   end;
   Compare (Cash_A'Access, Cash_B'Access, 0);
   Compare (Buy_A'Access, Buy_B'Access, 2);
   Compare (SMA_A'Access, SMA_B'Access, 20);
   Compare (RSI_A'Access, RSI_B'Access);
   Ada.Text_IO.Put_Line ("reference strategies: same-symbol independent slots, warm-up, lifecycle and Start reuse");
end Test_Reference_Strategies;