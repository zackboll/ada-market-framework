--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Unchecked_Deallocation;
with Market.Strategies.Intraday.Runner;

package body Market.Backtest.Intraday.Portfolios is
   package M renames Replay.Intraday;
   package S renames Strategies.Intraday;
   package R renames S.Runner;
   use type Bars.Price_Adjustment, Bars.Price, Strategies.Quantity, Storage.Series, Replay.Phase, Money.Amount;

   --  Omission is off the long-only grid. Mark provenance indexes the same
   --  timeline as intention origins; no timestamps or strings per slot.
   Absent : constant Strategies.Quantity := -1.0;
   type Cell is record
      Target : Strategies.Quantity := Absent;
      Close : Bars.Price := 0.0;
      Origin : Natural := 0;
   end record;
   type Grid is array (Positive range <>, Positive range <>) of Cell;
   type Step is record
      Timing : Minute_Timing;
      Through : Positive;
      Account : Balances;
      Held, Flat : Natural := 0;
   end record;
   type Timeline is array (Positive range <>) of Step;
   type Row is record
      Sequence, Slot : Positive;
      Origin : Natural;
      Outcome : Disposition;
      Before, After : Strategies.Target_Quantity;
      Open, Price : Bars.Price;
      Notional, Fee, Slip, Cash_Before, Cash_After, Basis_Before, Basis_After, Released, Gain : Money.Amount;
   end record;
   type Journal is array (Positive range <>) of Row;
   type Result_Data (Keys, Minutes, Capacity : Positive) is record
      Digest : String (1 .. 64);
      Settings : Configuration;
      Stats : Statistics;
      Warm, Last : Natural := 0;
      Holdings : Positions (1 .. Keys);
      Times : Timeline (1 .. Minutes);
      Cells : Grid (1 .. Minutes, 1 .. Keys);
      Log : Journal (1 .. Capacity);
   end record;

   procedure Free is new Ada.Unchecked_Deallocation (Result_Data, Result_Pointer);
   overriding procedure Finalize (Item : in out Result) is
   begin
      Free (Item.Data);
   end Finalize;

   procedure Check_Configuration (Input : M.Snapshot; Settings : Configuration) is
      Width : constant Positive := M.Series_Count (Input);
      Total : constant M.Coverage := M.Totals (Input);
      Keys : Replay.Series_List (1 .. Width);
   begin
      if Settings.Model /= Cash_Constrained_Next_Eligible_Minute_Open
        or else Settings.Starting_Capital not in 1 .. Backtest.Portfolios.Max_Starting_Capital
        or else Width > Replay.Max_Series or else Total.Releases > M.Max_Releases
        or else Total.Releases > M.Max_Slots / Width or else Total.Expected /= Total.Releases * Width
      then
         raise Invalid_Configuration with "minute_portfolio_limits";
      end if;
      Costs.Validate (Settings.Commission);
      --  Admission has already validated complete keys and canonical order.
      for Slot in Keys'Range loop
         Keys (Slot) := M.Key_At (Input, Slot);
         if Keys (Slot).Adjustment /= Bars.Raw or else Keys (Slot).Currency /= "USD"
           or else Keys (Slot).Timeframe /= "1Min"
           or else (for some J in 1 .. Slot - 1 => Keys (J).Symbol = Keys (Slot).Symbol)
         then
            raise Invalid_Configuration with "requires_unique_raw_usd_minute_symbols";
         end if;
      end loop;
   end Check_Configuration;

   function Initial (Capital : Money.Amount) return Balances is
     (Cash => Capital, Equity => Capital, others => <>);

   --  Evaluate affordability only after validating the adverse price, even
   --  for a zero-tick rounded notional. Deferred proposals never touch P or A.
   procedure Settle (E : in out Row; P : in out Position; Settings : Configuration; Stats : in out Statistics) is
      A : Balances renames Stats.Final;
      Target : constant Strategies.Target_Quantity := P.Desired.Target;
      Direction : constant Side := (if Target > P.Shares then Buy else Sell);
      Quantity : constant Strategies.Target_Quantity := abs (Target - P.Shares);
      Flow : Money.Amount;
   begin
      E.Price := Costs.Execution_Price (E.Open, Direction, Settings.Slippage);
      E.Notional := Money.Notional (E.Price, Quantity);
      E.Fee := Costs.Fee (Settings.Commission, E.Notional);
      E.Slip := abs (E.Notional - Money.Notional (E.Open, Quantity));
      Flow := (if Direction = Buy then -E.Notional else E.Notional) - E.Fee;
      if Flow < -A.Cash then
         E.Outcome := Insufficient_Cash;
         Stats.Cash_Deferrals := Stats.Cash_Deferrals + 1;
         return;
      end if;
      E.Outcome := Filled;
      A.Cash := A.Cash + Flow;
      A.Commissions := A.Commissions + E.Fee;
      A.Slippage := A.Slippage + E.Slip;
      if Direction = Buy then
         P.Basis := P.Basis + E.Notional + E.Fee;
         A.Buy_Notional := A.Buy_Notional + E.Notional;
         Stats.Buys := Stats.Buys + 1;
      else
         E.Released := Money.Released_Basis (P.Basis, Quantity, P.Shares);
         E.Gain := Flow - E.Released;
         P.Basis := P.Basis - E.Released;
         P.Realized := P.Realized + E.Gain;
         A.Sell_Notional := A.Sell_Notional + E.Notional;
         Stats.Sells := Stats.Sells + 1;
      end if;
      P.Shares := Target;
      P.Unresolved := (Present => False);
      E.After := P.Shares;
      E.Cash_After := A.Cash;
      E.Basis_After := P.Basis;
   end Settle;

   procedure Reconcile (Data : in out Result_Data; Batch : M.Batch; Deferred : in out Deferral_Flags) is
      Info : constant Minute_Timing := M.Information (Batch);
      Stats : Statistics renames Data.Stats;
      type Pass_Kind is (Gap, Sale, Purchase);
      procedure Record_Event (Slot : Positive; Pass : Pass_Kind) is
         P : Position renames Data.Holdings (Slot);
         Pending : Pending_Target renames P.Unresolved;
         Cash : constant Money.Amount := Stats.Final.Cash;
         E : Row renames Data.Log (Data.Last + 1);
      begin
         if Pending.Present and then Pending.Origin.Available_At >= Info.Label then
            raise Execution_Failure with "noncausal_target";
         end if;
         Data.Last := Data.Last + 1;
         E := (Info.Sequence, Slot, (if Pending.Present then Pending.Origin.Sequence else 0),
               Missing_Opening, P.Shares, P.Shares, 0.0, 0.0, 0, 0, 0, Cash, Cash, P.Basis, P.Basis, 0, 0);
         if Pass = Gap then
            Stats.Missing_Openings := Stats.Missing_Openings + 1;
         else
            E.Open := Bars.Open_Price (M.Observation (Batch, Slot));
            Settle (E, P, Data.Settings, Stats);
            --  Only an actual attempt can set this flag. A fill ends the
            --  outstanding intent; a gap above leaves prior refusals intact.
            Deferred (Slot) := E.Outcome = Insufficient_Cash;
         end if;
      end Record_Event;
   begin
      --  Classify against actual shares, never a previously requested size.
      --  A sale can fund a lower-numbered slot at this same instant.
      for Pass in Pass_Kind loop
         for Slot in Data.Holdings'Range loop
            declare
               P : Position renames Data.Holdings (Slot);
            begin
               if not M.Available (Batch, Slot) then
                  if Pass = Gap then
                     Record_Event (Slot, Gap);
                  end if;
               elsif Pass /= Gap and then P.Unresolved.Present and then
                 (Pass = Sale) = (P.Desired.Target < P.Shares)
               then
                  Record_Event (Slot, Pass);
               end if;
            end;
         end loop;
      end loop;
   end Reconcile;

   --  Only the completed cursor is visible here. In particular, the latest
   --  opening processed by Reconcile need not have released its close yet.
   procedure Value_Release (Data : in out Result_Data; Batch : M.Batch) is
      Info : constant Minute_Timing := M.Information (Batch);
      N : constant Positive := Info.Sequence;
      Point : Step renames Data.Times (N);
      Stats : Statistics renames Data.Stats;
      A : Balances renames Stats.Final;
      Capital : constant Money.Amount := Data.Settings.Starting_Capital;
   begin
      A.Basis := 0;
      A.Market_Value := 0;
      A.Realized := 0;
      for Slot in Data.Holdings'Range loop
         declare
            C : Cell renames Data.Cells (N, Slot);
            P : Position renames Data.Holdings (Slot);
         begin
            if M.Available (Batch, Slot) then
               C.Origin := N;
               C.Close := Bars.Close_Price (M.Observation (Batch, Slot));
            elsif N > 1 then
               C.Origin := Data.Cells (N - 1, Slot).Origin;
               C.Close := Data.Cells (N - 1, Slot).Close;
            end if;
            if Info.Stage = Replay.Evaluation then
               if (P.Shares = 0.0 and then P.Basis /= 0) or else
                 (P.Shares > 0.0 and then (C.Origin = 0 or else C.Close <= 0.0))
               then
                  raise Execution_Failure with "invalid_position";
               end if;
               if C.Origin in 1 .. N - 1 then
                  if P.Shares > 0.0 then
                     Point.Held := Point.Held + 1;
                  else
                     Point.Flat := Point.Flat + 1;
                  end if;
               end if;
               P.Market_Value := Money.Notional (C.Close, P.Shares);
               P.Unrealized := P.Market_Value - P.Basis;
               A.Market_Value := A.Market_Value + P.Market_Value;
               A.Basis := A.Basis + P.Basis;
               A.Realized := A.Realized + P.Realized;
            end if;
         end;
      end loop;
      if Info.Stage = Replay.Warm_Up then
         Data.Warm := Data.Warm + 1;
         return;
      end if;
      A.Unrealized := A.Market_Value - A.Basis;
      A.Equity := A.Cash + A.Market_Value;
      if A.Cash < 0 or else A.Equity /= Capital + A.Realized + A.Unrealized
        or else A.Cash /= Capital + A.Sell_Notional - A.Buy_Notional - A.Commissions
      then
         raise Execution_Failure with "unbalanced_ledger";
      end if;
      Point.Account := A;
      Stats.Stale_Held := Stats.Stale_Held + Point.Held;
      Stats.Stale_Flat := Stats.Stale_Flat + Point.Flat;
   end Value_Release;

   function Information (Snapshot : Account_Snapshot) return Minute_Timing is (Snapshot.Info);
   function Settings_Of (Snapshot : Account_Snapshot) return Configuration is (Snapshot.Config);
   function Starting_Capital (Snapshot : Account_Snapshot) return Money.Amount is
     (Snapshot.Config.Starting_Capital);
   function Target_Ceiling (Snapshot : Account_Snapshot) return Strategies.Target_Quantity is
     (Snapshot.Config.Ceiling);
   function Balances_Of (Snapshot : Account_Snapshot) return Balances is (Snapshot.Ledger);
   function Instrument_Count (Snapshot : Account_Snapshot) return Positive is (Snapshot.Keys);
   function Position_At (Snapshot : Account_Snapshot; Slot : Positive) return Position is
     (Snapshot.Holdings (Slot));
   function Cash_Deferred (Snapshot : Account_Snapshot; Slot : Positive) return Boolean is
     (Snapshot.Deferred (Slot));

   function Mark_At (Snapshot : Account_Snapshot; Slot : Positive) return Closing_Mark is
      View : Mark_View renames Snapshot.Marks (Slot);
      Key : Storage.Series renames Snapshot.Holdings (Slot).Key;
   begin
      return (if View.Price = 0.0 then (False, Key)
              else (True, Key, View.Price, View.Origin, View.Origin.Sequence /= Snapshot.Info.Sequence));
   end Mark_At;

   overriding procedure On_Release
     (Self : in out Account_Strategy; Batch : M.Batch; Decisions : in out S.Decision_Set) is
   begin
      raise Account_Feedback_Required with "portfolio_account_feedback_required";
   end On_Release;

   --  Only the account branch enters this scope. Copy one row, expanding
   --  provenance while the result is live; no opening cursor or result alias
   --  crosses the callback boundary, even in a caller-retained value.
   procedure Dispatch
     (Self : in out Account_Strategy'Class; Batch : M.Batch; Decisions : in out S.Decision_Set;
      Deferred : Deferral_Flags; Data : Result_Data)
   is
      Info : constant Minute_Timing := M.Information (Batch);
      Account : Account_Snapshot (Data.Keys);
   begin
      Account.Info := Info;
      Account.Config := Data.Settings;
      Account.Ledger := Data.Stats.Final;
      Account.Holdings := Data.Holdings;
      Account.Deferred := Deferred;
      for Slot in Account.Marks'Range loop
         declare
            C : Cell renames Data.Cells (Info.Sequence, Slot);
         begin
            Account.Marks (Slot) :=
              (C.Close, (if C.Origin = 0 then Info else Data.Times (C.Origin).Timing));
         end;
      end loop;
      On_Account_Release (Self, Batch, Account, Decisions);
   end Dispatch;

   function Execute
     (Input : not null access constant M.Snapshot;
      Self : in out S.Strategy'Class; Settings : Configuration;
      Notify : access procedure (Batch : M.Batch; Decisions : in out S.Decision_Set;
                                 Deferred : Deferral_Flags; Data : Result_Data))
      return Result
   is
      Width : constant Positive := M.Series_Count (Input.all);
      Total : constant M.Coverage := M.Totals (Input.all);
      Minutes : constant Positive := Total.Releases;
   begin
      Check_Configuration (Input.all, Settings);
      return Item : Result do
         --  One allocation owned by the extended return, also on exceptions.
         Item.Data := new Result_Data (Width, Minutes, Total.Expected);
         declare
            Data : Result_Data renames Item.Data.all;
            Stats : Statistics renames Data.Stats;
            Releases : M.Session := M.Initialize (Input);
            Openings : M.Session := M.Initialize (Input);
            Next : M.Batch;
            Opened, Released : Natural := 0;
            --  Run-local only: never retain another column in the journal.
            Deferred : Deferral_Flags (1 .. Width) := [others => False];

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
               --  Ties precede publication; replay already included lag.
               while Opened < Minutes and then M.Information (Next).Label <= Info.Available_At loop
                  Reconcile (Data, Next, Deferred);
                  Opened := Opened + 1;
                  if Opened < Minutes then
                     M.Advance (Openings, Next);
                  end if;
               end loop;
               Released := Released + 1;
               if Released /= Info.Sequence or else Opened < Released then
                  raise Execution_Failure with "inconsistent_minute_clock";
               end if;
               Data.Times (Released).Timing := Info;
               Data.Times (Released).Through := Opened;
               Value_Release (Data, Batch);
               if Notify /= null then
                  Notify (Batch, Decisions, Deferred, Data);
               else
                  S.On_Release (Self, Batch, Decisions);
               end if;
            end On_Release;

            procedure Accept_Batch (Batch : R.Decision_Batch) is
               Info : constant Minute_Timing := R.Information (Batch);
               Origin : constant Decision_Origin := (Info.Sequence, Info.Label, Info.Available_At);
               Slot : Positive := 1;
            begin
               if Info.Sequence /= Released or else Info.Stage /= Replay.Evaluation then
                  raise Execution_Failure with "unexpected_minute_publication";
               end if;
               --  The runner emits canonical, validated proposals. Only these
               --  replace desired provenance, including repetitions and zero.
               for Index in 1 .. R.Intention_Count (Batch) loop
                  declare
                     Intent : constant R.Intention := R.Intention_At (Batch, Index);
                  begin
                     while Slot <= Width and then Data.Holdings (Slot).Key /= Intent.Key loop
                        Slot := Slot + 1;
                     end loop;
                     if Slot > Width or else Intent.Target > Data.Settings.Ceiling then
                        raise Execution_Failure with "unexpected_minute_target";
                     end if;
                     Data.Cells (Released, Slot).Target := Intent.Target;
                     Stats.Intentions := Stats.Intentions + 1;
                     declare
                        P : Position renames Data.Holdings (Slot);
                     begin
                        --  Acceptance starts a new origin, even for an
                        --  identical quantity. Omitted slots never enter here.
                        Deferred (Slot) := False;
                        P.Desired := (True, Origin, Intent.Target);
                        P.Unresolved := (if Intent.Target /= P.Shares then P.Desired else (Present => False));
                     end;
                     Slot := Slot + 1;
                  end;
               end loop;
               --  Even an empty final evaluation publishes. Keep all EOF
               --  checks inside the runner's failed-Finish boundary.
               if Released = Minutes then
                  if Opened /= Minutes or else Stats.Missing_Openings /= Total.Missing or else
                    Stats.Buys + Stats.Sells + Stats.Cash_Deferrals + Stats.Missing_Openings /= Data.Last
                  then
                     raise Execution_Failure with "incomplete_minute_ledger";
                  end if;
                  for P of Data.Holdings loop
                     if P.Unresolved.Present then
                        Stats.Unresolved := Stats.Unresolved + 1;
                     end if;
                  end loop;
                  Stats.Net_Profit := Stats.Final.Equity - Data.Settings.Starting_Capital;
               end if;
            end Accept_Batch;
            Driver : Bridge;
         begin
            --  Settings may be a component of Self. From here on, use only
            --  the admitted copy, even in callbacks nested above this point.
            Data.Settings := Settings;
            Data.Digest := M.Digest (Input.all);
            Stats.Coverage := Total;
            Stats.Final := Initial (Data.Settings.Starting_Capital);
            for Slot in Data.Holdings'Range loop
               Data.Holdings (Slot) := (M.Key_At (Input.all, Slot), 0.0, 0, 0, 0, 0,
                                        (Present => False), (Present => False));
            end loop;
            R.Run (Driver, Releases, Data.Settings.Ceiling, Accept_Batch'Access);
         end;
      end return;
   end Execute;

   function Run
     (Input : not null access constant M.Snapshot;
      Self : in out Strategies.Intraday.Strategy'Class; Settings : Configuration) return Result is
     (Execute (Input, Self, Settings, Notify => null));

   function Run_With_Account
     (Input : not null access constant M.Snapshot;
      Self : in out Account_Strategy'Class; Settings : Configuration) return Result is
      --  Capture the original account view instead of downcasting the
      --  minute interface (which can be a secondary dispatch table).
      procedure Notify (Batch : M.Batch; Decisions : in out S.Decision_Set;
                        Deferred : Deferral_Flags; Data : Result_Data) is
      begin
         Dispatch (Self, Batch, Decisions, Deferred, Data);
      end Notify;
   begin
      return Execute (Input, Self, Settings, Notify'Access);
   end Run_With_Account;

   function Replay_Digest (Item : Result) return String is (Item.Data.Digest);
   function Settings_Of (Item : Result) return Configuration is (Item.Data.Settings);
   function Initial_Balances (Item : Result) return Balances is (Initial (Item.Data.Settings.Starting_Capital));
   function Instrument_Count (Item : Result) return Positive is (Item.Data.Keys);
   function Release_Count (Item : Result; Stage : Replay.Phase) return Natural is
     (if Stage = Replay.Warm_Up then Item.Data.Warm else Valuation_Count (Item));
   function Minute_At (Item : Result; Sequence : Positive) return Minute_Timing is (Item.Data.Times (Sequence).Timing);
   function Position_At (Item : Result; Slot : Positive) return Position is (Item.Data.Holdings (Slot));
   function Event_Count (Item : Result) return Natural is (Item.Data.Last);
   function Valuation_Count (Item : Result) return Natural is (Item.Data.Minutes - Item.Data.Warm);
   function Summary (Item : Result) return Statistics is (Item.Data.Stats);
   function Retained_Bytes (Item : Result) return Long_Long_Integer is (Item.Data.all'Size / 8);

   function Decision_At (Item : Result; Sequence, Slot : Positive) return Target_Intent is
      Value : constant Strategies.Quantity := Item.Data.Cells (Sequence, Slot).Target;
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
         E : Row renames Item.Data.Log (Index);
         Pending : constant Pending_Target :=
           (if E.Origin = 0 then (Present => False) else Decision_At (Item, E.Origin, E.Slot));
         Delta_Shares : constant Strategies.Quantity :=
           (if E.Outcome = Missing_Opening then 0.0 else Pending.Target - E.Before);
      begin
         return (E.Sequence, E.Slot, E.Outcome, Pending, (if Delta_Shares < 0.0 then Sell else Buy),
                 abs Delta_Shares, E.Before, E.After, E.Open, E.Price, E.Notional, E.Fee, E.Slip,
                 E.Cash_Before, E.Cash_After, E.Basis_Before, E.Basis_After, E.Released, E.Gain);
      end;
   end Event_At;

   function Mark_At (Item : Result; Sequence, Slot : Positive) return Closing_Mark is
      C : Cell renames Item.Data.Cells (Sequence, Slot);
      Key : Storage.Series renames Item.Data.Holdings (Slot).Key;
   begin
      return (if C.Origin = 0 then (False, Key)
              else (True, Key, C.Close, Minute_At (Item, C.Origin), C.Origin /= Sequence));
   end Mark_At;

   function Valuation_At (Item : Result; Point : Positive) return Valuation is
      V : Step renames Item.Data.Times (Item.Data.Warm + Point);
   begin
      return (V.Timing, V.Account, V.Held, V.Flat);
   end Valuation_At;

   procedure Write_Trace (Item : Result; Write : not null access procedure (Bytes : String)) is
      Data : Result_Data renames Item.Data.all;
      Config : Configuration renames Data.Settings;
      Stats : Statistics renames Data.Stats;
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
      procedure Amount (Value : Money.Amount) is
      begin
         Field (Money.Image (Value));
      end Amount;
      procedure Shares (Value : Strategies.Target_Quantity) is
      begin
         Field (Trim (Value'Image));
      end Shares;
      procedure Intent (Value : Target_Intent) is
      begin
         if Value.Present then
            Number (Value.Origin.Sequence);
            Shares (Value.Target);
         else
            Number (0);
         end if;
      end Intent;
      procedure Account (A : Balances) is
      begin
         Amount (A.Cash);
         Amount (A.Basis);
         Amount (A.Realized);
         Amount (A.Unrealized);
         Amount (A.Market_Value);
         Amount (A.Equity);
         Amount (A.Commissions);
         Amount (A.Slippage);
         Amount (A.Buy_Notional);
         Amount (A.Sell_Notional);
      end Account;
      procedure Emit (E : Opening_Event) is
      begin
         Field (E.Outcome'Image);
         Number (E.Slot);
         Intent (E.Pending);
         if E.Outcome /= Missing_Opening then
            Field (E.Direction'Image);
            Shares (E.Quantity);
            Field (Trim (E.Open_Price'Image));
            Field (Trim (E.Execution_Price'Image));
            Amount (E.Notional);
            Amount (E.Commission);
            Amount (E.Slippage);
            Amount (if E.Outcome = Filled then E.Commission else 0);
            Amount (if E.Outcome = Filled then E.Slippage else 0);
         end if;
         Shares (E.Before);
         Shares (E.After);
         Amount (E.Cash_Before);
         Amount (E.Cash_After);
         Amount (E.Basis_Before);
         Amount (E.Basis_After);
         Amount (E.Released_Basis);
         Amount (E.Realized);
      end Emit;
   begin
      Field ("market-portfolio-minute-v1");
      Field (Data.Digest);
      Field (Config.Model'Image);
      Field ("weighted-average-usd-v1");
      Amount (Config.Starting_Capital);
      Shares (Config.Ceiling);
      Amount (Config.Commission.Fixed);
      Number (Config.Commission.Rate);
      Number (Config.Slippage);
      Number (Data.Keys);
      for P of Data.Holdings loop
         Field (Bars.Image (P.Key.Provider));
         Field (To_String (P.Key.Symbol));
         Field (Bars.Image (P.Key.Feed));
         Field (Bars.Image (P.Key.Adjustment));
         Field (To_String (P.Key.Timeframe));
         Field (To_String (P.Key.Currency));
         Field (To_String (P.Key.Asof));
      end loop;
      Number (Data.Minutes);
      --  Serialize actual merge boundaries; never infer the clock again.
      for V of Data.Times loop
         while Opening <= V.Through loop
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
         Number (V.Timing.Sequence);
         Field (V.Timing.Available_At);
         Field (V.Timing.Stage'Image);
         for Slot in Data.Holdings'Range loop
            declare
               C : Cell renames Data.Cells (V.Timing.Sequence, Slot);
            begin
               Number (C.Origin);
               if C.Origin /= 0 then
                  Field (Trim (C.Close'Image));
                  Field (if C.Origin = V.Timing.Sequence then "fresh" else "stale");
               end if;
            end;
         end loop;
         if V.Timing.Stage = Replay.Evaluation then
            Account (V.Account);
            Number (V.Held);
            Number (V.Flat);
            for Slot in Data.Holdings'Range loop
               declare
                  Target : constant Strategies.Quantity := Data.Cells (V.Timing.Sequence, Slot).Target;
               begin
                  Field (if Target = Absent then "" else Trim (Target'Image));
               end;
            end loop;
         end if;
      end loop;
      Field ("final");
      for P of Data.Holdings loop
         Shares (P.Shares);
         Amount (P.Basis);
         Amount (P.Realized);
         Amount (P.Market_Value);
         Amount (P.Unrealized);
         Intent (P.Desired);
         Intent (P.Unresolved);
      end loop;
      Number (Data.Warm);
      Number (Valuation_Count (Item));
      Number (Stats.Coverage.Expected);
      Number (Stats.Coverage.Present);
      Number (Stats.Intentions);
      Number (Stats.Buys);
      Number (Stats.Sells);
      Number (Stats.Cash_Deferrals);
      Number (Stats.Missing_Openings);
      Number (Data.Last);
      Number (Stats.Unresolved);
      Number (Stats.Stale_Held);
      Number (Stats.Stale_Flat);
      Account (Stats.Final);
      Amount (Stats.Net_Profit);
   end Write_Trace;
end Market.Backtest.Intraday.Portfolios;
