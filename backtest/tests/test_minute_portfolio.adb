--  SPDX-License-Identifier: Apache-2.0
--  Offline core and mutation assertions. No arguments or storage adapters.
--  See docs/intraday-portfolio.md. Exit zero on success; failures propagate.
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Market.Backtest.Intraday.Portfolios;
with Market.Backtest.Costs;
with Market.Backtest.Money;
with Market.Strategies.Intraday;
with Market.Collection.Intraday;
with Market.Bars;
with Market.Storage;
with Market.Replay.Intraday;

procedure Test_Minute_Portfolio is
   package X renames Market.Backtest.Intraday.Portfolios;
   package Money renames Market.Backtest.Money;
   Settings : constant X.Configuration :=
     (Money.Parse ("1000"), 5.0, (0, 0), 0, X.Cash_Constrained_Next_Eligible_Minute_Open);
   package B renames Market.Bars;
   package S renames Market.Strategies;
   package I renames S.Intraday;
   package M renames Market.Replay.Intraday;
   package C renames Market.Collection.Intraday;
   use type S.Quantity, S.Run_Outcome, X.Disposition, Money.Amount, B.Price, X.Execution_Model;
   Day : constant String := "2024-01-02";
   function Stamp (N : Positive) return Market.Collection.Timestamp is
     (Day & "T14:" & N'Image (2 .. 3) & ":00Z");
   function Key (Name : String) return Market.Storage.Series is
     (B.Synthetic, To_Unbounded_String (Name), B.Synthetic_Feed, B.Raw,
      To_Unbounded_String ("1Min"), To_Unbounded_String ("USD"), To_Unbounded_String (Day));
   procedure Check (OK : Boolean; Label : String) is
   begin
      if not OK then
         raise Program_Error with "check:" & Label;
      end if;
   end Check;
   procedure Read
     (Key : Market.Storage.Series; First, Last : Market.Collection.Timestamp; Limit : Positive;
      Visit : not null access procedure (Actual : Market.Storage.Series; Item : B.Bar)) is
      Sent : Natural := 0;
   begin
      for N in 30 .. 41 loop
         if Stamp (N) >= First and then Stamp (N) <= Last and then N not in 30 | 36 | 37 then
            Visit (Key, B.Create (To_String (Key.Symbol), Stamp (N), B.Price (N), 80.0, 1.0,
                                  79.0, 0.0, B.Synthetic, B.Synthetic_Feed, Key.Adjustment));
            Sent := Sent + 1;
            exit when Sent = Limit;
         end if;
      end loop;
   end Read;
   procedure Admit (Input : in out M.Snapshot; Keys : Market.Replay.Series_List;
                    Policy : Market.Replay.Missing_Policy := Market.Replay.Allow_Missing) is
      Spans : C.Interval_Lists.Vector;
   begin
      Spans.Append (C.Interval'(Day, Stamp (30), Stamp (36)));
      Spans.Append (C.Interval'(Day, Stamp (36), Stamp (42)));
      M.Admit (Input, (Stamp (30), Stamp (31), Stamp (41), 60, Stamp (43), Policy),
               C.Create ("core", "UTC", Day, Day, Spans), Keys, Read'Access);
   end Admit;

   Original, Cleanup : exception;
   type Mode is (Normal, Bad_Start, Bad_Callback, Both, Late, Bad_Finish, Warm, Missing, Bad_Slot,
                 Wrong_Key, Negative, Excess, Duplicate, Caught);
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
      if Self.Action = Bad_Start then
         raise Original;
      end if;
   end Start;
   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome) is
   begin
      Self.Finishes := Self.Finishes + 1;
      Self.Outcome := Outcome;
      if Self.Action in Both | Late | Bad_Finish then
         raise Cleanup;
      end if;
   end Finish;
   overriding procedure On_Release (Self : in out Rule; Batch : M.Batch; Decisions : in out I.Decision_Set) is
      N : constant Positive := M.Information (Batch).Sequence;
      procedure Add (J : Positive; Q : S.Quantity) is
      begin
         I.Set_Target (Decisions, J, M.Key_At (Batch, J), Q);
      end Add;
   begin
      Self.Calls := Self.Calls + 1;
      if N = 1 and Self.Action = Warm then
         Add (1, 0.0);
      elsif N = 7 and Self.Action = Missing then
         Add (1, 0.0);
      elsif N = 2 then
         case Self.Action is
            when Bad_Callback | Both => raise Original;
            when Bad_Slot => I.Set_Target (Decisions, 0, Key ("A"), 1.0);
            when Wrong_Key => I.Set_Target (Decisions, 1, Key ("B"), 1.0);
            when Negative => Add (1, -0.00000001);
            when Excess => Add (1, 5.00000001);
            when Duplicate => Add (1, 1.0); Add (1, 1.0);
            when Caught =>
               begin
                  Add (1, -1.0);
               exception
                  when S.Invalid_Decision => null;
               end;
            when others => Add (2, 3.0); Add (1, 1.00000001);
         end case;
      elsif N = 3 then
         Add (1, 2.0);
      elsif N = 4 then
         Add (2, 3.0);
         Add (1, 0.0);
      elsif N = 12 and then Self.Action = Late then
         raise Original;
      elsif N = 12 then
         Add (2, 0.0);
      end if;
   end On_Release;

   procedure Reject (Keys : Market.Replay.Series_List; Config : X.Configuration := Settings) is
      Input : aliased M.Snapshot;
      Self : Rule;
   begin
      if Keys'Length > 0 then
         Admit (Input, Keys);
      end if;
      declare
         Item : constant X.Result := X.Run (Input'Access, Self, Config);
      begin
         raise Program_Error with X.Replay_Digest (Item);
      end;
   exception
      when Market.Backtest.Costs.Invalid_Commission => Check (Self.Starts = 0, "commission");
      when Market.Replay.Not_Admitted => Check (Keys'Length = 0 and Self.Starts = 0, "unadmitted");
      when Market.Backtest.Invalid_Configuration => Check (Keys'Length > 0 and Self.Starts = 0, "admission");
   end Reject;

   Input : aliased M.Snapshot;
   procedure Failure (Action : Mode) is
      Self : Rule;
   begin
      Self.Action := Action;
      begin
         declare
            Item : constant X.Result := X.Run (Input'Access, Self, Settings);
         begin
            raise Program_Error with X.Replay_Digest (Item);
         end;
      exception
         when S.Invalid_Decision => Check (Action >= Warm, "invalid");
         when Original => Check (Action in Bad_Start .. Late, "original");
         when Cleanup => Check (Action = Bad_Finish, "cleanup");
      end;
      Check (Self.Starts = 1 and Self.Finishes = 1 and Self.Outcome =
             (if Action = Bad_Finish then S.Completed else S.Failed), "lifecycle");
      Check (Self.Calls = (case Action is when Bad_Start => 0, when Warm => 1, when Missing => 7,
                            when Late | Bad_Finish => 12, when others => 2), "stop");
   end Failure;

   function Detached return X.Result is
      Local : aliased M.Snapshot;
      Self : Rule;
   begin
      Admit (Local, [Key ("B"), Key ("A")]);
      return X.Run (Local'Access, Self, Settings);
   end Detached;

   function Trace (Item : X.Result) return Unbounded_String is
      Bytes : Unbounded_String;
      procedure Write (Chunk : String) is
      begin
         Append (Bytes, Chunk);
      end Write;
   begin
      X.Write_Trace (Item, Write'Access);
      return Bytes;
   end Trace;
   procedure Verify (Item : X.Result) is
      function E (Index : Positive) return X.Opening_Event is (X.Event_At (Item, Index));
      Calls : Natural := 0;
      procedure Fail (Bytes : String) is
      begin
         Calls := Calls + 1;
         if Calls = 3 then
            raise Original;
         end if;
      end Fail;
      Bytes : constant Unbounded_String := Trace (Item);
   begin
      Check (X.Settings_Of (Item).Model = Settings.Model and X.Replay_Digest (Item) = M.Digest (Input), "model");
      Check (X.Release_Count (Item, Market.Replay.Warm_Up) = 1 and X.Instrument_Count (Item) = 2, "geometry");
      Check (E (1).Outcome = X.Missing_Opening and not E (1).Pending.Present, "warm");
      Check (E (3).Sequence = 5 and X.Minute_At (Item, 5).Label = Stamp (34), "strict");
      Check (E (3).Slot = 1 and E (4).Slot = 2, "order");
      Check (E (3).Open_Price = 34.0, "price");
      Check (E (3).After = 1.00000001 and then E (5).After = 2.0, "replacement");
      Check (E (3).Quantity = 1.00000001 and E (5).Quantity = 0.99999999, "quantity");
      Check (E (3).Pending.Origin.Label = Stamp (31) and E (3).Pending.Origin.Available_At = Stamp (33), "origin");
      Check (E (6).Outcome = X.Missing_Opening, "missing");
      Check (E (6).Pending.Present and then E (6).Pending.Target = 0.0, "zero");
      Check (E (8).Outcome = X.Missing_Opening, "second-gap");
      Check (E (8).Pending.Present and then E (8).Pending.Origin.Sequence = 4, "carry");
      Check (X.Event_Count (Item) = 10, "redundant");
      Check (E (10).Before = 2.0 and E (10).After = 0.0, "boundary");
      Check (not X.Decision_At (Item, 5, 1).Present, "omission");
      Check (X.Position_At (Item, 2).Shares = 3.0, "eof");
      Check (X.Position_At (Item, 1).Desired.Present and not X.Position_At (Item, 1).Unresolved.Present, "flat");
      Check (Index (Bytes, "11:34.00000000") > 0, "wire-price");
      Check (X.Valuation_Count (Item) = 11 and X.Mark_At (Item, 7, 2).Stale, "stale");
      Check (not X.Mark_At (Item, 1, 1).Present, "absent");
      Check (X.Summary (Item).Final.Cash = X.Initial_Balances (Item).Cash +
             X.Summary (Item).Final.Sell_Notional - X.Summary (Item).Final.Buy_Notional, "cash");
      Check (Index (Bytes, "7:opening1:4") < Index (Bytes, "7:release1:2"), "tie");
      begin
         X.Write_Trace (Item, Fail'Access);
         raise Program_Error;
      exception
         when Original => Check (Calls = 3 and Trace (Item) = Bytes, "sink");
      end;
      for J in 1 .. 5 loop
         begin
            case J is
               when 1 => Calls := X.Minute_At (Item, 13).Sequence;
               when 2 => Calls := E (11).Slot;
               when 3 => Calls := X.Position_At (Item, 3).Desired.Origin.Sequence;
               when 4 => Calls := X.Decision_At (Item, 13, 1).Origin.Sequence;
               when others => Calls := X.Decision_At (Item, 2, 3).Origin.Sequence;
            end case;
            raise Program_Error;
         exception
            when Constraint_Error => null;
         end;
      end loop;
   end Verify;
   --  Compare actual engines with separate strategies. Sort implicitly by
   --  matching the unique minute/slot pair rather than journal ordinal.
   procedure Parity (Financial : X.Result) is
      package Ideal renames Market.Backtest.Intraday;
      use type Market.Backtest.Opening_Disposition, Market.Backtest.Side;
      Other : Rule;
      Plain : constant Ideal.Result := Ideal.Run
        (Input'Access, Other, Settings.Ceiling, Ideal.Next_Eligible_Minute_Open);
   begin
      Check (Ideal.Event_Count (Plain) = X.Event_Count (Financial), "parity-count");
      for J in 1 .. X.Event_Count (Financial) loop
         declare
            E : constant X.Opening_Event := X.Event_At (Financial, J);
            function Matches (F : Ideal.Opening_Event) return Boolean is
              (F.Minute_Sequence = E.Sequence and then F.Slot = E.Slot and then
                 (if F.Disposition = Market.Backtest.Missing_Opening then E.Outcome = X.Missing_Opening
                  else E.Outcome = X.Filled and then E.After = F.After and then E.Before = F.Before
                    and then E.Execution_Price = F.Price and then E.Quantity = F.Quantity
                    and then E.Direction = F.Direction and then E.Pending.Origin.Sequence = F.Origin.Sequence));
         begin
            Check ((for some K in 1 .. Ideal.Event_Count (Plain) => Matches (Ideal.Event_At (Plain, K))), "parity");
         end;
      end loop;
   end Parity;
   A : Market.Storage.Series := Key ("A");
begin
   Reject ([]);
   Reject ([A], (Settings with delta Starting_Capital => 0));
   Reject ([A], (Settings with delta Starting_Capital => Money.Amount'Last));
   Reject ([A], (Settings with delta Commission => (-1, 0)));
   Reject ([A], (Settings with delta Commission => (Market.Backtest.Costs.Max_Fixed + 1, 0)));
   A.Currency := To_Unbounded_String ("CAD");
   Reject ([A]);
   A := Key ("A");
   A.Adjustment := B.Split;
   Reject ([A]);
   A := Key ("A");
   A.Asof := To_Unbounded_String ("2024-01-01");
   Reject ([A, Key ("A")]);
   begin
      Admit (Input, [A], Market.Replay.Require_Complete);
      raise Program_Error;
   exception
      when Market.Replay.Incomplete_Coverage => null;
   end;
   Admit (Input, [Key ("A"), Key ("B")]);
   for Action in Bad_Start .. Caught loop
      Failure (Action);
   end loop;
   declare
      Saved : constant X.Result := Detached;
   begin
      Verify (Saved);
      Parity (Saved);
      declare
         task type Worker is
            entry Join (OK : out Boolean);
         end Worker;
         task body Worker is
            Self : Rule;
            Same : Boolean := False;
         begin
            begin
               Same := Trace (X.Run (Input'Access, Self, Settings)) = Trace (Saved);
            exception
               when others => Same := False;
            end;
            accept Join (OK : out Boolean) do
               OK := Same;
            end Join;
         end Worker;
         Workers : array (1 .. 4) of Worker;
         OK, All_OK : Boolean := True;
      begin
         for W of Workers loop
            W.Join (OK);
            All_OK := All_OK and OK;
         end loop;
         Check (All_OK, "concurrent");
      end;
   end;
   Ada.Text_IO.Put_Line ("minute portfolio: chronology, lifecycle, ownership and concurrency passed");
end Test_Minute_Portfolio;
