--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Vectors;

package body Market.Validation.Windows is
   package Folds is new Ada.Containers.Vectors (Positive, Fold);

   function Generate (Input : Replay.Snapshot; Request : Configuration; Fold_Limit : Natural) return Plan is
      Available : constant Natural := Replay.Release_Count (Input);
      Items : Folds.Vector;
      Train_First : Positive := Request.First;
      Train_Last, Test_First, Test_Last : Positive;

      function At_Release (Sequence : Positive) return Boundary is
        (Sequence, Replay.Scheduled_Session (Input, Sequence));
   begin
      --  Check using differences before adding any caller-supplied counts.
      if Request.First > Request.Last or else Request.Last > Available or else
        (Request.Kind /= Fixed_Holdout and then Request.Step < Request.Testing) or else
        Natural (Request.Training) > Request.Last - Request.First + 1
      then
         raise Invalid_Plan with "invalid_validation_range";
      end if;
      Train_Last := Train_First + (Natural (Request.Training) - 1);
      if Natural (Request.Gap) >= Request.Last - Train_Last then
         raise Invalid_Plan with "no_testing_history";
      end if;
      Test_First := Train_Last + Natural (Request.Gap) + 1;
      if Natural (Request.Warm_Up) > Test_First - Request.First then
         raise Invalid_Plan with "insufficient_warm_up_history";
      end if;

      loop
         if Natural (Request.Testing) > Request.Last - Test_First + 1 then
            case Request.Incomplete is
               when Drop => exit;
               when Reject => raise Invalid_Plan with "incomplete_testing_window";
               when Include => Test_Last := Request.Last;
            end case;
         else
            Test_Last := Test_First + (Natural (Request.Testing) - 1);
         end if;
         if Natural (Items.Length) = Fold_Limit then
            raise Limit_Exceeded with "validation_fold_limit";
         end if;
         declare
            Replay_First : constant Boundary := At_Release (Test_First - Natural (Request.Warm_Up));
         begin
            Items.Append (Fold'(Natural (Items.Length) + 1,
                                (At_Release (Train_First), At_Release (Train_Last)),
                                (At_Release (Test_First), At_Release (Test_Last)),
                                (if Request.Warm_Up = 0 then (Present => False)
                                 else (Present => True, Releases => (Replay_First, At_Release (Test_First - 1)))),
                                Replay_First));
         end;
         exit when Request.Kind = Fixed_Holdout or else Natural (Request.Step) > Request.Last - Test_First;
         Test_First := Test_First + Natural (Request.Step);
         Train_Last := Train_Last + Natural (Request.Step);
         if Request.Kind = Rolling then
            Train_First := Train_First + Natural (Request.Step);
         end if;
      end loop;
      if Items.Is_Empty then
         raise Invalid_Plan with "empty_validation_plan";
      end if;
      return Result : Plan (1 .. Items.Last_Index) do
         for Index in Result'Range loop
            Result (Index) := Items (Index);
         end loop;
      end return;
   end Generate;
end Market.Validation.Windows;
