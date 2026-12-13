--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Real_Time;
with Ada.Text_IO;
with GNAT.SHA256;
with Market.Backtest.Money;
with Market.Backtest.Performance;
with Market.Collection.Calendars;
with Market.Reference.Buy_Hold;
with Market.Reference.Cash;
with Market.Reference.Dual_SMA;
with Market.Reference.RSI;
with Market.Replay.SQLite;
with Market.Strategies;
with Research_Config;

procedure Benchmark_Research is
   use Ada.Real_Time;
   use Ada.Text_IO;
   use Research_Config;
   package C renames Market.Collection;
   package S renames Market.Strategies;
   package F renames BT.Performance;
   package H renames GNAT.SHA256;
   type Timer is new Duration;
   procedure Show (Name : String; Elapsed : Time_Span) is
   begin
      Put_Line (Name & Timer'Image (Timer (To_Duration (Elapsed) * 1_000)));
   end Show;

   procedure Show_Peak_RSS is
      Status : File_Type;
   begin
      Open (Status, In_File, "/proc/self/status");
      while not End_Of_File (Status) loop
         declare
            Line : constant String := Get_Line (Status);
         begin
            if Line'Length >= 6 and then Line (1 .. 6) = "VmHWM:" then
               Put_Line ("peak_rss_kib " & Line (7 .. Line'Last - 3));
               exit;
            end if;
         end;
      end loop;
      Close (Status);
   end Show_Peak_RSS;

   type Probe (Subject : not null access S.Strategy'Class) is limited new S.Strategy with record
      Started, Entered, Finished : Time;
      Callbacks : Time_Span := Time_Span_Zero;
   end record;
   overriding procedure Start (Self : in out Probe);
   overriding procedure On_Release (Self : in out Probe; Batch : R.Batch; Decisions : in out S.Decision_Set);
   overriding procedure Finish (Self : in out Probe; Outcome : S.Run_Outcome);

   overriding procedure Start (Self : in out Probe) is
   begin
      Self.Started := Clock;
      Self.Subject.Start;
      Self.Entered := Clock;
   end Start;

   overriding procedure On_Release (Self : in out Probe; Batch : R.Batch; Decisions : in out S.Decision_Set) is
      Before : constant Time := Clock;
   begin
      Self.Subject.On_Release (Batch, Decisions);
      Self.Callbacks := Self.Callbacks + (Clock - Before);
   end On_Release;

   overriding procedure Finish (Self : in out Probe; Outcome : S.Run_Outcome) is
   begin
      Self.Finished := Clock;
      Self.Subject.Finish (Outcome);
   end Finish;

   Start_Setup : constant Time := Clock;
   Settings : constant Configuration := Read_Private (Ada.Command_Line.Argument (1));
   Calendar : constant C.Calendars.Snapshot := C.Calendars.Read_Private (U.To_String (Settings.Calendar_Path));
   Input : aliased R.Snapshot;

   procedure Execute (Strategy : not null access S.Strategy'Class) is
      Self : Probe (Strategy);
      Begin_Run : constant Time := Clock;
      Result : constant P.Result := P.Run (Input'Access, Self, Settings.Schedule, Settings.Finance);
      End_Run : constant Time := Clock;
      Points : F.Observations (1 .. P.Release_Count (Result, R.Evaluation));
      Baseline : constant C.Timestamp :=
        P.Session_At (Result, P.Release_Count (Result, R.Warm_Up) + 1).Opening.Opens_At;
      Context : H.Context := H.Initial_Context;
      Count : Natural := 0;
      T : Time;

      procedure Hash (Bytes : String) is
      begin
         H.Update (Context, Bytes);
         Count := Count + Bytes'Length;
      end Hash;

      procedure Count_Bytes (Bytes : String) is
      begin
         Count := Count + Bytes'Length;
      end Count_Bytes;
   begin
      Show ("run_ms", End_Run - Begin_Run);
      Show ("run_setup_ms", Self.Started - Begin_Run);
      Show ("strategy_start_ms", Self.Entered - Self.Started);
      Show ("strategy_callbacks_ms", Self.Callbacks);
      Show ("engine_residual_ms", Self.Finished - Self.Entered - Self.Callbacks);
      for Index in Points'Range loop
         declare
            V : constant P.Valuation := P.Valuation_At (Result, Index);
         begin
            Points (Index) := (V.Day, V.At_Time, V.Account.Equity, V.Stale_Holdings /= 0);
         end;
      end loop;
      T := Clock;
      declare
         use type BT.Money.Amount;
         Metrics : constant F.Summary := F.Analyze (Settings.Finance.Starting_Capital, Baseline,
                                                    Points, Settings.Finance.Periods);
      begin
         Show ("analytics_probe_ms", Clock - T);
         pragma Assert (Metrics.Net_Profit = P.Summary (Result).Metrics.Net_Profit);
      end;
      T := Clock;
      P.Write_Trace (Result, Count_Bytes'Access);
      Show ("trace_encode_ms", Clock - T);
      Count := 0;
      T := Clock;
      P.Write_Trace (Result, Hash'Access);
      declare
         Trace_ID : constant String := H.Digest (Context);
      begin
         Show ("trace_hash_ms", Clock - T);
         Put_Line ("trace_bytes" & Count'Image);
         Put_Line ("trace_sha256 " & Trace_ID);
      end;
      Show_Peak_RSS;
   end Execute;

   T : Time;
begin
   Validate_Schedule (Settings.Scope, Calendar.Calendar, Settings.Schedule);
   Show ("config_calendar_ms", Clock - Start_Setup);
   T := Clock;
   R.SQLite.Capture (Input, U.To_String (Settings.Database), Settings.Scope, Calendar.Calendar, Settings.Keys);
   Show ("capture_admit_ms", Clock - T);
   T := Clock;
   declare
      Replay_ID : constant String := R.Digest (Input);
   begin
      Show ("replay_digest_probe_ms", Clock - T);
      Put_Line ("replay_sha256 " & Replay_ID);
   end;
   case Settings.Strategy.Kind is
      when Cash =>
         declare
            Self : aliased Market.Reference.Cash.Instance;
         begin
            Execute (Self'Access);
         end;
      when Buy_Hold =>
         declare
            Self : aliased Market.Reference.Buy_Hold.Instance;
         begin
            Market.Reference.Buy_Hold.Configure (Self, Settings.Strategy.Buy);
            Execute (Self'Access);
         end;
      when Dual_SMA =>
         declare
            Self : aliased Market.Reference.Dual_SMA.Instance;
         begin
            Market.Reference.Dual_SMA.Configure (Self, Settings.Strategy.SMA);
            Execute (Self'Access);
         end;
      when RSI =>
         declare
            Self : aliased Market.Reference.RSI.Instance;
         begin
            Market.Reference.RSI.Configure (Self, Settings.Strategy.RSI_Settings);
            Execute (Self'Access);
         end;
   end case;
end Benchmark_Research;