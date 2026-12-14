--  SPDX-License-Identifier: Apache-2.0

with Market.Strategies.Runner;

package body Market.Backtest.Portfolios.Segmented is
   package Runner renames Strategies.Runner;
   use type Replay.Phase;

   function Run
     (Input : Replay.Snapshot; Schedule : Execution_Schedule; Plan : Segments;
      Settings : Configuration;
      Prepare : not null access procedure (Ordinal : Positive);
      Create : not null access procedure
        (Ordinal : Positive; Execute : not null access procedure
           (Self : in out Strategies.Strategy'Class;
            Notify : access procedure
              (Batch : Replay.Batch; Account : Account_Snapshot; Decisions : in out Strategies.Decision_Set)));
      Observe : not null access procedure
        (Ordinal : Positive; Entry_State, Exit_State : Boundary_State; Replay_ID : String)) return Result
   is
      Slots : constant Series_Slot := Replay.Series_Count (Input);
      type Segment_Driver is new Ledger_Driver with null record;

      overriding procedure Drive
        (Driver : in out Segment_Driver;
         Process_Release : not null access procedure (Batch : Replay.Batch);
         Stage_Targets : not null access procedure (Batch : Runner.Decision_Batch);
         Snapshot_Of : not null access function (Info : Replay.Release) return Account_Snapshot;
         Complete : not null access procedure;
         Inspect : not null access procedure
           (Account : out Balances; Positions : out Position_Views; Counts : out Ledger_Counts);
         Retire : not null access procedure)
      is
         pragma Unreferenced (Driver);

         function State return Boundary_State is
            Holdings : Position_Views (1 .. Slots);
            Account : Balances;
            Counts : Ledger_Counts;
         begin
            Inspect (Account, Holdings, Counts);
            return (Slots, Account, Positions (Holdings), Counts.Intentions, Counts.Buys, Counts.Sells,
                    Counts.Cash_Deferrals, Counts.Missing_Openings);
         end State;
      begin
         for Ordinal in Plan'Range loop
            Prepare (Ordinal);
            if Ordinal /= 1 then
               Retire.all;
            end if;
            declare
               Part : Segment renames Plan (Ordinal);
               Entry_State : constant Boundary_State := State;
               Scope : aliased constant Replay.Snapshot := Replay.Slice (Input, Part.History, Part.First, Part.Last);
               Cursor : Replay.Session := Replay.Initialize (Scope'Access);
               History_Marks : array (1 .. Slots) of Closing_Mark;
               Invoked, Finished : Boolean := False;

               procedure Before (Batch : Replay.Batch) is
               begin
                  if Replay.Information (Batch).Stage = Replay.Evaluation then
                     Process_Release (Batch);
                  end if;
               end Before;

               procedure Execute
                 (Self : in out Strategies.Strategy'Class;
                  Notify : access procedure
                    (Batch : Replay.Batch; Account : Account_Snapshot; Decisions : in out Strategies.Decision_Set))
               is
                  procedure Dispatch (Batch : Replay.Batch; Decisions : in out Strategies.Decision_Set) is
                     Info : constant Replay.Release := Replay.Information (Batch);
                  begin
                     if Info.Stage = Replay.Warm_Up then
                        declare
                           Warm : Account_Snapshot (Slots);
                        begin
                           Warm.Info := Info;
                           Warm.Capital := Settings.Starting_Capital;
                           Warm.Ceiling := Settings.Ceiling;
                           Warm.Account := (Cash => Warm.Capital, Equity => Warm.Capital, others => <>);
                           for Slot in History_Marks'Range loop
                              if Replay.Available (Batch, Slot) then
                                 History_Marks (Slot) := (True, Bars.Close_Price (Replay.Observation (Batch, Slot)),
                                                          Info.Available_At, False);
                              elsif History_Marks (Slot).Present then
                                 History_Marks (Slot).Stale := True;
                              end if;
                              Warm.Positions (Slot) := (Replay.Key_At (Batch, Slot), 0.0, 0, 0, 0, 0,
                                                       History_Marks (Slot), (Present => False), (Present => False));
                           end loop;
                           Notify (Batch, Warm, Decisions);
                        end;
                     else
                        Notify (Batch, Snapshot_Of (Info), Decisions);
                     end if;
                  end Dispatch;
               begin
                  if Invoked then
                     Finished := False;
                     raise Execution_Failure with "segmented_strategy_invoked_twice";
                  end if;
                  Invoked := True;
                  Runner.Run (Self, Cursor, Settings.Ceiling, Stage_Targets, Before'Access,
                              (if Ordinal = Plan'Last then Complete else null),
                              (if Notify /= null then Dispatch'Access else null));
                  Finished := True;
               end Execute;
            begin
               Create (Ordinal, Execute'Access);
               if not Finished then
                  raise Execution_Failure with "segmented_strategy_did_not_finish";
               end if;
               Observe (Ordinal, Entry_State, State, Replay.Digest (Scope));
            end;
         end loop;
      end Drive;

      Driver : Segment_Driver;
   begin
      Check_Configuration (Input, Schedule, Settings);
      if Plan'Length = 0 or else Plan'First /= 1 then
         raise Invalid_Configuration with "segmented_empty_or_unbased_plan";
      end if;
      for Index in Plan'Range loop
         declare
            Part : Segment renames Plan (Index);
         begin
            if Part.History > Part.First or else Part.First > Part.Last or else Part.Last > Schedule'Length or else
              (Index > 1 and then Part.First - 1 /= Plan (Index - 1).Last)
            then
               raise Invalid_Configuration with "segmented_discontinuous_plan";
            end if;
         end;
      end loop;
      declare
         First : constant Positive := Plan (1).First;
         Last : constant Positive := Plan (Plan'Last).Last;
         Scope : aliased constant Replay.Snapshot := Replay.Slice (Input, First, First, Last);
      begin
         return Execute_Run (Scope'Access, Schedule (Schedule'First + (First - 1) .. Schedule'First + (Last - 1)),
                             Settings, True, Driver);
      end;
   end Run;
end Market.Backtest.Portfolios.Segmented;