--  SPDX-License-Identifier: Apache-2.0

with Market.Reference.Buy_Hold;
with Market.Reference.Cash;
with Market.Reference.Dual_SMA;
with Market.Reference.RSI;
with Market.Strategies;

package body Research_Simulation is
   use Research_Config;

   function Run (Input : not null access constant R.Snapshot; Settings : Configuration) return P.Result is
      function Execute (Self : in out Market.Strategies.Strategy'Class) return P.Result is
        (P.Run (Input, Self, Settings.Schedule, Settings.Finance));
   begin
      case Settings.Strategy.Kind is
         when Cash =>
            declare
               Self : Market.Reference.Cash.Instance;
            begin
               return Execute (Self);
            end;
         when Buy_Hold =>
            declare
               Self : Market.Reference.Buy_Hold.Instance;
            begin
               Market.Reference.Buy_Hold.Configure (Self, Settings.Strategy.Buy);
               return Execute (Self);
            end;
         when Dual_SMA =>
            declare
               Self : Market.Reference.Dual_SMA.Instance;
            begin
               Market.Reference.Dual_SMA.Configure (Self, Settings.Strategy.SMA);
               return Execute (Self);
            end;
         when RSI =>
            declare
               Self : Market.Reference.RSI.Instance;
            begin
               Market.Reference.RSI.Configure (Self, Settings.Strategy.RSI_Settings);
               return Execute (Self);
            end;
      end case;
   end Run;
end Research_Simulation;