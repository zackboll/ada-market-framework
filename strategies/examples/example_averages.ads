--  SPDX-License-Identifier: Apache-2.0

with Market.Indicators.SMA;
with Market.Replay;
with Market.Strategies;

package Example_Averages is
   --  Illustrative synthetic consumer, not investment advice.
   package R renames Market.Replay;
   package S renames Market.Strategies;
   package SMA renames Market.Indicators.SMA;

   type Parameters is record
      Fast, Slow : Market.Indicators.Period_Type;
      Long_Target : S.Target_Quantity;
      Reverse_Proposals : Boolean := False;
   end record;

   type Instance is limited new S.Strategy with private;
   procedure Configure (Self : in out Instance; Settings : Parameters);

   overriding procedure Start (Self : in out Instance);
   overriding procedure On_Release
     (Self : in out Instance; Batch : R.Batch; Decisions : in out S.Decision_Set);
   overriding procedure Finish (Self : in out Instance; Outcome : S.Run_Outcome);

private
   type Stream_States is array (1 .. R.Max_Series) of SMA.State;
   type Instance is limited new S.Strategy with record
      Settings : Parameters := (1, 2, 0.0, False);
      Configured : Boolean := False;
      Fast, Slow : Stream_States;
   end record;
end Example_Averages;
