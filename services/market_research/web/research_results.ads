--  SPDX-License-Identifier: Apache-2.0

with Market.Collection.Calendars;
with Market.Backtest.Performance;
with Market.Indicators;
with Research_Config;
with Research_Report;

package Research_Results is
   --  Worker-owned candidate until successful publication. Readers thereafter
   --  borrow immutable data from the one retained run on the reactor alone.
   use Research_Config;
   package F renames BT.Performance;
   package I renames Market.Indicators;
   type Input_Access is access R.Snapshot;
   type Portfolio_Access is access P.Result;
   type Bar_Projection is record
      Fast, Slow : I.Value := 0.0;
      Fill : Natural range 0 .. R.Max_Observations := 0;
      Fast_Ready, Slow_Ready : Boolean := False;
   end record;
   type Bar_Grid is array (Positive range <>, Positive range <>) of Bar_Projection;
   type Drawdowns is array (Positive range <>) of F.Ratio;
   type Result (Sessions, Series : Natural) is limited record
      Input : Input_Access;
      Portfolio : Portfolio_Access;
      Summary : U.Unbounded_String;
      Identity : Research_Report.Digest;
      Grid : Bar_Grid (1 .. Sessions, 1 .. Series);
      Curve : Drawdowns (1 .. Sessions);
   end record;
   type Result_Access is access Result;
   type Phase is (Capturing, Simulating, Hashing, Projecting);

   --  Capture with a fresh read-only connection, then run once and build a
   --  bounded view. Failures reclaim all candidate allocations.
   function Execute
     (Settings : Configuration; Calendar : Market.Collection.Session_Calendar;
      Progress : not null access procedure (Current : Phase)) return Result_Access;

   procedure Free (Item : in out Result_Access);
end Research_Results;