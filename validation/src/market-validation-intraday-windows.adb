--  SPDX-License-Identifier: Apache-2.0
with Ada.Containers.Vectors;
with GNAT.SHA256;
with Market.Validation.Training; use Market.Validation.Training;

package body Market.Validation.Intraday.Windows is
   use Validation.Windows;
   package M renames Replay.Intraday;
   package Starts is new Ada.Containers.Vectors (Positive, Positive);
   package Rows is new Ada.Containers.Vectors (Positive, Fold);

   function Generate (Input : M.Snapshot; Split : Configuration;
                      Fold_Limit : Natural) return Plan is
      use type Replay.Phase;
      Days : Starts.Vector;
      Items : Rows.Vector;
      Evaluation : Positive := Split.Last;
      Left : Positive := 1;
      Right : Positive := Positive (Split.Training);
      Test, Finish : Positive;
   begin
      if Split.First > Split.Last or else Split.Last > M.Totals (Input).Releases or else
        (Split.Kind /= Fixed_Holdout and then Split.Step < Split.Testing)
      then
         raise Invalid_Plan;
      end if;
      for I in Split.First .. Split.Last loop
         if I = Split.First or else M.Scheduled (Input, I).Day /= M.Scheduled (Input, I - 1).Day then
            Days.Append (I);
         end if;
         if Evaluation = Split.Last and then M.Scheduled (Input, I).Stage = Replay.Evaluation then
            Evaluation := I;
         end if;
      end loop;
      if Right >= Days.Last_Index or else Natural (Split.Gap) >= Days.Last_Index - Right then
         raise Invalid_Plan;
      end if;
      Test := Right + Natural (Split.Gap) + 1;
      if Natural (Split.Warm_Up) >= Test then
         raise Invalid_Plan;
      end if;
      Days.Append (Split.Last + 1);
      loop
         if Positive (Split.Testing) > Days.Last_Index - Test then
            case Split.Incomplete is
               when Reject => raise Invalid_Plan;
               when Drop => exit;
               when Include => Finish := Split.Last;
            end case;
         else
            Finish := Days (Test + Positive (Split.Testing)) - 1;
         end if;
         if Items.Last_Index >= Fold_Limit then
            raise Limit_Exceeded;
         end if;
         declare
            Last : constant Positive := Days (Right + 1) - 1;
         begin
            if Evaluation > Last or else M.Scheduled (Input, Last).Available_At >
              M.Scheduled (Input, Days (Test)).Label
            then
               raise Invalid_Plan;
            end if;
            Items.Append (Fold'(Days (Left), (Positive'Max (Evaluation, Days (Left)), Last,
                          Days (Test - Natural (Split.Warm_Up)), Days (Test), Finish)));
         end;
         exit when Split.Kind = Fixed_Holdout or else Positive (Split.Step) >= Days.Last_Index - Test;
         Test := Test + Positive (Split.Step);
         Right := Right + Positive (Split.Step);
         if Split.Kind = Rolling then
            Left := Left + Positive (Split.Step);
         end if;
      end loop;
      if Items.Is_Empty then
         raise Invalid_Plan;
      end if;
      return Result : Plan (1 .. Items.Last_Index) do
         for I in Result'Range loop
            Result (I) := Items (I);
         end loop;
      end return;
   end Generate;

   function Identity (Split : Configuration; Items : Plan) return Optimization.Digest is
      Hash : GNAT.SHA256.Context := GNAT.SHA256.Initial_Context;
      use type Validation.Windows.Mode;
   begin
      Frame (Hash, "market-validation-minute-plan-v1");
      Frame (Hash, Split.Kind'Image);
      Frame (Hash, Split.First'Image);
      Frame (Hash, Split.Last'Image);
      Frame (Hash, Split.Training'Image);
      Frame (Hash, Split.Testing'Image);
      if Split.Kind /= Validation.Windows.Fixed_Holdout then
         Frame (Hash, Split.Step'Image);
      end if;
      Frame (Hash, Split.Gap'Image);
      Frame (Hash, Split.Warm_Up'Image);
      Frame (Hash, Split.Incomplete'Image);
      for F of Items loop
         Frame (Hash, F.First'Image);
         Frame (Hash, F.Bounds.Training_First'Image);
         Frame (Hash, F.Bounds.Training_Last'Image);
         Frame (Hash, F.Bounds.Replay_First'Image);
         Frame (Hash, F.Bounds.Holdout_First'Image);
         Frame (Hash, F.Bounds.Holdout_Last'Image);
      end loop;
      return GNAT.SHA256.Digest (Hash);
   end Identity;
end Market.Validation.Intraday.Windows;
