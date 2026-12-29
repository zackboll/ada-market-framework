--  SPDX-License-Identifier: Apache-2.0

package body Market.Reference.Intraday.Cash is
   overriding procedure Start (Self : in out Instance) is null;

   overriding procedure On_Release
     (Self : in out Instance; Batch : Market.Replay.Intraday.Batch;
      Decisions : in out Market.Strategies.Intraday.Decision_Set) is null;

   overriding procedure Finish (Self : in out Instance; Outcome : Market.Strategies.Run_Outcome) is null;
end Market.Reference.Intraday.Cash;
