--  SPDX-License-Identifier: Apache-2.0

with Research_Config;

package Research_Simulation is
   --  Typed dispatch to one built-in strategy and one portfolio run.

   function Run
     (Input : not null access constant Research_Config.R.Snapshot;
      Settings : Research_Config.Configuration) return Research_Config.P.Result;
end Research_Simulation;