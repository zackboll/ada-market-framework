--  SPDX-License-Identifier: Apache-2.0

package body Market.Reference.Cash is
   overriding procedure Start (Self : in out Instance) is
      pragma Unreferenced (Self);
   begin
      null;
   end Start;

   overriding procedure On_Release
     (Self : in out Instance; Batch : Market.Replay.Batch; Decisions : in out Market.Strategies.Decision_Set)
   is
      pragma Unreferenced (Self, Batch, Decisions);
   begin
      null;
   end On_Release;

   overriding procedure Finish (Self : in out Instance; Outcome : Market.Strategies.Run_Outcome) is
      pragma Unreferenced (Self, Outcome);
   begin
      null;
   end Finish;
end Market.Reference.Cash;
