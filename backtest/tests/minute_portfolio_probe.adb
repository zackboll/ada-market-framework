--  SPDX-License-Identifier: Apache-2.0
--  Run with DATABASE FIXTURE memory|db|bench (docs/intraday-portfolio.md).
--  Emit callback, decision and byte evidence or streaming timings. Errors propagate.
with Ada.Command_Line; use Ada.Command_Line;
with Ada.Containers.Indefinite_Vectors;
with Ada.Real_Time; use Ada.Real_Time;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Bars;
with Market.Collection.Intraday.Calendars;
with Market.Fixtures;
with Market.Backtest.Intraday.Portfolios;
with Market.Backtest.Money;
with Market.Backtest.Intraday.Performance.Relative;
with Market.Backtest.Intraday.Benchmarks;
with Market.Backtest.Performance;
with Market.Backtest.Intraday.Allocation;
with Market.Backtest.Costs;
with Market.Backtest.Sizing;
with GNAT.SHA256;
with Market.Replay.Intraday.SQLite;
with Market.Storage;
with Market.Strategies.Intraday;

procedure Minute_Portfolio_Probe is
   package B renames Market.Bars;
   package M renames Market.Replay.Intraday;
   package S renames Market.Strategies;
   package I renames S.Intraday;
   package C renames Market.Collection.Intraday;
   package X renames Market.Backtest.Intraday.Portfolios;
   package Money renames Market.Backtest.Money;
   Settings : X.Configuration;
   package K renames Market.Storage;
   use type S.Run_Outcome, K.Series, S.Quantity, X.Disposition, Money.Amount;
   Mode : constant String := Argument (3);
   File : File_Type;
   function Line return String is (Get_Line (File));
   function Number return Natural is (Natural'Value (Line));
   function Metadata (Info : M.Release) return String is
     (Info.Sequence'Image & " " & Info.Day & Info.Interval_Index'Image & " " & Info.Label &
      " " & Info.Available_At & " " & Info.Stage'Image);
   function Identity (Key : K.Series) return String is
     (B.Image (Key.Provider) & " " & To_String (Key.Symbol) & " " & B.Image (Key.Feed) & " " &
      B.Image (Key.Adjustment) & " " & To_String (Key.Timeframe) & " " & To_String (Key.Currency) &
      " " & To_String (Key.Asof));

   package A renames Market.Backtest.Intraday.Allocation;
   package Risk_Copies is new Ada.Containers.Indefinite_Vectors (Positive, A.Assessment, A."=");
   package Plan_Copies is new Ada.Containers.Indefinite_Vectors (Positive, A.Allocation_Plan, A."=");
   Risks : Risk_Copies.Vector;
   Plans : Plan_Copies.Vector;
   Limits : A.Configuration := (10_000, 10_000, 0, 2.0);
   Ranks : array (1 .. 64, 1 .. Market.Replay.Max_Series) of Natural;
   Construction : Time_Span := Time_Span_Zero;
   Inline : Natural := 0;
   Digest : GNAT.SHA256.Context := GNAT.SHA256.Initial_Context;
   Profiling : constant Boolean := Mode in "assess" | "plan" | "mixed" | "keep";
   Measuring : constant Boolean := Mode in "summary" | "detail" | "boundary";
   package Passive renames Market.Backtest.Intraday.Benchmarks;
   Comparing : Boolean := Mode = "relative";
   Choice : Passive.Kind := Passive.Fixed_Shares;
   Size : S.Target_Quantity := 1.0;
   Allocation_Bps : Natural := 10_000;
   Analytics : Boolean := False;
   Benchmark : constant Boolean := Comparing or Measuring or Profiling or Mode in "bench" | "feedback" | "dynamic" | "retain";
   type Policy is (Plain, Parity, Resize, Worked, Allocation);
   Method : Policy := (if Profiling then Allocation elsif Mode = "dynamic" then Resize elsif Mode in "feedback" | "retain" then Parity else Plain);
   package Copies is new Ada.Containers.Indefinite_Vectors (Positive, X.Account_Snapshot, X."=");
   Saved : Copies.Vector;
   Ceiling : S.Target_Quantity;
   --  Small oracle scenarios supply explicit scripts; large benchmarks
   --  generate alternating targets online without allocating a script.
   Script : array (1 .. 64, 1 .. Market.Replay.Max_Series) of S.Quantity;
   Forward, Slow : Boolean;
   type Rule is limited new I.Strategy with record
      Began : Time;
      Calls, Starts, Finishes : Natural := 0;
   end record;
   overriding procedure Start (Self : in out Rule);
   overriding procedure On_Release (Self : in out Rule; Batch : M.Batch; Decisions : in out I.Decision_Set);
   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome);
   overriding procedure Start (Self : in out Rule) is
   begin
      Self.Began := Clock;
      Self.Starts := Self.Starts + 1;
   end Start;
   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome) is
   begin
      pragma Assert (Outcome = S.Completed);
      Self.Finishes := Self.Finishes + 1;
   end Finish;
   procedure Observe (Self : in out Rule; Batch : M.Batch) is
      Width : constant Positive := M.Series_Count (Batch);
   begin
      Self.Calls := Self.Calls + 1;
      if Slow then
         delay 0.001;
      end if;
      if not Benchmark then
         Put_Line ("C" & Metadata (M.Information (Batch)));
         for J in 1 .. Width loop
            Put_Line ("K " & Identity (M.Key_At (Batch, J)) & " " &
                      (if M.Available (Batch, J) then B.To_CSV (M.Observation (Batch, J)) else "-"));
         end loop;
      end if;
   end Observe;
   overriding procedure On_Release (Self : in out Rule; Batch : M.Batch; Decisions : in out I.Decision_Set) is
      N : constant Positive := M.Information (Batch).Sequence;
      Width : constant Positive := M.Series_Count (Batch);
   begin
      Observe (Self, Batch);
      for J in 1 .. Width loop
         declare
            Slot : constant Positive := (if Forward then J else Width + 1 - J);
            Target : constant S.Quantity :=
              (if not Benchmark then Script (N, Slot)
               elsif not M.Available (Batch, Slot) then -1.0
               elsif Slot mod 3 = 0 or else N mod 19 = 0 then 2.0
               elsif Ceiling = 0.0 or else (Self.Calls / 20 + N) mod 2 = 0 then 0.0 else 1.0);
         begin
            if Target >= 0.0 then
               I.Set_Target (Decisions, Slot, M.Key_At (Batch, Slot), Target);
            end if;
         end;
      end loop;
   end On_Release;

   --  Test evidence only. Emit every field both at decision time and from
   --  retained values after replay, strategy and result finalization.
   procedure Evidence (Account : X.Account_Snapshot) is
      function USD (Value : Money.Amount) return String is (" " & Money.Image (Value));
      function Intent (D : Market.Backtest.Intraday.Target_Intent) return String is
        (if D.Present then D.Origin.Sequence'Image & " " & D.Origin.Label & " " & D.Origin.Available_At & D.Target'Image
         else " -");
      Config : constant X.Configuration := X.Settings_Of (Account);
      A : constant X.Balances := X.Balances_Of (Account);
   begin
      pragma Assert (Config.Starting_Capital = X.Starting_Capital (Account) and Config.Ceiling = X.Target_Ceiling (Account));
      Put_Line ("A" & Metadata (X.Information (Account)) & X.Instrument_Count (Account)'Image & " " &
                Config.Model'Image & USD (Config.Starting_Capital) & Config.Ceiling'Image & USD (Config.Commission.Fixed) &
                Config.Commission.Rate'Image & Config.Slippage'Image & USD (A.Cash) & USD (A.Basis) & USD (A.Realized) &
                USD (A.Unrealized) & USD (A.Market_Value) & USD (A.Equity) & USD (A.Commissions) & USD (A.Slippage) &
                USD (A.Buy_Notional) & USD (A.Sell_Notional));
      for J in 1 .. X.Instrument_Count (Account) loop
         declare
            P : constant X.Position := X.Position_At (Account, J);
            Mark : constant X.Closing_Mark := X.Mark_At (Account, J);
         begin
            pragma Assert (Mark.Key = P.Key);
            Put_Line ("H" & J'Image & " " & Identity (P.Key) & P.Shares'Image & USD (P.Basis) & USD (P.Realized) &
                      USD (P.Market_Value) & USD (P.Unrealized) & Intent (P.Desired) & Intent (P.Unresolved) &
                      (if Mark.Present then Metadata (Mark.Origin) & Mark.Price'Image & " " & Mark.Stale'Image else " -") &
                      " " & X.Cash_Deferred (Account, J)'Image);
         end;
      end loop;
   end Evidence;

   procedure Allocation_Evidence (Account : X.Account_Snapshot; Risk : A.Assessment; Plan : A.Allocation_Plan) is separate;
   procedure Recommend (Batch : M.Batch; Account : X.Account_Snapshot; Decisions : in out I.Decision_Set) is separate;

   type Observer is new X.Account_Strategy with record
      State : Rule;
   end record;
   overriding procedure Start (Self : in out Observer);
   overriding procedure Finish (Self : in out Observer; Outcome : S.Run_Outcome);
   overriding procedure On_Account_Release
     (Self : in out Observer; Batch : M.Batch; Account : X.Account_Snapshot; Decisions : in out I.Decision_Set);
   overriding procedure Start (Self : in out Observer) is
   begin
      Start (Self.State);
   end Start;
   overriding procedure Finish (Self : in out Observer; Outcome : S.Run_Outcome) is
   begin
      Finish (Self.State, Outcome);
   end Finish;
   overriding procedure On_Account_Release
     (Self : in out Observer; Batch : M.Batch; Account : X.Account_Snapshot; Decisions : in out I.Decision_Set)
   is
      use type Market.Replay.Phase;
      package Size renames Market.Backtest.Sizing;
      Config : constant X.Configuration := X.Settings_Of (Account);
      Funds : constant X.Balances := X.Balances_Of (Account);
      N : constant Positive := X.Information (Account).Sequence;
      function Close (J : Positive) return B.Price is (X.Mark_At (Account, J).Price);
      procedure Target (J : Positive; Q : S.Quantity) is
      begin
         I.Set_Target (Decisions, J, M.Key_At (Batch, J), Q);
      end Target;
      procedure Increase (J : Positive) is
         Held : constant S.Quantity := X.Position_At (Account, J).Shares;
         Reference : constant B.Price := Market.Backtest.Costs.Execution_Price
           (Close (J), Market.Backtest.Buy, Config.Slippage);
         Extra : constant S.Quantity := Size.Cash_Budget
           (Funds.Cash, Reference, Config.Commission, Config.Ceiling - Held);
      begin
         Target (J, Held + Extra);
      end Increase;
   begin
      if not Benchmark or Mode = "retain" then
         Saved.Append (Account);
      end if;
      if Method = Allocation then
         if Mode = "assess" then
            On_Release (Self.State, Batch, Decisions);
         else
            Observe (Self.State, Batch);
         end if;
         if not Benchmark then
            Evidence (Account);
         end if;
         Recommend (Batch, Account, Decisions);
         return;
      elsif Method = Parity then
         On_Release (Self.State, Batch, Decisions);
      else
         Observe (Self.State, Batch);
         if X.Information (Account).Stage = Market.Replay.Evaluation then
            if Method = Worked then
               declare
                  Second : constant X.Position := X.Position_At (Account, 2);
               begin
                  case N is
                     when 2 =>
                        Target (2, Size.Percent_Of_Equity (Funds.Equity, 6_000, Close (2)));
                        Target (1, Size.Fixed_Notional (66 * Money.Scale, Close (1)));
                     when 3 =>
                        if X.Cash_Deferred (Account, 2) and then Second.Unresolved.Present
                          and then Second.Unresolved.Target > Second.Shares
                          and then Second.Shares = 0.0 then
                           Increase (2);
                        end if;
                     when 4 =>
                        if Second.Shares > 0.0 then
                           Target (1, Size.Fixed_Notional (24 * Money.Scale, Close (1)));
                        end if;
                     when 5 =>
                        if Second.Shares > 0.0 and X.Position_At (Account, 1).Realized > 0 then
                           Target (2, 0.0);
                        end if;
                     when 10 => Target (1, 0.0);
                     when others => null;
                  end case;
               end;
            else
               for J in reverse 1 .. X.Instrument_Count (Account) loop
                  if M.Available (Batch, J) then
                     if N mod 4 = 0 then
                        Target (J, 0.0);
                     else
                        Increase (J);
                     end if;
                  end if;
               end loop;
            end if;
         end if;
      end if;
      if not Benchmark then
         Evidence (Account);
      end if;
   end On_Account_Release;

   --  Linux process high-water mark includes snapshot allocation and admission.
   function Peak_KiB return Natural is
      Status : File_Type;
   begin
      Open (Status, In_File, "/proc/self/status");
      loop
         declare
            Row : constant String := Get_Line (Status);
         begin
            if Row'Length >= 6 and then Row (1 .. 6) = "VmHWM:" then
               Close (Status);
               return Natural'Value (Row (8 .. Row'Last - 3));
            end if;
         end;
      end loop;
   end Peak_KiB;

   procedure Benchmarks (Item : X.Result; Input : aliased M.Snapshot) is separate;
   procedure Performance (Item : X.Result) is separate;

   procedure Execute (Input : aliased M.Snapshot) is
      Agent : Observer;
      Sim : Rule renames Agent.State;
      Started : Time;
      Bytes : Natural := 0;
      Hash : GNAT.SHA256.Context := GNAT.SHA256.Initial_Context;
      procedure Write (Chunk : String) is
      begin
         Bytes := Bytes + Chunk'Length;
         GNAT.SHA256.Update (Hash, Chunk);
         if not Benchmark then
            Put (Chunk);
         end if;
      end Write;
      type Positive_List is array (Positive range <>) of Positive;
      Ideal : Duration := 0.0;
   begin
      if Benchmark and not Measuring and not Comparing then
         Started := Clock;
         declare
            Other : Rule;
            Baseline : constant Market.Backtest.Intraday.Result := Market.Backtest.Intraday.Run
              (Input'Access, Other, Ceiling, Market.Backtest.Intraday.Next_Eligible_Minute_Open);
         begin
            Ideal := To_Duration (Clock - Started);
            pragma Assert (Market.Backtest.Intraday.Replay_Digest (Baseline) = M.Digest (Input));
         end;
      end if;
      Started := Clock;
      declare
         Item : constant X.Result :=
           (if Method = Plain then X.Run (Input'Access, Sim, Settings)
            else X.Run_With_Account (Input'Access, Agent, Settings));
         Elapsed : constant Duration := To_Duration (Clock - Started);
         Stats : constant X.Statistics := X.Summary (Item);
         Encoding : Time;
      begin
         if Sim.Calls /= M.Totals (Input).Releases then
            raise Program_Error with "release count mismatch";
         end if;
         pragma Assert (Sim.Starts = 1 and Sim.Finishes = 1);
         for N in 1 .. Sim.Calls loop
            pragma Assert (X.Minute_At (Item, N).Sequence = N);
         end loop;
         if Sim.Calls = 100_000 then
            for N of Positive_List'[65_535, 65_536, 100_000] loop
               pragma Assert (X.Valuation_At (Item, N).Timing.Sequence = N);
               if Stats.Coverage.Present = 0 then
                  pragma Assert (X.Event_At (Item, (N - 1) * X.Instrument_Count (Item) + 1).Sequence = N);
               end if;
            end loop;
         end if;
         if Comparing then
            Benchmarks (Item, Input);
            pragma Assert (Sim.Starts = 1 and Sim.Finishes = 1 and Sim.Calls = M.Totals (Input).Releases);
            if Benchmark then
               return;
            end if;
         end if;
         if Measuring or Analytics then
            Performance (Item);
            if Measuring then
               return;
            end if;
         end if;
         Encoding := Clock;
         X.Write_Trace (Item, Write'Access);
         if Benchmark then
            declare
               Serialization : constant Duration := To_Duration (Clock - Encoding);
            begin
               if Profiling then
                  Put (To_Duration (Construction)'Image & Inline'Image & Plans.Last_Index'Image & " " & GNAT.SHA256.Digest (Digest));
               end if;
               Put_Line (Ideal'Image & Elapsed'Image & Serialization'Image &
                         X.Event_Count (Item)'Image & X.Valuation_Count (Item)'Image &
                         Natural'Image (Stats.Buys + Stats.Sells) & Stats.Cash_Deferrals'Image &
                         Bytes'Image & Peak_KiB'Image & X.Retained_Bytes (Item)'Image & " " & GNAT.SHA256.Digest (Hash));
            end;
         else
            New_Line;
            Put_Line (GNAT.SHA256.Digest (Hash));
            for N in 1 .. Sim.Calls loop
               Put_Line ("M" & Metadata (X.Minute_At (Item, N)));
               for J in 1 .. X.Instrument_Count (Item) loop
                  declare
                     D : constant Market.Backtest.Intraday.Target_Intent := X.Decision_At (Item, N, J);
                     Mark : constant X.Closing_Mark := X.Mark_At (Item, N, J);
                  begin
                     if D.Present then
                        Put_Line ("D" & D.Origin.Sequence'Image & J'Image & D.Target'Image);
                     end if;
                     pragma Assert (Mark.Key = M.Key_At (Input, J));
                     if Mark.Present then
                        Put_Line ("P" & J'Image & Metadata (Mark.Origin) & Mark.Price'Image & " " & Mark.Stale'Image);
                     end if;
                  end;
               end loop;
            end loop;
            for N in 1 .. X.Valuation_Count (Item) loop
               declare
                  V : constant X.Valuation := X.Valuation_At (Item, N);
               begin
                  Put_Line ("V" & V.Timing.Sequence'Image & " " & Money.Image (V.Account.Equity));
               end;
            end loop;
         end if;
      end;
   end Execute;
begin
   Open (File, In_File, Argument (2));
   declare
      Calendar : constant C.Schedule := C.Calendars.Decode (Line, Market.Collection.Max_Sessions, C.Max_Intervals);
      Request : M.Scope;
      Limits : M.Bounds;
      Keys : Market.Replay.Series_List (1 .. Number);
      Rows : array (Keys'Range) of Market.Fixtures.Bar_Vectors.Vector;
      Input : aliased M.Snapshot;
      Started : Time;
      procedure Read
        (Key : K.Series; First, Last : Market.Collection.Timestamp; Limit : Positive;
         Visit : not null access procedure (Actual : K.Series; Item : B.Bar))
      is
         Sent : Natural := 0;
      begin
         for J in Keys'Range loop
            if Keys (J) = Key then
               for Row of Rows (J) loop
                  if B.Timestamp (Row) >= First and then B.Timestamp (Row) <= Last then
                     Visit (Key, Row);
                     Sent := Sent + 1;
                     exit when Sent = Limit;
                  end if;
               end loop;
            end if;
         end loop;
      end Read;
   begin
      Request.First := Line;
      Request.Evaluation_Start := Line;
      Request.Last := Line;
      Request.Lag := Number;
      Request.Availability_Cutoff := Line;
      if Line = "allow-missing" then
         Request.Missing := Market.Replay.Allow_Missing;
      end if;
      Limits.Series := Number;
      Limits.Intervals := Number;
      Limits.Releases := Number;
      Limits.Slots := Number;
      Limits.Observations := Number;
      Limits.Page_Size := Number;
      for I in Keys'Range loop
         Keys (I).Provider := B.Parse_Source (Line);
         Keys (I).Symbol := To_Unbounded_String (Line);
         Keys (I).Feed := B.Parse_Feed (Line);
         Keys (I).Adjustment := B.Parse_Adjustment (Line);
         Keys (I).Timeframe := To_Unbounded_String (Line);
         Keys (I).Currency := To_Unbounded_String (Line);
         Keys (I).Asof := To_Unbounded_String (Line);
         for J in 1 .. Number loop
            Rows (I).Append (B.Parse_CSV_Row (Line));
         end loop;
      end loop;
      Ceiling := S.Quantity'Value (Line);
      Settings.Model := X.Cash_Constrained_Next_Eligible_Minute_Open;
      Settings.Ceiling := Ceiling;
      Settings.Starting_Capital := Money.Parse (Line);
      Settings.Commission.Fixed := Money.Parse (Line);
      Settings.Commission.Rate := Number;
      Settings.Slippage := Number;
      Forward := Number = 1;
      Slow := Number = 1;
      if not Benchmark then
         for N in 1 .. Number loop
            for J in Keys'Range loop
               Script (N, J) := S.Quantity'Value (Line);
            end loop;
         end loop;
      end if;
      if not End_Of_File (File) then
         Method := Policy'Value (Line);
         if Method = Allocation then
            Minute_Portfolio_Probe.Limits.Individual := Number;
            Minute_Portfolio_Probe.Limits.Aggregate := Number;
            Minute_Portfolio_Probe.Limits.Cash_Reserve := Number;
            Minute_Portfolio_Probe.Limits.Ceiling := S.Quantity'Value (Line);
            for N in 1 .. Number loop
               for J in Keys'Range loop
                  Ranks (N, J) := Number;
               end loop;
            end loop;
         end if;
      end if;
      if not End_Of_File (File) then
         declare
            Extra : constant String := Line;
         begin
            Analytics := Extra = "performance";
            if Extra = "compare" then
               Comparing := True;
               Choice := Passive.Kind'Value (Line);
               Size := S.Target_Quantity'Value (Line);
               Allocation_Bps := Number;
            end if;
         end;
      end if;
      Close (File);
      Started := Clock;
      if Mode = "memory" then
         M.Admit (Input, Request, Calendar, Keys, Read'Access, Limits);
      else
         M.SQLite.Capture (Input, Argument (1), Request, Calendar, Keys, Limits);
      end if;
      if Benchmark then
         Put (To_Duration (Clock - Started)'Image);
      else
         Put_Line ("admitted");
         if Mode = "db" then
            Flush;
            Skip_Line;
         end if;
      end if;
      Execute (Input);
   end;
   if not Benchmark then
      for J in 1 .. Saved.Last_Index loop
         Evidence (Saved (J));
         if Method = Allocation then
            Allocation_Evidence (Saved (J), Risks (J), Plans (J));
         end if;
      end loop;
   end if;
end Minute_Portfolio_Probe;
