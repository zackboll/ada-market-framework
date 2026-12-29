--  SPDX-License-Identifier: Apache-2.0

with Market.Reference.Intraday.Buy_Hold;
with Market.Reference.Intraday.Cash;
with Market.Reference.Intraday.Dual_SMA;
with Market.Reference.Intraday.RSI;
with Market.Strategies.Intraday;

package body Research_Simulation.Minute is
   use Research_Config, Research_Config.Minute;
   package Ref renames Market.Reference.Intraday;

   function Run
     (Input : not null access constant MR.Snapshot; Settings : Research_Config.Minute.Configuration)
      return MP.Result
   is
      function Execute (Self : in out Market.Strategies.Intraday.Strategy'Class) return MP.Result is
        (MP.Run (Input, Self, Settings.Finance));
   begin
      case Settings.Strategy.Kind is
         when Cash =>
            declare
               Self : Ref.Cash.Instance;
            begin
               return Execute (Self);
            end;
         when Buy_Hold =>
            declare
               Self : Ref.Buy_Hold.Instance;
            begin
               Ref.Buy_Hold.Configure (Self, Settings.Strategy.Buy);
               return Execute (Self);
            end;
         when Dual_SMA =>
            declare
               Self : Ref.Dual_SMA.Instance;
            begin
               Ref.Dual_SMA.Configure (Self, Settings.Strategy.SMA);
               return Execute (Self);
            end;
         when RSI =>
            declare
               Self : Ref.RSI.Instance;
            begin
               Ref.RSI.Configure (Self, Settings.Strategy.RSI_Settings);
               return Execute (Self);
            end;
      end case;
   end Run;
end Research_Simulation.Minute;
