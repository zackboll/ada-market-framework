--  SPDX-License-Identifier: Apache-2.0

with GNAT.SHA256;
with Market.Backtest.Portfolios;
with Market.Replay;
with Market.Validation.Training; use Market.Validation.Training;

package body Market.Validation.Stability is
   package O renames Optimization;
   package P renames Backtest.Portfolios;
   package H renames GNAT.SHA256;
   subtype Real is Perf.Ratio;
   use type Real, A.Selection_Kind, A.Value_Kind, Reset.Fold_Status, Backtest.Session_Opening;

   function Geometry (List : A.Selection) return O.Digest is
      Hash : H.Context := H.Initial_Context;
      Grid : constant O.Grid := A.Grid_Of (List);
      Shape : constant O.Extents := O.Shape_Of (Grid);
   begin
      Frame (Hash, "market-stability-last-axis-fastest-v1");
      Frame (Hash, Shape'Length'Image);
      for Axis in Shape'Range loop
         Frame (Hash, Shape (Axis)'Image);
         for I in 0 .. Shape (Axis) loop
            Frame (Hash, A.Axis_Field (List, Axis, I));
         end loop;
      end loop;
      for I in 1 .. O.Count (Grid) loop
         Frame (Hash, A.Parameter_At (List, I));
      end loop;
      return H.Digest (Hash);
   end Geometry;

   function Edge (Left, Right : A.Selection; Same : Boolean; K : Positive) return Transition is
      L : constant Natural := Natural'Min (K, A.Count (Left));
      R : constant Natural := Natural'Min (K, A.Count (Right));
   begin
      if A.Method (Left) /= A.Lexicographic or A.Method (Right) /= A.Lexicographic then
         raise A.Invalid_Configuration;
      elsif L = 0 or R = 0 then
         return (others => <>);
      end if;
      declare
         Old : constant Positive := A.Ordinal_At (Left, 1);
         Newer : constant Positive := A.Ordinal_At (Right, 1);
         Before : constant String := A.Parameter_At (Left, Old);
         After : constant String := A.Parameter_At (Right, Newer);
      begin
         return T : Transition do
            T.Status := Incompatible;
            T.Changed := Before /= After;
            if Same and then Before /= "" and then After /= "" then
               T.Status := Comparable;
               T.Decision := A.Status_At (Right, Old);
               declare
                  Grid : constant O.Grid := A.Grid_Of (Left);
                  X : constant O.Coordinates := O.At_Ordinal (Grid, Old);
                  Y : constant O.Coordinates := O.At_Ordinal (Grid, Newer);
                  In_Top : array (1 .. O.Count (Grid)) of Boolean := [others => False];
               begin
                  for Axis in X'Range loop
                     declare
                        Steps : constant Natural := abs (X (Axis) - Y (Axis));
                     begin
                        T.Axes := T.Axes + Boolean'Pos (Steps > 0);
                        T.Manhattan := T.Manhattan + Steps;
                        T.Maximum := Natural'Max (T.Maximum, Steps);
                     end;
                  end loop;
                  for I in 1 .. L loop
                     In_Top (A.Ordinal_At (Left, I)) := True;
                  end loop;
                  for I in 1 .. A.Count (Right) loop
                     declare
                        J : constant Positive := A.Ordinal_At (Right, I);
                     begin
                        if J = Old then
                           T.Rank := I;
                        end if;
                        if A.Eligible (A.Status_At (Left, J)) then
                           T.Shared := T.Shared + 1;
                        end if;
                        if I <= R and then In_Top (J) then
                           T.Overlap := T.Overlap + 1;
                        end if;
                     end;
                  end loop;
                  T.Fraction := (True, Real (T.Overlap) / Real (Natural'Min (L, R)));
                  T.Jaccard := (True, Real (T.Overlap) / Real (L + R - T.Overlap));
               end;
            end if;
         end return;
      end;
   end Edge;

   function Compare (Left, Right : A.Selection; K : Positive; Max_Rows : Natural) return Transition is
   begin
      if O.Count (A.Grid_Of (Left)) + O.Count (A.Grid_Of (Right)) > Max_Rows then
         raise Limit_Exceeded;
      end if;
      return Edge (Left, Right, Geometry (Left) = Geometry (Right), K);
   end Compare;

   function Frequency_At (Item : Report; Index, Axis, Value : Positive) return Value_Count is
      Base : Fold renames Item.Rows (Index);
      Last : constant Natural := O.Shape_Of (A.Grid_Of (Base.Ranking)) (Axis);
   begin
      if Value > Last then
         raise Constraint_Error;
      end if;
      return Counts : Value_Count do
         for F of Item.Rows loop
            if F.Selected and then F.Grid_ID = Base.Grid_ID then
               declare
                  V : constant Positive := O.At_Ordinal (A.Grid_Of (F.Ranking), F.Winner.Ordinal) (Axis);
               begin
                  Counts.Selections := Counts.Selections + 1;
                  Counts.Matches := Counts.Matches + Boolean'Pos (V = Value);
                  Counts.Endpoints := Counts.Endpoints + Boolean'Pos (V = 1 or V = Last);
               end;
            end if;
         end loop;
      end return;
   end Frequency_At;

   function Subtract (X, Y : A.Metric_Value) return Difference is
   begin
      if X.Kind /= Y.Kind then
         return (Kind => A.Absent);
      end if;
      case X.Kind is
         when A.Absent => return (Kind => A.Absent);
         when A.Monetary => return (A.Monetary, Wide (X.Amount) - Wide (Y.Amount));
         when A.Counter => return (A.Counter, X.Number - Y.Number);
         when A.Approximate =>
            declare
               Diff : constant Real := X.Ratio - Y.Ratio;
            begin
               if not Diff'Valid then
                  raise A.Invalid_Metric;
               end if;
               return (A.Approximate, Diff);
            end;
      end case;
   end Subtract;

   procedure Diagnose (F : in out Fold; Rules : Policy) is
      Winner : constant Positive := F.Winner.Ordinal;
      Grid : constant O.Grid := A.Grid_Of (F.Ranking);
      Position : constant O.Coordinates := O.At_Ordinal (Grid, Winner);
      Base : constant A.Assessment := A.Assessed (F.Ranking);
   begin
      if Winner /= A.Ordinal_At (F.Ranking, 1) then
         raise Program_Error with "training winner mismatch";
      end if;
      for I in 1 .. F.Eligible loop
         declare
            J : constant Positive := A.Ordinal_At (F.Ranking, I);
         begin
            if I <= Rules.K then
               F.Top.Append (J);
            end if;
            if A.Objectives_Equal (F.Ranking, Winner, J) then
               F.Tied := F.Tied + 1;
            end if;
         end;
      end loop;
      F.Local := A.Neighborhood (Base, Winner, Rules.Target, Rules.Threshold);
      if F.Eligible > 1 then
         F.Runner := A.Value_At (F.Ranking, A.Ordinal_At (F.Ranking, 2), Rules.Target.Name);
         F.Gap := Subtract (F.Local.Center_Cell.Value, F.Runner);
      end if;
      if Rules.Axis > Position'Length or Rules.Second > Position'Length then
         raise A.Invalid_Configuration;
      end if;
      if Rules.Axis /= 0 then
         F.Line.Replace_Element (A.Along (Base, Winner, Rules.Axis, Rules.Target.Name));
      end if;
      if Rules.Second /= 0 then
         declare
            Fixed : O.Coordinates (1 .. Position'Length - 2);
            N : Natural := 0;
         begin
            for I in Position'Range loop
               if I /= Rules.Axis and I /= Rules.Second then
                  N := N + 1;
                  Fixed (N) := Position (I);
               end if;
            end loop;
            F.Plane.Replace_Element (A.Slice (Base, Rules.Axis, Rules.Second, Fixed, Rules.Target.Name));
         end;
      end if;
   end Diagnose;

   function Build
     (Parent : O.Digest; N : Natural; Rules : Policy; Budget : Limits;
      Size : not null access function (I : Positive) return Natural;
      Read : not null access function (I : Positive) return Fold;
      Clock : access constant Regimes.Timeline := null) return Report
   is
      Remaining : Natural := Budget.Candidates;
      Queries : constant Positive := 1 + Boolean'Pos (Rules.Axis /= 0) + Boolean'Pos (Rules.Second /= 0);
      Run, Session : Natural := 0;
      Hash : H.Context := H.Initial_Context;
   begin
      if N > Budget.Folds or N - 1 > Budget.Transitions or N > Budget.Queries / Queries then
         raise Limit_Exceeded;
      end if;
      for I in 1 .. N loop
         declare
            Raw : constant Natural := Size (I);
         begin
            if Raw > Remaining then
               raise Limit_Exceeded;
            end if;
            Remaining := Remaining - Raw;
         end;
      end loop;
      if Rules.Threshold.Kind /= A.Kind_Of (Rules.Target.Name) or Rules.Axis > O.Max_Axes
        or (Rules.Second /= 0 and (Rules.Axis = 0 or Rules.Axis = Rules.Second or Rules.Second > O.Max_Axes))
      then
         raise A.Invalid_Configuration;
      elsif Rules.Threshold.Kind = A.Approximate and then not Rules.Threshold.Ratio'Valid then
         raise A.Invalid_Metric;
      end if;
      Frame (Hash, "market-parameter-stability-v1");
      Frame (Hash, Parent);
      Frame (Hash, Rules.K'Image);
      Frame (Hash, Rules.Target.Name'Image);
      Frame (Hash, Rules.Target.Prefer'Image);
      Metric_Field (Hash, Rules.Threshold);
      Frame (Hash, Rules.Axis'Image);
      Frame (Hash, Rules.Second'Image);
      if Clock /= null then
         Frame (Hash, Regimes.Identity (Clock.all));
      end if;
      return R : Report do
         R.Parent := Parent;
         R.Rules := Rules;
         R.Has_Clock := Clock /= null;
         R.Scheduled := N;
         R.Rows.Reserve_Capacity (Ada.Containers.Count_Type (N));
         for I in 1 .. N loop
            R.Rows.Append (Read (I));
            declare
               F : Fold renames R.Rows (I);
               T : Transition;
            begin
               F.Grid_ID := Geometry (F.Ranking);
               F.Executed := F.Raw - F.Excluded;
               F.Eligible := A.Count (F.Ranking);
               Frame (Hash, F.Grid_ID);
               Frame (Hash, F.Selection_ID);
               if I > 1 then
                  declare
                     Prior : Fold renames R.Rows (I - 1);
                  begin
                     T := Edge (Prior.Ranking, F.Ranking, Prior.Grid_ID = F.Grid_ID, Rules.K);
                  end;
                  R.Edges.Append (T);
               end if;
               if F.Selected then
                  Diagnose (F, Rules);
                  if Clock /= null then
                     for J in F.Window.Testing.First.Sequence .. F.Window.Testing.Last.Sequence loop
                        Session := Session + 1;
                        declare
                           Label : constant Regimes.Regime := Regimes.Row (Clock.all, Session).Label;
                        begin
                           F.Composition (Label) := F.Composition (Label) + 1;
                        end;
                     end loop;
                  end if;
                  R.Selected := R.Selected + 1;
                  declare
                     Key : constant O.Digest := F.Winner.Parameter_ID;
                     Total : constant Positive := (if R.Frequency.Contains (Key) then R.Frequency (Key) + 1 else 1);
                  begin
                     Frame (Hash, Key);
                     R.Frequency.Include (Key, Total);
                     R.Mode_Count := Natural'Max (Total, R.Mode_Count);
                  end;
                  if T.Status /= Gap then
                     R.Adjacent := R.Adjacent + 1;
                     R.Changes := R.Changes + Boolean'Pos (T.Changed);
                  end if;
                  Run := (if T.Changed then 1 else Run + 1);
                  R.Longest := Natural'Max (Run, R.Longest);
               else
                  Run := 0;
                  R.Missing := R.Missing + 1;
               end if;
            end;
         end loop;
         R.Distinct := Natural (R.Frequency.Length);
         if R.Adjacent > 0 then
            R.Change_Rate := (True, Real (R.Changes) / Real (R.Adjacent));
         end if;
         R.ID := H.Digest (Hash);
      end return;
   end Build;

   function Describe (Item : Reset.Result; Rules : Policy; Budget : Limits) return Report is
      function Size (I : Positive) return Natural is (Reset.Raw_Count (Item, I));
      function Read (I : Positive) return Fold is
         F : constant Reset.Fold_Report := Reset.Fold_At (Item, I);
      begin
         return Row : Fold (F.Status = Reset.Evaluated) do
            Row.Window := F.Window;
            Row.Raw := F.Candidates;
            Row.Excluded := F.Excluded;
            Row.Selection_ID := F.Selection_ID;
            Row.Ranking := F.Ranking;
            if Row.Selected then
               Row.Winner := F.Runs.Selected;
               Row.Held_Out := F.Runs.Testing;
               Row.Profit := F.Runs.Testing.Report.Metrics.Net_Profit;
               Row.Change := (True, F.Runs.Testing.Report.Metrics.Total_Return);
            end if;
         end return;
      end Read;
   begin
      return Build (Reset.Identity (Item), Reset.Count (Item), Rules, Budget, Size'Access, Read'Access);
   end Describe;

   function Describe (Item : Funded.Result; Rules : Policy; Budget : Limits;
                      Clock : access constant Regimes.Timeline := null) return Report is
      function Size (I : Positive) return Natural is (Funded.Raw_Count (Item, I));
      function Read (I : Positive) return Fold is
         F : constant Funded.Fold_Report := Funded.Fold_At (Item, I);
      begin
         return Row : Fold (True) do
            Row.Window := F.Window;
            Row.Raw := F.Candidates;
            Row.Excluded := F.Excluded;
            Row.Selection_ID := F.Selection_ID;
            Row.Ranking := F.Ranking;
            Row.Winner := F.Selected;
            Row.Profit := F.Equity_Change;
            Row.Change := F.Period_Return;
         end return;
      end Read;
      procedure Align (Ledger : P.Result) is
         N : constant Natural := P.Release_Count (Ledger, Replay.Evaluation);
      begin
         if N > Budget.Evaluation then
            raise Limit_Exceeded;
         elsif N /= Regimes.Count (Clock.all) then
            raise Regimes.Invalid_Reference;
         end if;
         for I in 1 .. N loop
            declare
               V : constant P.Valuation := P.Valuation_At (Ledger, I);
               C : constant Regimes.Classification := Regimes.Row (Clock.all, I);
            begin
               if V.Day /= C.Session.Day or V.At_Time /= C.Session.Eligible_UTC or
                 P.Session_At (Ledger, V.Sequence).Opening /= C.Opening
               then
                  raise Regimes.Invalid_Reference;
               end if;
            end;
         end loop;
      end Align;
   begin
      if Clock /= null then
         Funded.Visit_Portfolio (Item, Align'Access);
      end if;
      return Build (Funded.Identity (Item), Funded.Count (Item), Rules, Budget, Size'Access, Read'Access, Clock);
   end Describe;
end Market.Validation.Stability;
