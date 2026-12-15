--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Fixed;
with GNAT.SHA256;

package body Market.Validation.Benchmarks is
   function Scheduled_Count (Item : Result) return Natural is
     (Backtest.Benchmarks.Scheduled_Count (Item.Data.Constant_Reference.Element.all));

   package B renames Backtest.Benchmarks;
   package P renames Backtest.Portfolios;
   package F renames Backtest.Performance;
   package H renames GNAT.SHA256;
   use type Backtest.Money.Amount;
   use type F.Ratio;
   use type P.Disposition;

   function Compare
     (Strategy : Completed.Result; Input : not null access constant Replay.Snapshot;
      Schedule : Backtest.Execution_Schedule; Choice : B.Definition;
      Settings : P.Configuration; Limits : B.Budget) return Result
   is
      N : constant Positive := Completed.Count (Strategy);
      Hash : H.Context := H.Initial_Context;
      procedure Field (Value : String) is
      begin
         H.Update (Hash, Ada.Strings.Fixed.Trim (Value'Length'Image, Ada.Strings.Left) & ":" & Value);
      end Field;
   begin
      if N > Limits.Rows then
         raise B.Limit_Exceeded with "benchmark_fold_rows";
      end if;
      return Output : Result (N) do
         declare
            procedure Visit_Strategy (Active : P.Result) is
               Remaining : B.Budget := Limits;

               procedure Visit_Benchmark (Passive : P.Result) is
                  Prior : P.Balances := P.Initial_Balances (Passive);
                  Src_First : Natural := 0;
                  First : Positive := 1;
                  Event_Index : Positive := 1;
                  Event_Count : constant Natural := P.Event_Count (Passive);
               begin
                  for K in Output.Rows'Range loop
                     declare
                        S : constant Completed.Fold_Report := Completed.Fold_At (Strategy, K);
                        Row : Fold_Report renames Output.Rows (K);
                        Last : constant Positive := First + S.Window.Testing.Last.Sequence - S.Window.Testing.First.Sequence;
                        Exit_Value : constant P.Valuation := P.Valuation_At (Passive, Last);
                        Ending : P.Balances renames Exit_Value.Account;
                     begin
                        if K = 1 then
                           Src_First := S.Window.Testing.First.Sequence;
                        end if;
                        Row := (First => First, Last => Last, Parameter_ID => S.Selected.Parameter_ID,
                                Strategy_Entry => S.Entry_State.Account.Equity, Benchmark_Entry => Prior.Equity,
                                Strategy_Exit => S.Exit_State.Account.Equity, Benchmark_Exit => Ending.Equity,
                                Strategy_Change => S.Equity_Change, Benchmark_Change => Ending.Equity - Prior.Equity,
                                Strategy_Return => S.Period_Return,
                                Benchmark_Return => F.Period_Return (Prior.Equity, Ending.Equity),
                                Excess_Return => <>, Strategy_Commissions => S.Commissions,
                                Benchmark_Commissions => Ending.Commissions - Prior.Commissions,
                                Strategy_Slippage => S.Slippage, Benchmark_Slippage => Ending.Slippage - Prior.Slippage,
                                Strategy_Fills => S.Executions.Buys + S.Executions.Sells, Benchmark_Fills => 0,
                                Strategy_Cancellations => S.Executions.Cancellations,
                                Strategy_Stale => 0, Benchmark_Stale => 0);
                        if Row.Strategy_Return.Available and Row.Benchmark_Return.Available then
                           Row.Excess_Return := (True, Row.Strategy_Return.Value - Row.Benchmark_Return.Value);
                        end if;
                        --  One cursor partitions the opening log at each fold's
                        --  last release. Warm-up can log misses but never fills.
                        while Event_Index <= Event_Count loop
                           declare
                              Event : constant P.Opening_Event := P.Event_At (Passive, Event_Index);
                           begin
                              exit when Event.Sequence > Exit_Value.Sequence;
                              if Event.Outcome = P.Filled then
                                 Row.Benchmark_Fills := Row.Benchmark_Fills + 1;
                              end if;
                              Event_Index := Event_Index + 1;
                           end;
                        end loop;
                        for I in First .. Last loop
                           if P.Valuation_At (Active, I).Stale_Holdings /= 0 then
                              Row.Strategy_Stale := Row.Strategy_Stale + 1;
                           end if;
                           if P.Valuation_At (Passive, I).Stale_Holdings /= 0 then
                              Row.Benchmark_Stale := Row.Benchmark_Stale + 1;
                           end if;
                        end loop;
                        Field (Row.Parameter_ID);
                        Field (S.Window.Testing.First.Sequence'Image);
                        Field (S.Window.Testing.Last.Sequence'Image);
                        Field (S.Window.Testing.First.Session.Day);
                        Field (S.Window.Testing.Last.Session.Day);
                        --  Rows index the passive ledger by counting: each fold
                        --  starts after the previous one. Continuous testing
                        --  windows are contiguous, so that count must equal the
                        --  fold's own offset; anything else is an internal fault.
                        if First /= S.Window.Testing.First.Sequence - Src_First + 1 then
                           raise Backtest.Execution_Failure with "benchmark_fold_geometry";
                        end if;
                        First := Last + 1;
                        Prior := Ending;
                     end;
                  end loop;
               end Visit_Benchmark;
            begin
               Remaining.Rows := Remaining.Rows - N;
               Output.Data := Comparisons.To_Holder
                 (B.Compare (Active, Input, Schedule, Choice, Settings, Remaining, Visit_Benchmark'Access));
            end Visit_Strategy;
         begin
            Output.Strategy_ID := Completed.Identity (Strategy);
            Field ("market-continuous-benchmark-comparison-v1");
            Field (Output.Strategy_ID);
            Field (N'Image);
            Completed.Visit_Portfolio (Strategy, Visit_Strategy'Access);
            Field (B.Execution (Output.Data.Element).Comparison_ID);
            Output.ID := H.Digest (Hash);
         end;
      end return;
   end Compare;

   function Whole (Item : Result) return B.Result is (Item.Data.Element);
   function Count (Item : Result) return Positive is (Item.Folds);
   function Fold_At (Item : Result; Index : Positive) return Fold_Report is (Item.Rows (Index));
   function Strategy_Identity (Item : Result) return Optimization.Digest is (Item.Strategy_ID);
   function Identity (Item : Result) return Optimization.Digest is (Item.ID);
end Market.Validation.Benchmarks;