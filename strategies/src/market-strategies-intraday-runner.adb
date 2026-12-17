--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

package body Market.Strategies.Intraday.Runner is
   function Information (Batch : Decision_Batch) return Replay.Intraday.Release is (Batch.Info);

   function Intention_Count (Batch : Decision_Batch) return Natural is (Batch.Count);

   function Intention_At (Batch : Decision_Batch; Index : Positive) return Intention is
     (Batch.Items (Index));

   function Canonical_Image (Batch : Decision_Batch) return String is
      use Ada.Strings.Fixed;
      use Ada.Strings.Unbounded;
      Result : Unbounded_String;

      procedure Field (Value : String) is
      begin
         Append (Result, Trim (Value'Length'Image, Ada.Strings.Left));
         Append (Result, ':');
         Append (Result, Value);
      end Field;
   begin
      Field ("market-decisions-minute-v1");
      Field (Trim (Batch.Info.Sequence'Image, Ada.Strings.Left));
      Field (Batch.Info.Day);
      Field (Trim (Batch.Info.Interval_Index'Image, Ada.Strings.Left));
      Field (Batch.Info.Label);
      Field (Batch.Info.Available_At);
      Field (Batch.Info.Stage'Image);
      Field (Trim (Batch.Count'Image, Ada.Strings.Left));
      for Item of Batch.Items loop
         Field (Bars.Image (Item.Key.Provider));
         Field (To_String (Item.Key.Symbol));
         Field (Bars.Image (Item.Key.Feed));
         Field (Bars.Image (Item.Key.Adjustment));
         Field (To_String (Item.Key.Timeframe));
         Field (To_String (Item.Key.Currency));
         Field (To_String (Item.Key.Asof));
         Field (Trim (Item.Target'Image, Ada.Strings.Left));
      end loop;
      return To_String (Result);
   end Canonical_Image;

   procedure Run
     (Self : in out Strategy'Class; Session : in out Replay.Intraday.Session;
      Ceiling : Target_Quantity;
      Consume : not null access procedure (Batch : Decision_Batch))
   is
      use type Replay.Phase;
   begin
      if Replay.Intraday.Current (Session).Occurred then
         raise Session_Not_Fresh;
      end if;

      begin
         Start (Self);
         declare
            Batch : aliased Replay.Intraday.Batch;
         begin
            while Replay.Intraday.Has_Next (Session) loop
               Replay.Intraday.Advance (Session, Batch);
               --  Bind fresh scratch to just this advance. Do not derive a
               --  second clock or phase from the delayed availability.
               declare
                  Decisions : Decision_Set (Batch'Access);
                  Info : constant Replay.Intraday.Release := Replay.Intraday.Information (Batch);
               begin
                  Decisions.Ceiling := Ceiling;
                  On_Release (Self, Batch, Decisions);
                  --  Check even after a normal return: a caught proposal
                  --  error poisons the whole release. Copy only in slot order.
                  Check (Decisions);
                  if Info.Stage = Replay.Evaluation then
                     declare
                        Published : Decision_Batch (Decisions.Count);
                        Index     : Natural := 0;
                     begin
                        Published.Info := Info;
                        for Slot in 1 .. Replay.Intraday.Series_Count (Batch) loop
                           if Decisions.Items (Slot).Present then
                              Index := Index + 1;
                              Published.Items (Index) :=
                                (Replay.Intraday.Key_At (Batch, Slot), Decisions.Items (Slot).Target);
                           end if;
                        end loop;
                        Consume (Published);
                     end;
                  end if;
               end;
            end loop;
         end;
      exception
         when others =>
            begin
               Finish (Self, Failed);
            exception
               when others => null; --  Preserve the original failure.
            end;
            raise;
      end;
      --  Outside the failure handler: never retry a failing Finish.
      Finish (Self, Completed);
   end Run;
end Market.Strategies.Intraday.Runner;
