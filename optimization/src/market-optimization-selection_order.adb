--  SPDX-License-Identifier: Apache-2.0

package body Market.Optimization.Selection_Order is

   --  The first unequal objective decides; a complete tie falls back to the
   --  raw ordinal, so equal tuples keep ascending ordinal order.
   function Ahead (Left, Right : Positive) return Boolean is
   begin
      for Objective in 1 .. Width loop
         declare
            Order : constant Integer := Prefer (Left, Right, Objective);
         begin
            if Order /= 0 then
               return Order < 0;
            end if;
         end;
      end loop;
      return Left < Right;
   end Ahead;

   procedure Sort (List : in out Position_List) is
      Buffer : Position_List (List'Range);

      procedure Merge_Sort (First, Last : Positive) is
         Mid : constant Positive := First + (Last - First) / 2;
         Left : Positive := First;
         Right : Positive := Mid + 1;
      begin
         if First = Last then
            return;
         end if;
         Merge_Sort (First, Mid);
         Merge_Sort (Mid + 1, Last);
         for Position in First .. Last loop
            if Right > Last or else (Left <= Mid and then Ahead (List (Left), List (Right))) then
               Buffer (Position) := List (Left);
               Left := Left + 1;
            else
               Buffer (Position) := List (Right);
               Right := Right + 1;
            end if;
         end loop;
         List (First .. Last) := Buffer (First .. Last);
      end Merge_Sort;
   begin
      if List'Length > 1 then
         Merge_Sort (List'First, List'Last);
      end if;
   end Sort;

   --  Every pair is compared at most once. When a later row dominates an
   --  earlier one, the earlier row stops scanning: strict dominance is
   --  transitive, and an undominated dominator (which always exists in a
   --  finite strict partial order) either scans every later row itself or is
   --  later than the dominated row, whose own scan reaches it. So every
   --  dominated row is marked and no undominated row is.
   procedure Front (List : Position_List; Kept : out Flags) is
      Dominated : Flags (List'Range) := [others => False];
   begin
      if Kept'Length /= List'Length then
         raise Constraint_Error with "frontier_length";
      end if;
      for Left in List'Range loop
         if not Dominated (Left) then
            for Right in Left + 1 .. List'Last loop
               if not Dominated (Right) then
                  declare
                     Left_Better, Right_Better : Boolean := False;
                  begin
                     for Objective in 1 .. Width loop
                        declare
                           Order : constant Integer := Prefer (List (Left), List (Right), Objective);
                        begin
                           if Order < 0 then
                              Left_Better := True;
                           elsif Order > 0 then
                              Right_Better := True;
                           end if;
                        end;
                        exit when Left_Better and Right_Better;
                     end loop;
                     if Left_Better and not Right_Better then
                        Dominated (Right) := True;
                     elsif Right_Better and not Left_Better then
                        Dominated (Left) := True;
                        exit;
                     end if;
                  end;
               end if;
            end loop;
         end if;
      end loop;
      for Index in List'Range loop
         Kept (Kept'First + (Index - List'First)) := not Dominated (Index);
      end loop;
   end Front;
end Market.Optimization.Selection_Order;
