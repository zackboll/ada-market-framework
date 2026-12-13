# Strategy example

`Market.Strategies` defines the strategy interface and
`Market.Strategies.Runner` runs a strategy over an admitted replay session.
Neither is published on this site yet; see the
[strategy guide](https://github.com/zackboll/ada-market-framework/blob/main/docs/strategies.md). This strategy targets 10 units
of a series whose close rose since its previous bar, and 0 otherwise.

This is the complete program [`examples/ada/example_strategy.adb`](https://github.com/zackboll/ada-market-framework/blob/main/examples/ada/example_strategy.adb).

```ada
--  SPDX-License-Identifier: Apache-2.0

--  A minimal strategy run over an admitted replay: during evaluation it
--  targets 10 units of a series whose close rose since its previous bar,
--  and 0 otherwise. The runner validates each decision batch and passes
--  it to Show. Invented data; not investment advice.

with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Bars;
with Market.Collection;
with Market.Replay;
with Market.Storage;
with Market.Strategies.Runner;

procedure Example_Strategy is
   package B renames Market.Bars;
   package C renames Market.Collection;
   package R renames Market.Replay;
   package K renames Market.Storage;
   package S renames Market.Strategies;
   use type B.Price;
   use type R.Phase;

   Key : constant K.Series :=
     (B.Synthetic, To_Unbounded_String ("EXAMPLE"), B.Synthetic_Feed, B.Raw,
      To_Unbounded_String ("1Day"), To_Unbounded_String ("USD"),
      To_Unbounded_String ("2024-01-01"));
   Dates : constant array (1 .. 5) of C.Date :=
     ["2024-01-02", "2024-01-03", "2024-01-04", "2024-01-05", "2024-01-08"];
   Closes : constant array (Dates'Range) of B.Price := [10.0, 11.0, 12.0, 11.5, 12.5];

   --  The strategy sees one replay batch per release and remembers the
   --  previous close of each slot, including closes seen during warm-up.
   type Closes_By_Slot is array (1 .. R.Max_Series) of B.Price;
   type Rising is limited new S.Strategy with record
      Previous : Closes_By_Slot := [others => 0.0];
   end record;

   overriding procedure Start (Self : in out Rising);
   overriding procedure On_Release
     (Self : in out Rising; Batch : R.Batch; Decisions : in out S.Decision_Set);
   overriding procedure Finish (Self : in out Rising; Outcome : S.Run_Outcome);

   overriding procedure Start (Self : in out Rising) is
   begin
      Self.Previous := [others => 0.0];
   end Start;

   overriding procedure On_Release
     (Self : in out Rising; Batch : R.Batch; Decisions : in out S.Decision_Set) is
   begin
      for Slot in 1 .. R.Series_Count (Batch) loop
         if R.Available (Batch, Slot) then
            declare
               Closing : constant B.Price := B.Close_Price (R.Observation (Batch, Slot));
            begin
               --  Targets are accepted only in evaluation releases, and only
               --  for slots with a bar in this release.
               if R.Information (Batch).Stage = R.Evaluation and then Self.Previous (Slot) > 0.0
               then
                  S.Set_Target (Decisions, Slot, R.Key_At (Batch, Slot),
                                (if Closing > Self.Previous (Slot) then 10.0 else 0.0));
               end if;
               Self.Previous (Slot) := Closing;
            end;
         end if;
      end loop;
   end On_Release;

   overriding procedure Finish (Self : in out Rising; Outcome : S.Run_Outcome) is
      pragma Unreferenced (Self);
   begin
      Put_Line ("finished: " & Outcome'Image);
   end Finish;

   procedure Read
     (Series : K.Series; First, Last : C.Timestamp; Limit : Positive;
      Visit  : not null access procedure (Actual : K.Series; Item : B.Bar))
   is
      Remaining : Natural := Limit;
   begin
      for Day in Dates'Range loop
         declare
            Label : constant C.Timestamp := Dates (Day) & "T05:00:00Z";
         begin
            if Label >= First and then Label <= Last then
               Visit (Series, B.Create (To_String (Series.Symbol), Label, Closes (Day),
                                        Closes (Day), Closes (Day), Closes (Day), 100.0,
                                        Series.Provider, Series.Feed, Series.Adjustment));
               Remaining := Remaining - 1;
               exit when Remaining = 0;
            end if;
         end;
      end loop;
   end Read;

   procedure Show (Decisions : S.Runner.Decision_Batch) is
      Info : constant R.Release := S.Runner.Information (Decisions);
   begin
      Put_Line ("release" & Info.Sequence'Image & " " & Info.Day & ":"
                & S.Runner.Intention_Count (Decisions)'Image & " intention(s)");
      for Index in 1 .. S.Runner.Intention_Count (Decisions) loop
         declare
            Item : constant S.Runner.Intention := S.Runner.Intention_At (Decisions, Index);
         begin
            Put_Line ("  " & To_String (Item.Key.Symbol) & " target" & Item.Target'Image);
         end;
      end loop;
   end Show;

   Sessions : C.Session_Lists.Vector;
   Input    : aliased R.Snapshot;
   Strategy : Rising;
begin
   for Day in Dates'Range loop
      Sessions.Append
        (C.Session'(Dates (Day), Dates (Day) & "T05:00:00Z", Dates (Day) & "T21:15:00Z"));
   end loop;
   --  Sessions 1 and 2 are warm-up; sessions 3 to 5 are evaluated.
   R.Admit
     (Input,
      (Dates (1), Dates (3), Dates (5), Dates (5) & "T23:59:59Z", R.Require_Complete),
      C.Create_Calendar ("example-daily", "America/New_York", Dates (1), Dates (5),
                         Sessions, Session_Limit => 5),
      [Key], Read'Access);
   declare
      Run : R.Session := R.Initialize (Input'Access);
   begin
      S.Runner.Run (Strategy, Run, Ceiling => 100.0, Consume => Show'Access);
   end;
end Example_Strategy;
```

## Run it

From the repository root:

```sh
make test-examples
./build/bin/example_strategy
```

## Output

```text
release 3 2024-01-04: 1 intention(s)
  EXAMPLE target 10.00000000
release 4 2024-01-05: 1 intention(s)
  EXAMPLE target 0.00000000
release 5 2024-01-08: 1 intention(s)
  EXAMPLE target 10.00000000
finished: COMPLETED
```

## What it shows

- `Run` calls `Start` once, `On_Release` once for every release, warm-up
  included, and `Finish` once with `COMPLETED` at the end of the replay.
- `Set_Target` is accepted only in an evaluation release, for a slot with a
  bar in that release, with the slot's exact key and a target from zero to
  the run's ceiling. Any other proposal raises `Invalid_Decision` and
  rejects the whole release.
- The runner passes each validated evaluation batch to `Consume`, here
  `Show`, but never a warm-up batch. Release numbers count the warm-up
  releases, so the first batch shown is release 3.
- To keep the example in one file, the strategy type is declared in the
  main program. A real strategy belongs in a package, as in the
  [moving-average example strategy](https://github.com/zackboll/ada-market-framework/blob/main/strategies/examples/example_averages.ads).
  The [simulated execution guide](https://github.com/zackboll/ada-market-framework/blob/main/docs/backtest.md) turns such targets
  into simulated fills.
