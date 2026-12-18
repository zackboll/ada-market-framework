--  SPDX-License-Identifier: Apache-2.0
with Market.Strategies.Intraday.Runner;

separate (Test_Minute_Settings)
procedure Feedback is
   package I renames S.Intraday;
   use type X.Account_Snapshot, M.Release, S.Quantity, Market.Storage.Series;
   type Scenario is (Normal, Warm, Caught, Callback, Completed_Finish, Plain, Standalone, Unfunded);
   Original, Cleanup : exception;
   type Observer is new X.Account_Strategy with record
      Config : X.Configuration := Standard_Inputs;
      Mode : Scenario := Normal;
      Calls, Starts, Finishes : Natural := 0;
      Status : S.Run_Outcome := S.Failed;
   end record;
   overriding procedure Start (Self : in out Observer);
   overriding procedure Finish (Self : in out Observer; Outcome : S.Run_Outcome);
   overriding procedure On_Account_Release
     (Self : in out Observer; Batch : M.Batch; Account : X.Account_Snapshot;
      Decisions : in out I.Decision_Set);

   overriding procedure Start (Self : in out Observer) is
   begin
      Self.Starts := Self.Starts + 1;
      Self.Config := Alternate;
      Self.Config.Ceiling := 0.0;
   end Start;

   overriding procedure Finish (Self : in out Observer; Outcome : S.Run_Outcome) is
   begin
      Self.Finishes := Self.Finishes + 1;
      Self.Status := Outcome;
      Self.Config.Starting_Capital := 0;
      if Self.Mode in Callback | Completed_Finish then
         raise Cleanup;
      end if;
   end Finish;

   overriding procedure On_Account_Release
     (Self : in out Observer; Batch : M.Batch; Account : X.Account_Snapshot;
      Decisions : in out I.Decision_Set)
   is
      N : constant Positive := M.Information (Batch).Sequence;
      Saved : constant X.Account_Snapshot := Account;
      Funds : constant X.Balances := X.Balances_Of (Account);
      A : constant X.Position := X.Position_At (Account, 1);
      B : constant X.Position := X.Position_At (Account, 2);
      MA : constant X.Closing_Mark := X.Mark_At (Account, 1);
      MB : constant X.Closing_Mark := X.Mark_At (Account, 2);
      type Dollars is array (1 .. 10) of Money.Amount;
      Cash : constant Dollars := [100, 100, 39, 39, 25, 25, 90, 90, 90, 90];
      Equity : constant Dollars := [100, 100, 105, 111, 117, 106, 114, 116, 116, 116];
      procedure Request (Slot : Positive; Shares : S.Quantity) is
      begin
         I.Set_Target (Decisions, Slot, M.Key_At (Batch, Slot), Shares);
         Check (Account = Saved, "proposal changed snapshot");
         Check (X.Cash_Deferred (Account, 2) = (N in 3 | 4), "proposal changed cash refusal");
         Check (X.Balances_Of (Account) = Funds, "proposal changed cash");
         Check (X.Position_At (Account, 1) = A and X.Position_At (Account, 2) = B,
                "proposal changed holdings");
      end Request;
   begin
      Self.Calls := Self.Calls + 1;
      Check (Self.Calls = N and X.Information (Account) = M.Information (Batch), "release sequence");
      Check (X.Settings_Of (Account) = Standard_Inputs and X.Starting_Capital (Account) = 100 * Money.Scale
             and X.Target_Ceiling (Account) = 10.0, "owned configuration");
      Self.Config.Commission.Fixed := 0;
      Check (X.Instrument_Count (Account) = 2 and A.Key = Key ("A") and B.Key = Key ("B"), "keys");
      Check (Funds.Cash = Cash (N) * Money.Scale, "settled cash");
      Check (Funds.Equity = Equity (N) * Money.Scale, "marked equity");
      Check (A.Shares = (if N <= 2 then 0.0 elsif N <= 4 then 6.0 else 2.0)
             and B.Shares = (if N in 5 .. 6 then 3.0 else 0.0), "actual shares");
      Check (MA.Stale = (N = 3) and MB.Stale = (N = 8), "stale state");
      Check (MA.Origin.Sequence = (if N = 3 then 2 else N)
             and MB.Origin.Sequence = (if N = 8 then 7 else N), "mark provenance");
      Check (B.Unresolved.Present = (N in 3 | 4 | 6), "pending intent");
      Check (not X.Cash_Deferred (Account, 1), "wrong refusal slot");
      Check (X.Cash_Deferred (Account, 2) = (N in 3 | 4), "cash refusal");
      Check (B.Desired.Present = (N > 2) and then
             (N <= 2 or else B.Desired.Target = (if N < 6 then 3.0 else 0.0)), "explicit zero");
      if Self.Mode = Callback then
         raise Original;
      elsif Self.Mode = Warm or (Self.Mode = Caught and N = 2) then
         begin
            Request (1, 11.0);
         exception
            when S.Invalid_Decision => return;
         end;
      end if;
      case N is
         when 1 =>
            Check (Funds = X.Balances'(Cash => Cash (1) * Money.Scale,
                                       Equity => Equity (1) * Money.Scale, others => 0)
                   and not A.Desired.Present, "warm account");
            begin
               Check (not X.Mark_At (Account, 3).Present, "invalid mark");
               raise Program_Error;
            exception
               when Constraint_Error => null;
            end;
            begin
               Check (X.Position_At (Account, 3).Basis = 0, "invalid position");
               raise Program_Error;
            exception
               when Constraint_Error => null;
            end;
         when 2 => Request (2, 3.0); Request (1, 6.0);
         when 3 => Check (MA.Price = 11.0 and A.Basis = 61 * Money.Scale, "stale held basis");
         when 4 => Request (1, 2.0);
         when 5 => Request (2, 0.0);
         when 7 => Check (B.Basis = 0 and Funds.Realized = Money.Parse ("10.33333333"), "sale");
         when 10 =>
            Check (A.Desired.Target = 2.0 and not A.Unresolved.Present, "pre-liquidation");
            Request (1, 0.0);
         when others => null;
      end case;
   end On_Account_Release;

   Reference : constant X.Result := Simulate (Control, Standard_Inputs);
   procedure Success is
      Instance : Observer;
      Item : constant X.Result := X.Run_With_Account (Input'Access, Instance, Instance.Config);
   begin
      Check (Instance.Calls = 10 and Instance.Starts = 1 and Instance.Finishes = 1
             and Instance.Status = S.Completed, "account lifecycle");
      Compare (Item, Reference);
   end Success;

   procedure Failure (Mode : Scenario) is
      Instance : Observer;
      procedure Unexpected (Batch : I.Runner.Decision_Batch) is
      begin
         raise Program_Error;
      end Unexpected;
   begin
      Instance.Mode := Mode;
      if Mode = Unfunded then
         Instance.Config.Starting_Capital := 0;
      end if;
      begin
         if Mode = Standalone then
            declare
               Cursor : M.Session := M.Initialize (Input'Access);
            begin
               I.Runner.Run (Instance, Cursor, 10.0, Unexpected'Access);
            end;
         else
            declare
               Item : constant X.Result :=
                 (if Mode = Plain then X.Run (Input'Access, Instance, Instance.Config)
                  else X.Run_With_Account (Input'Access, Instance, Instance.Config));
            begin
               raise Program_Error with Trace (Item);
            end;
         end if;
         raise Program_Error;
      exception
         when S.Invalid_Decision => Check (Mode in Warm | Caught, "poison");
         when X.Account_Feedback_Required => Check (Mode in Plain | Standalone, "plain runner");
         when Original => Check (Mode = Callback, "original");
         when Cleanup => Check (Mode = Completed_Finish, "cleanup");
         when Market.Backtest.Invalid_Configuration => Check (Mode = Unfunded, "admission");
      end;
      Check (Instance.Starts = Boolean'Pos (Mode /= Unfunded) and Instance.Finishes = Instance.Starts
             and (Instance.Status = S.Completed) = (Mode = Completed_Finish), "failure lifecycle");
   end Failure;
begin
   Success;
   for Mode in Warm .. Unfunded loop
      Failure (Mode);
   end loop;
   declare
      task type Worker is
         entry Join (Passed : out Boolean);
      end Worker;
      task body Worker is
         OK : Boolean := False;
      begin
         begin
            Success;
            OK := True;
         exception
            when others => null;
         end;
         accept Join (Passed : out Boolean) do
            Passed := OK;
         end Join;
      end Worker;
      A, B : Worker;
      First, Second : Boolean;
   begin
      A.Join (First);
      B.Join (Second);
      Check (First and Second, "concurrent accounts");
   end;
   Ada.Text_IO.Put_Line ("account parity, aliasing, cleanup and concurrency passed");
end Feedback;