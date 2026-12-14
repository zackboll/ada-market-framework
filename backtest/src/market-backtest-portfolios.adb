--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Unchecked_Deallocation;
with Market.Strategies.Runner;

package body Market.Backtest.Portfolios is
   package Runner renames Strategies.Runner;
   use type Bars.Price, Money.Amount, Replay.Phase, Storage.Series, Strategies.Quantity;

   procedure Free is new Ada.Unchecked_Deallocation (Result_Data, Result_Pointer);

   overriding procedure Finalize (Item : in out Result) is
   begin
      Free (Item.Data);
   end Finalize;

   function Baseline (Capital : Money.Amount) return Balances is
     (Cash => Capital, Equity => Capital, others => <>);

   function Held_Value (Shares : Strategies.Target_Quantity; Basis : Money.Amount;
                        Known : Boolean; Mark : Bars.Price) return Money.Amount is
   begin
      if Shares = 0.0 then
         if Basis /= 0 then
            raise Execution_Failure with "flat_position_has_basis";
         end if;
         return 0;
      elsif not Known or else Mark <= 0.0 then
         raise Execution_Failure with "held_position_has_no_mark";
      end if;
      return Money.Notional (Mark, Shares);
   end Held_Value;

   procedure Verify_Identity (Capital : Money.Amount; Account : Balances) is
   begin
      if Account.Cash < 0 or else Account.Equity /= Account.Cash + Account.Market_Value or else
        Account.Equity /= Capital + Account.Realized + Account.Unrealized
      then
         raise Execution_Failure with "portfolio_accounting_identity";
      end if;
   end Verify_Identity;

   function Information (Snapshot : Account_Snapshot) return Replay.Release is (Snapshot.Info);
   function Starting_Capital (Snapshot : Account_Snapshot) return Money.Amount is (Snapshot.Capital);
   function Target_Ceiling (Snapshot : Account_Snapshot) return Strategies.Target_Quantity is (Snapshot.Ceiling);
   function Balances_Of (Snapshot : Account_Snapshot) return Balances is (Snapshot.Account);
   function Instrument_Count (Snapshot : Account_Snapshot) return Positive is (Snapshot.Keys);
   function Position_At (Snapshot : Account_Snapshot; Slot : Positive) return Position is (Snapshot.Positions (Slot));

   overriding procedure On_Release
     (Self : in out Account_Strategy; Batch : Replay.Batch; Decisions : in out Strategies.Decision_Set)
   is
      pragma Unreferenced (Self, Batch, Decisions);
   begin
      raise Account_Feedback_Required with "portfolio_account_feedback_required";
   end On_Release;

   function Position_At (Item : Result; Slot : Positive; Sequence : Natural) return Position;

   --  Also returns the keys in canonical slot order, so validation and the run
   --  use the same order.
   procedure Check_Configuration
     (Input : Replay.Snapshot; Schedule : Execution_Schedule; Settings : Configuration;
      Keys : out Replay.Series_List) is
   begin
      if Settings.Starting_Capital not in 1 .. Max_Starting_Capital then
         raise Invalid_Configuration with "starting_capital_range";
      end if;
      Costs.Validate (Settings.Commission);
      for Slot in Keys'Range loop
         Keys (Slot) := Replay.Key_At (Input, Slot);
      end loop;
      Validate (Input, Schedule, Keys);
   end Check_Configuration;

   procedure Check_Configuration
     (Input : Replay.Snapshot; Schedule : Execution_Schedule; Settings : Configuration) is
      Keys : Replay.Series_List (1 .. Replay.Series_Count (Input));
   begin
      Check_Configuration (Input, Schedule, Settings, Keys);
   end Check_Configuration;

   --  One ledger for both standalone and segmented drivers. A driver arranges
   --  strategy lifecycles and invokes these hooks in release order:
   --  1. Process_Release (before the strategy): checks the release against the
   --     schedule, settles the targets accepted at earlier releases at this
   --     release's opening, then marks the release's closes and values the account.
   --  2. Snapshot_Of (only with an account strategy): copies a snapshot of
   --     that settled and valued state.
   --  3. The strategy proposes targets; the runner validates them.
   --  4. Stage_Targets (evaluation releases only): records the accepted targets,
   --     which can fill no earlier than the next opening.
   --  After the last release, Complete checks the run and builds the report. An
   --  exception during the run stops it; the runner calls Finish (Failed), and
   --  the return object is finalized, so no partial result escapes.
   function Execute_Run
     (Input : not null access constant Replay.Snapshot;
      Schedule : Execution_Schedule; Settings : Configuration; Segmented : Boolean;
      Driver : in out Ledger_Driver'Class) return Result
   is
      Keys : Replay.Series_List (1 .. Replay.Series_Count (Input.all));
   begin
      Check_Configuration (Input.all, Schedule, Settings, Keys);

      return Item : Result do
         Item.Data := new Result_Data (Keys'Length, Schedule'Length,
                                       Ada.Containers.Count_Type (Keys'Length * Schedule'Length));
         declare
            Data : Result_Data renames Item.Data.all;
            Stats : Report renames Data.Totals;
            --  Running balances. Cash, commissions, slippage and the notionals change only
            --  in Execute; the position aggregates are recomputed by Mark_And_Value.
            Account : Balances := Baseline (Settings.Starting_Capital);
            Processed, Accepted : Natural := 0;

            --  Attempts the whole change from the slot's shares to Target, or nothing.
            --  The funding test also applies to sales: a sale whose commission exceeds its
            --  proceeds needs cash too. An unfunded target stays outstanding and is
            --  attempted again at each later opening with a bar until it fills or a newer
            --  target replaces it; each attempt is logged and counted. A buy adds its notional and
            --  commission to the basis; a sale releases the weighted-average share of the
            --  basis (all of it when the position is closed), and realizes the difference
            --  from the net proceeds.
            procedure Execute (Sequence : Schedule_Index; Slot : Series_Slot; Target : Strategies.Target_Quantity;
                               Open : Bars.Price; Direction : Side) is
               Pos : Position_State renames Data.Positions (Slot);
               Before : constant Strategies.Target_Quantity := Pos.Shares;
               Quantity : constant Strategies.Target_Quantity := abs (Target - Before);
               Price : constant Bars.Price := Costs.Execution_Price (Open, Direction, Settings.Slippage);
               Notional : constant Money.Amount := Money.Notional (Price, Quantity);
               Fee : constant Money.Amount := Costs.Fee (Settings.Commission, Notional);
               Cash_Flow : constant Money.Amount := (if Direction = Buy then -Notional else Notional) - Fee;
               Released, Realized, Slippage : Money.Amount := 0;
            begin
               if Cash_Flow < -Account.Cash then
                  Stats.Cash_Deferrals := Stats.Cash_Deferrals + 1;
                  Data.Log.Append (Event_Row'(Insufficient_Cash, Sequence, Slot, Pos.Origin, Before, Open, Price,
                                              Notional, Fee, Account.Cash, Pos.Basis, 0, 0, 0));
                  return;
               end if;

               --  Compare both rounded notionals so the attribution is exactly
               --  the difference between actual and zero-slippage settlements.
               Slippage := abs (Notional - Money.Notional (Open, Quantity));
               Account.Cash := Account.Cash + Cash_Flow;
               Account.Commissions := Account.Commissions + Fee;
               Account.Slippage := Account.Slippage + Slippage;
               if Direction = Buy then
                  Pos.Basis := Pos.Basis - Cash_Flow;
                  Account.Buy_Notional := Account.Buy_Notional + Notional;
                  Stats.Buys := Stats.Buys + 1;
               else
                  Released := Money.Released_Basis (Pos.Basis, Quantity, Before);
                  Realized := Cash_Flow - Released;
                  Pos.Basis := Pos.Basis - Released;
                  Pos.Realized := Pos.Realized + Realized;
                  Account.Sell_Notional := Account.Sell_Notional + Notional;
                  Stats.Sells := Stats.Sells + 1;
               end if;
               Pos.Shares := Target;
               Data.Log.Append (Event_Row'(Filled, Sequence, Slot, Pos.Origin, Before, Open, Price, Notional,
                                           Fee, Account.Cash, Pos.Basis, Released, Realized, Slippage));
            end Execute;

            --  Marks every present close and values the account. The position aggregates
            --  are recomputed from the slots at every release instead of being adjusted, so
            --  they cannot drift from the ledger; the identities are then checked exactly.
            --  Warm-up releases are valued too (they hold nothing), but only evaluation
            --  releases enter the curve and the stale counts. Mark references are kept for
            --  every release.
            procedure Mark_And_Value (Batch : Replay.Batch; Sequence : Positive; Stage : Replay.Phase) is
               Stale : Natural := 0;
            begin
               Account.Basis := 0;
               Account.Realized := 0;
               Account.Market_Value := 0;
               Account.Unrealized := 0;
               for Slot in Data.Positions'Range loop
                  declare
                     Pos : Position_State renames Data.Positions (Slot);
                  begin
                     if Replay.Available (Batch, Slot) then
                        Pos.Mark := Bars.Close_Price (Replay.Observation (Batch, Slot));
                        Pos.Mark_Sequence := Sequence;
                        Data.Closes (Sequence, Slot) := Pos.Mark;
                     end if;
                     Data.Marks (Sequence, Slot) := Mark_Sequence (Pos.Mark_Sequence);
                     Pos.Value := Held_Value (Pos.Shares, Pos.Basis, Pos.Mark_Sequence /= 0, Pos.Mark);
                     if Pos.Shares > 0.0 and then Pos.Mark_Sequence /= Sequence then
                        Stale := Stale + 1;
                     end if;
                     Pos.Unrealized := Pos.Value - Pos.Basis;
                     Account.Basis := Account.Basis + Pos.Basis;
                     Account.Market_Value := Account.Market_Value + Pos.Value;
                     Account.Realized := Account.Realized + Pos.Realized;
                     Account.Unrealized := Account.Unrealized + Pos.Unrealized;
                  end;
               end loop;
               Account.Equity := Account.Cash + Account.Market_Value;
               Verify_Identity (Settings.Starting_Capital, Account);
               if Stage = Replay.Evaluation then
                  Data.Values (Sequence) := Account;
                  Data.Stale (Sequence) := Stale;
               end if;
            end Mark_And_Value;

            --  The trusted pre-release hook. The release must be the next one in the
            --  schedule, with the scheduled day, availability time and series count. For each
            --  slot the outstanding target is the latest accepted one if it differs from
            --  the shares. It must come from an earlier release that became available
            --  strictly before this opening, which is the causality guarantee of the
            --  engine. Schedule validation and Stage_Targets already ensure this; the check
            --  guards against a defect. A target that is already met is not attempted, and
            --  a missing opening is logged (and counted) for every absent slot, with or
            --  without a target. All sales are attempted before any purchase, so that sale
            --  proceeds can fund purchases at the same opening; within each pass slots go
            --  in canonical order, which is also the order in which cash is consumed.
            procedure Process_Release (Batch : Replay.Batch) is
               Info : constant Replay.Release := Replay.Information (Batch);
               Sequence : constant Schedule_Index := Processed + 1;
               Timing : Session_Timing renames Data.Times (Sequence);
               type Candidate is (None, Sale, Purchase);
               Queue : array (Data.Positions'Range) of Candidate := (others => None);
            begin
               if (if Segmented then Info.Stage /= Replay.Evaluation else Info.Sequence /= Sequence) or else
                 Info.Day /= Timing.Opening.Day or else
                 Info.Available_At /= Timing.Completed_Bar.Eligible_UTC or else Replay.Series_Count (Batch) /= Data.Keys
               then
                  raise Execution_Failure with "unexpected_portfolio_release";
               end if;
               for Slot in Queue'Range loop
                  declare
                     Pos : Position_State renames Data.Positions (Slot);
                     Origin : Natural := Pos.Origin;
                  begin
                     if Origin /= 0 then
                        if Origin >= Sequence or else
                          Data.Times (Origin).Completed_Bar.Eligible_UTC >= Timing.Opening.Opens_At
                        then
                           raise Execution_Failure with "noncausal_portfolio_target";
                        end if;
                        declare
                           Target : constant Strategies.Target_Quantity := Data.Decisions (Origin, Slot).Target;
                        begin
                           if Target = Pos.Shares then
                              Origin := 0;
                           else
                              Queue (Slot) := (if Target < Pos.Shares then Sale else Purchase);
                           end if;
                        end;
                     end if;
                     if not Replay.Available (Batch, Slot) then
                        Stats.Missing_Openings := Stats.Missing_Openings + 1;
                        Data.Log.Append (Event_Row'(Missing_Opening, Sequence, Slot, Origin));
                        Queue (Slot) := None;
                     end if;
                  end;
               end loop;
               for Pass in Sale .. Purchase loop
                  for Slot in Queue'Range loop
                     if Queue (Slot) = Pass then
                        Execute (Sequence, Slot, Data.Decisions (Data.Positions (Slot).Origin, Slot).Target,
                                 Bars.Open_Price (Replay.Observation (Batch, Slot)),
                                 (if Pass = Sale then Sell else Buy));
                     end if;
                  end loop;
               end loop;

               Mark_And_Value (Batch, Sequence, Info.Stage);
               Timing.Stage := Info.Stage;
               Data.Counts (Info.Stage) := Data.Counts (Info.Stage) + 1;
               Processed := Sequence;
            end Process_Release;

            function Snapshot_Of (Info : Replay.Release) return Account_Snapshot is
            begin
               return Snapshot : Account_Snapshot (Data.Keys) do
                  Snapshot.Info := Info;
                  Snapshot.Capital := Settings.Starting_Capital;
                  Snapshot.Ceiling := Settings.Ceiling;
                  Snapshot.Account := Account;
                  for Slot in Snapshot.Positions'Range loop
                     Snapshot.Positions (Slot) := Position_At (Item, Slot, Processed);
                  end loop;
               end return;
            end Snapshot_Of;

            procedure Inspect (Balance : out Balances; Positions : out Position_Views; Counts : out Ledger_Counts) is
            begin
               Balance := Account;
               for Slot in Positions'Range loop
                  Positions (Slot) := Position_At (Item, Slot, Processed);
               end loop;
               Counts := (Stats.Intentions, Stats.Buys, Stats.Sells, Stats.Cash_Deferrals, Stats.Missing_Openings);
            end Inspect;

            procedure Retire is
            begin
               for Pos of Data.Positions loop
                  Pos.Origin := 0;
               end loop;
            end Retire;

            --  Consumer of accepted evaluation batches. The batch must belong to the
            --  release just processed. The runner publishes intentions in canonical slot
            --  order with the run's own keys, so one forward scan finds each slot; a key
            --  that is not found or a target above the ceiling (both already rejected by
            --  the runner) means a defect. A new target replaces any outstanding one.
            procedure Stage_Targets (Batch : Runner.Decision_Batch) is
               Info : constant Replay.Release := Runner.Information (Batch);
               Slot : Positive := 1;
            begin
               if (not Segmented and then Info.Sequence /= Processed) or else Info.Stage /= Replay.Evaluation or else
                 Info.Available_At /= Data.Times (Processed).Completed_Bar.Eligible_UTC
               then
                  raise Execution_Failure with "unexpected_portfolio_decision_release";
               end if;
               for Index in 1 .. Runner.Intention_Count (Batch) loop
                  declare
                     Intent : constant Runner.Intention := Runner.Intention_At (Batch, Index);
                  begin
                     while Slot <= Data.Keys and then Keys (Slot) /= Intent.Key loop
                        Slot := Slot + 1;
                     end loop;
                     if Slot > Data.Keys or else Intent.Target > Settings.Ceiling then
                        raise Execution_Failure with "unexpected_validated_portfolio_target";
                     end if;
                  Data.Decisions (Processed, Slot) := (True, Intent.Target);
                  Data.Positions (Slot).Origin := Processed;
                     Slot := Slot + 1;
                  end;
               end loop;
               Stats.Intentions := Stats.Intentions + Runner.Intention_Count (Batch);
               Accepted := Accepted + 1;
            end Stage_Targets;

            --  End-of-run hook, inside the runner's lifecycle so that a failure here still
            --  leads to Finish (Failed). Every release must have been processed, every
            --  evaluation release must have delivered a batch, and the event counters must
            --  add up to the log length. The performance baseline is the starting
            --  capital at the first evaluation opening: no target can fill earlier,
            --  because targets are accepted only at evaluation releases and fill at a
            --  later opening.
            procedure Complete is
               First : constant Positive := Data.Counts (Replay.Warm_Up) + 1;
               Observations : Performance.Observations (First .. Data.Sessions);
               Initial_At : Collection.Timestamp := (others => ' ');
            begin
               if Processed /= Data.Sessions or else Accepted /= Data.Counts (Replay.Evaluation) or else
                 Stats.Buys + Stats.Sells + Stats.Cash_Deferrals + Stats.Missing_Openings /= Natural (Data.Log.Length)
               then
                  raise Execution_Failure with "incomplete_portfolio_result";
               end if;
               for Slot in Data.Positions'Range loop
                  declare
                     Pos : Position_State renames Data.Positions (Slot);
                  begin
                     if Pos.Origin /= 0 and then Pos.Shares /= Data.Decisions (Pos.Origin, Slot).Target then
                        Stats.Unresolved_Targets := Stats.Unresolved_Targets + 1;
                     end if;
                  end;
               end loop;
               for Sequence in Observations'Range loop
                  declare
                     Session : Collection.Session renames Data.Times (Sequence).Completed_Bar;
                  begin
                     Observations (Sequence) := (Session.Day, Session.Eligible_UTC, Data.Values (Sequence).Equity,
                                                 Data.Stale (Sequence) /= 0);
                  end;
               end loop;
               if Observations'Length > 0 then
                  Initial_At := Data.Times (First).Opening.Opens_At;
               end if;
               Stats.Final := Account;
               Stats.Total_Notional := Account.Buy_Notional + Account.Sell_Notional;
               Stats.Metrics := Performance.Analyze (Settings.Starting_Capital, Initial_At, Observations, Settings.Periods);
            end Complete;
         begin
            Data.Settings := Settings;
            Data.Segmented := Segmented;
            Data.Series := Keys;
            Data.Digest := Replay.Digest (Input.all);
            for Sequence in Data.Times'Range loop
               Data.Times (Sequence) := (Schedule (Schedule'First + (Sequence - 1)),
                                         Replay.Scheduled_Session (Input.all, Sequence), Replay.Warm_Up);
            end loop;
            Drive (Driver, Process_Release'Access, Stage_Targets'Access, Snapshot_Of'Access, Complete'Access,
                   Inspect'Access, Retire'Access);
         end;
      end return;
   end Execute_Run;

   function Execute_Single
     (Input : not null access constant Replay.Snapshot; Self : in out Strategies.Strategy'Class;
      Schedule : Execution_Schedule; Settings : Configuration;
      Notify : access procedure
        (Batch : Replay.Batch; Account : Account_Snapshot; Decisions : in out Strategies.Decision_Set)) return Result
   is
      type Single_Driver is new Ledger_Driver with null record;
      overriding procedure Drive
        (Driver : in out Single_Driver;
         Process_Release : not null access procedure (Batch : Replay.Batch);
         Stage_Targets : not null access procedure (Batch : Runner.Decision_Batch);
         Snapshot_Of : not null access function (Info : Replay.Release) return Account_Snapshot;
         Complete : not null access procedure;
         Inspect : not null access procedure
           (Account : out Balances; Positions : out Position_Views; Counts : out Ledger_Counts);
         Retire : not null access procedure)
      is
         pragma Unreferenced (Driver, Inspect, Retire);
         Cursor : Replay.Session := Replay.Initialize (Input);
         procedure Dispatch (Batch : Replay.Batch; Decisions : in out Strategies.Decision_Set) is
         begin
            Notify (Batch, Snapshot_Of (Replay.Information (Batch)), Decisions);
         end Dispatch;
      begin
         Runner.Run (Self, Cursor, Settings.Ceiling, Stage_Targets, Process_Release, Complete,
                     (if Notify /= null then Dispatch'Access else null));
      end Drive;
      Driver : Single_Driver;
   begin
      return Execute_Run (Input, Schedule, Settings, False, Driver);
   end Execute_Single;

   function Run
     (Input : not null access constant Replay.Snapshot; Self : in out Strategies.Strategy'Class;
      Schedule : Execution_Schedule; Settings : Configuration) return Result is
     (Execute_Single (Input, Self, Schedule, Settings, Notify => null));

   function Run_With_Account
     (Input : not null access constant Replay.Snapshot; Self : in out Account_Strategy'Class;
      Schedule : Execution_Schedule; Settings : Configuration) return Result
   is
      procedure Notify (Batch : Replay.Batch; Account : Account_Snapshot; Decisions : in out Strategies.Decision_Set) is
      begin
         On_Account_Release (Self, Batch, Account, Decisions);
      end Notify;
   begin
      return Execute_Single (Input, Self, Schedule, Settings, Notify'Access);
   end Run_With_Account;

   function Replay_Digest (Item : Result) return String is (Item.Data.Digest);
   function Settings_Of (Item : Result) return Configuration is (Item.Data.Settings);
   function Release_Count (Item : Result; Stage : Replay.Phase) return Natural is (Item.Data.Counts (Stage));
   function Session_At (Item : Result; Sequence : Positive) return Session_Timing is (Item.Data.Times (Sequence));
   function Instrument_Count (Item : Result) return Positive is (Item.Data.Keys);

   function Decision_At (Item : Result; Sequence, Slot : Positive) return Target_Intent is
      Cell : Decision_Cell renames Item.Data.Decisions (Sequence, Slot);
   begin
      return (if Cell.Present then (True, (Sequence, Item.Data.Times (Sequence).Completed_Bar.Eligible_UTC),
                                          Cell.Target) else (Present => False));
   end Decision_At;

   function Intent_At (Item : Result; Origin : Natural; Slot : Positive) return Target_Intent is
     (if Origin = 0 then (Present => False) else Decision_At (Item, Origin, Slot));

   --  Public view of a slot as known at release Sequence: the mark is stale if it
   --  comes from an earlier release, and Unresolved is present only while the
   --  latest target differs from the shares. Snapshots pass the current release;
   --  the final position passes the last one.
   function Position_At (Item : Result; Slot : Positive; Sequence : Natural) return Position is
      Pos : Position_State renames Item.Data.Positions (Slot);
      Desired : constant Target_Intent := Intent_At (Item, Pos.Origin, Slot);
      Mark : constant Closing_Mark :=
        (if Pos.Mark_Sequence = 0 then (Present => False)
         else (True, Pos.Mark, Item.Data.Times (Pos.Mark_Sequence).Completed_Bar.Eligible_UTC,
                Pos.Mark_Sequence /= Sequence));
   begin
      return (Item.Data.Series (Slot), Pos.Shares, Pos.Basis, Pos.Realized, Pos.Value, Pos.Unrealized, Mark, Desired,
              (if Desired.Present and then Desired.Target /= Pos.Shares then Desired else (Present => False)));
   end Position_At;

   function Position_At (Item : Result; Slot : Positive) return Position is
     (Position_At (Item, Slot, Item.Data.Sessions));

   function Event_Count (Item : Result) return Natural is (Natural (Item.Data.Log.Length));

   function Event_At (Item : Result; Index : Positive) return Opening_Event is
      Row : constant Event_Row := Item.Data.Log (Index);
      Intent : constant Target_Intent := Intent_At (Item, Row.Origin, Row.Slot);
   begin
      case Row.Outcome is
         when Missing_Opening =>
            return (Missing_Opening, Row.Sequence, Row.Slot, Intent);
         when Filled | Insufficient_Cash =>
            --  An aggregate of a variant record needs a static discriminant, or one whose
            --  static subtype selects a single variant; Attempt is such a subtype. The
            --  direction, quantity and shares after the attempt come from the decision
            --  grid, as in Position_At.
            declare
               subtype Attempt is Disposition range Filled .. Insufficient_Cash
                 with Static_Predicate => Attempt in Filled | Insufficient_Cash;
               Outcome : constant Attempt := Row.Outcome;
            begin
               return (Outcome => Outcome, Sequence => Row.Sequence, Slot => Row.Slot, Intent => Intent,
                    Direction => (if Intent.Target > Row.Before then Buy else Sell),
                    Quantity => abs (Intent.Target - Row.Before), Before => Row.Before,
                    After => (if Row.Outcome = Filled then Intent.Target else Row.Before),
                    Open_Price => Row.Open, Execution_Price => Row.Price, Notional => Row.Notional, Commission => Row.Fee,
                    Cash_After => Row.Cash, Basis_After => Row.Basis, Released_Basis => Row.Released,
                    Realized => Row.Realized, Slippage => Row.Slippage);
            end;
      end case;
   end Event_At;

   function Initial_Balances (Item : Result) return Balances is (Baseline (Item.Data.Settings.Starting_Capital));

   function Valuation_At (Item : Result; Index : Positive) return Valuation is
      Sequence : constant Positive := Item.Data.Counts (Replay.Warm_Up) + Index;
      Session : Collection.Session renames Item.Data.Times (Sequence).Completed_Bar;
   begin
      return (Sequence, Session.Day, Session.Eligible_UTC, Item.Data.Values (Sequence), Item.Data.Stale (Sequence));
   end Valuation_At;

   function Summary (Item : Result) return Report is (Item.Data.Totals);

   function Mark_At (Item : Result; Index, Slot : Positive) return Closing_Mark is
      Sequence : constant Positive := Item.Data.Counts (Replay.Warm_Up) + Index;
      Origin : constant Natural := Natural (Item.Data.Marks (Sequence, Slot));
   begin
      return (if Origin = 0 then (Present => False)
              else (True, Item.Data.Closes (Origin, Slot), Item.Data.Times (Origin).Completed_Bar.Eligible_UTC,
                    Origin /= Sequence));
   end Mark_At;

   --  The trace is versioned and every field is length-prefixed, as in the replay
   --  digest, so field boundaries are unambiguous. The log is in release order, so
   --  one cursor (Index) walks it alongside the releases. Balances, stale counts
   --  and marks are written for evaluation releases only; decisions for every
   --  release (empty during warm-up).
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
      procedure Amount (Value : Money.Amount) is
      begin
         Field (Money.Image (Value));
      end Amount;
      procedure Account (Value : Balances) is
      begin
         Amount (Value.Cash);
         Amount (Value.Basis);
         Amount (Value.Realized);
         Amount (Value.Unrealized);
         Amount (Value.Market_Value);
         Amount (Value.Equity);
         Amount (Value.Commissions);
         Amount (Value.Slippage);
         Amount (Value.Buy_Notional);
         Amount (Value.Sell_Notional);
      end Account;
      procedure Intent (Value : Target_Intent) is
      begin
         Number (if Value.Present then Value.Origin.Sequence else 0);
      end Intent;
   begin
      Field (if Data.Segmented then "market-segmented-portfolio-v1" else "market-portfolio-v1");
      Field (Data.Digest);
      Field (case Data.Settings.Model is when Cash_Constrained_Next_Open => "cash-constrained-next-open");
      Number (Execution_Version);
      Field ("weighted-average-usd");
      Number (Accounting_Version);
      Amount (Data.Settings.Starting_Capital);
      Field (Trim (Data.Settings.Ceiling'Image));
      Amount (Data.Settings.Commission.Fixed);
      Number (Data.Settings.Commission.Rate);
      Number (Data.Settings.Slippage);
      Number (Data.Settings.Periods);
      Number (Data.Keys);
      for Key of Data.Series loop
         Field (Bars.Image (Key.Provider));
         Field (To_String (Key.Symbol));
         Field (Bars.Image (Key.Feed));
         Field (Bars.Image (Key.Adjustment));
         Field (To_String (Key.Timeframe));
         Field (To_String (Key.Currency));
         Field (To_String (Key.Asof));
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
                  Field (case Event.Outcome is when Filled => "fill", when Missing_Opening => "missing",
                                               when Insufficient_Cash => "insufficient-cash");
                  Number (Event.Slot);
                  Intent (Event.Intent);
                  if Event.Outcome /= Missing_Opening then
                     Field (if Event.Direction = Buy then "buy" else "sell");
                     Field (Trim (Event.Quantity'Image));
                     Field (Trim (Event.Before'Image));
                     Field (Trim (Event.After'Image));
                     Field (Trim (Event.Open_Price'Image));
                     Field (Trim (Event.Execution_Price'Image));
                     Amount (Event.Notional);
                     Amount (Event.Commission);
                     Amount (Event.Cash_After);
                     Amount (Event.Basis_After);
                     Amount (Event.Released_Basis);
                     Amount (Event.Realized);
                     Amount (Event.Slippage);
                  end if;
               end;
               Index := Index + 1;
            end loop;
            Field ("release");
            Field (Timing.Completed_Bar.Eligible_UTC);
            Field (if Timing.Stage = Replay.Warm_Up then "warm-up" else "evaluation");
            if Timing.Stage = Replay.Evaluation then
               Account (Data.Values (Sequence));
               Number (Data.Stale (Sequence));
               for Slot in Data.Positions'Range loop
                  declare
                     Origin : constant Natural := Natural (Data.Marks (Sequence, Slot));
                  begin
                     Number (Origin);
                     if Origin /= 0 then
                        Field (Trim (Data.Closes (Origin, Slot)'Image));
                     end if;
                  end;
               end loop;
            end if;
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
      Account (Data.Totals.Final);
      Number (Data.Totals.Intentions);
      Number (Data.Totals.Buys);
      Number (Data.Totals.Sells);
      Amount (Data.Totals.Total_Notional);
      Number (Data.Totals.Cash_Deferrals);
      Number (Data.Totals.Missing_Openings);
      Number (Data.Totals.Unresolved_Targets);
      Amount (Data.Totals.Metrics.Net_Profit);
      Number (Data.Totals.Metrics.Undefined_Returns);
      Number (Data.Totals.Metrics.Stale_Valuations);
      for Slot in Data.Positions'Range loop
         declare
            Pos : constant Position := Position_At (Item, Slot);
         begin
            Field (Trim (Pos.Shares'Image));
            Amount (Pos.Basis);
            Amount (Pos.Realized);
            Amount (Pos.Market_Value);
            Amount (Pos.Unrealized);
            Number (Data.Positions (Slot).Mark_Sequence);
            if Pos.Mark.Present then
               Field (Trim (Pos.Mark.Price'Image));
            end if;
            Intent (Pos.Desired);
            Intent (Pos.Unresolved);
         end;
      end loop;
   end Write_Trace;
end Market.Backtest.Portfolios;