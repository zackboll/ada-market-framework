--  SPDX-License-Identifier: Apache-2.0

package body Market.Validation.Intraday is
   use type Replay.Phase;
   package M renames Replay.Intraday;

   function Plan (Input : M.Snapshot; Split : Request) return Window is
      Last : constant Positive := M.Totals (Input).Releases;
      First : Positive := 1;
      --  Advance only as far as the admitted clock, never adding user counts.
      function Skip (Start : Positive; Days : Natural) return Positive is
         I : Positive := Start;
      begin
         for Day in 1 .. Days loop
            if I > Last then
               raise Invalid_Plan;
            end if;
            I := I + 1;
            while I <= Last and then M.Scheduled (Input, I).Day = M.Scheduled (Input, I - 1).Day loop
               I := I + 1;
            end loop;
         end loop;
         return I;
      end Skip;
      After_Train : constant Positive := Skip (1, Split.Training);
      Test : constant Positive := Skip (After_Train, Split.Gap);
      After_Test : constant Positive := Skip (Test, Split.Holdout);
      Start : Positive := Test;
   begin
      while First < After_Train and then M.Scheduled (Input, First).Stage = Replay.Warm_Up loop
         First := First + 1;
      end loop;
      if First = After_Train or else M.Scheduled (Input, After_Train - 1).Available_At > M.Scheduled (Input, Test).Label then
         raise Invalid_Plan;
      end if;
      for Day in 1 .. Split.Warm_Up loop
         if Start = 1 then
            raise Invalid_Plan;
         end if;
         Start := Start - 1;
         while Start > 1 and then M.Scheduled (Input, Start - 1).Day = M.Scheduled (Input, Start).Day loop
            Start := Start - 1;
         end loop;
      end loop;
      return (First, After_Train - 1, Start, Test, After_Test - 1);
   end Plan;
end Market.Validation.Intraday;
