--  SPDX-License-Identifier: Apache-2.0
separate (Minute_Portfolio_Probe)
procedure Recommend (Batch : M.Batch; Account : X.Account_Snapshot; Decisions : in out I.Decision_Set) is
   use type A.Allocation_Row, A.Commitments, A.Assessment;
   N : constant Positive := M.Information (Batch).Sequence;
   Width : constant Positive := M.Series_Count (Batch);
   Requests : A.Request_List (3 .. Width + 2);
   Last : Natural := 2;
   Started : Time;
   procedure Add (J : Positive; Q : S.Quantity; Rank : Natural) is
   begin
      Last := Last + 1;
      Requests (Last) := (J, M.Key_At (Batch, J), Q, Rank);
   end Add;
begin
   if Mode = "assess" or not Benchmark then
      Started := Clock;
      declare
         Risk : constant A.Assessment := A.Assess (Account, Limits);
      begin
         Construction := Construction + (Clock - Started);
         Inline := Risk'Size / 8;
         if Benchmark then
            GNAT.SHA256.Update (Digest, A.Summary (Risk).Held_Exposure'Image);
            return;
         end if;
         Risks.Append (Risk);
      end;
   end if;
   for Slot in 1 .. Width loop
      declare
         J : constant Positive := (if Forward then Slot else Width + 1 - Slot);
      begin
         if Benchmark then
            if Mode /= "mixed" or else (N + J) mod 3 /= 0 then
               Add (J, (if N mod 4 = 0 then 0.0 else 2.0), (J + N) mod Width);
            end if;
         elsif Script (N, J) >= 0.0 then
            Add (J, Script (N, J), Ranks (N, J));
         end if;
      end;
   end loop;
   Started := Clock;
   declare
      Plan : constant A.Allocation_Plan := A.Plan (Account, Batch, Limits, Requests (3 .. Last));
   begin
      Construction := Construction + (Clock - Started);
      Inline := Plan'Size / 8;
      if not Benchmark or Mode = "keep" then
         Plans.Append (Plan);
      end if;
      if not Benchmark then
         for K in 3 .. (Last + 2) / 2 loop
            declare
               Other : constant Positive := Last + 3 - K;
               Temp : constant A.Request := Requests (K);
            begin
               Requests (K) := Requests (Other);
               Requests (Other) := Temp;
            end;
         end loop;
         declare
            Again : constant A.Allocation_Plan := A.Plan (Account, Batch, Limits, Requests (3 .. Last));
         begin
            if A.Before (Plan) /= A.Before (Again) or A.Projected (Plan) /= A.Projected (Again)
              or (for some J in 1 .. Width => A.Allocation_At (Plan, J) /= A.Allocation_At (Again, J)) then
               raise Program_Error with "permutation";
            end if;
         end;
         Allocation_Evidence (Account, Risks.Last_Element, Plan);
      else
         GNAT.SHA256.Update (Digest, A.Projected (Plan).Exposure'Image & A.Projected (Plan).Purchase_Cost'Image);
      end if;
      for J in 1 .. Width loop
         declare
            R : constant A.Allocation_Row := A.Allocation_At (Plan, J);
         begin
            if R.Publish.Present then
               if not M.Available (Batch, J) then
                  raise Program_Error with "published absent slot";
               elsif Market.Replay."=" (M.Information (Batch).Stage, Market.Replay.Warm_Up) then
                  raise Program_Error with "published warm-up";
               end if;
               I.Set_Target (Decisions, J, R.Original.Mark.Key, R.Publish.Shares);
            end if;
            if Benchmark then
               GNAT.SHA256.Update (Digest, R.Outcome'Image & R.Estimated_Cost'Image);
            end if;
         end;
      end loop;
   end;
end Recommend;
