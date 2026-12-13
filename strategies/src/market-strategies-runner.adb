--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

package body Market.Strategies.Runner is
   function Information (Batch : Decision_Batch) return Replay.Release is (Batch.Info);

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
      Field ("market-decisions-v1");
      Field (Trim (Batch.Info.Sequence'Image, Ada.Strings.Left));
      Field (Batch.Info.Available_At);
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
     (Self : in out Strategy'Class; Session : in out Replay.Session;
      Ceiling : Target_Quantity;
      Consume : not null access procedure (Batch : Decision_Batch))
   is
   begin
      Run (Self, Session, Ceiling, Consume, Before_Release => null);
   end Run;

   procedure Run
     (Self : in out Strategy'Class; Session : in out Replay.Session;
      Ceiling : Target_Quantity;
      Consume : not null access procedure (Batch : Decision_Batch);
      Before_Release : access procedure (Batch : Replay.Batch))
   is
   begin
      Run (Self, Session, Ceiling, Consume, Before_Release, Before_Completion => null);
   end Run;

   procedure Run
     (Self : in out Strategy'Class; Session : in out Replay.Session;
      Ceiling : Target_Quantity;
      Consume : not null access procedure (Batch : Decision_Batch);
      Before_Release : access procedure (Batch : Replay.Batch);
      Before_Completion : access procedure)
   is
   begin
      Run (Self, Session, Ceiling, Consume, Before_Release, Before_Completion, Dispatch_Release => null);
   end Run;

   --  The other overloads call this one with null hooks. Freshness is checked
   --  before Start, so a used session runs no strategy code. Each release goes
   --  through: advance, Before_Release, a new decision set with the ceiling,
   --  On_Release or Dispatch_Release, Check, and (for an evaluation release)
   --  a published copy. Check runs before anything is copied, so a set that
   --  broke a rule is never published, even partly. Start, the releases and
   --  Before_Completion share one handler, which calls Finish (Failed),
   --  ignores any exception from it, and re-raises the original. Finish
   --  (Completed) is outside that handler, so its own exception propagates
   --  without a second Finish.
   procedure Run
     (Self : in out Strategy'Class; Session : in out Replay.Session;
      Ceiling : Target_Quantity;
      Consume : not null access procedure (Batch : Decision_Batch);
      Before_Release : access procedure (Batch : Replay.Batch);
      Before_Completion : access procedure;
      Dispatch_Release : access procedure
        (Batch : Replay.Batch; Decisions : in out Decision_Set))
   is
      use type Replay.Phase;
   begin
      if Replay.Current (Session).Occurred then
         raise Session_Not_Fresh;
      end if;

      begin
         Start (Self);
         declare
            Batch : aliased Replay.Batch;
         begin
            while Replay.Has_Next (Session) loop
               Replay.Advance (Session, Batch);
               if Before_Release /= null then
                  Before_Release (Batch);
               end if;
               declare
                  Decisions : Decision_Set (Batch'Access);
                  Info      : constant Replay.Release := Replay.Information (Batch);
               begin
                  Decisions.Ceiling := Ceiling;
                  if Dispatch_Release = null then
                     On_Release (Self, Batch, Decisions);
                  else
                     Dispatch_Release (Batch, Decisions);
                  end if;
                  Check (Decisions);
                  if Info.Stage = Replay.Evaluation then
                     declare
                        Published : Decision_Batch (Decisions.Count);
                        Index     : Natural := 0;
                     begin
                        Published.Info := Info;
                        for Slot in 1 .. Replay.Series_Count (Batch) loop
                           if Decisions.Items (Slot).Present then
                              Index := Index + 1;
                              Published.Items (Index) :=
                                (Replay.Key_At (Batch, Slot), Decisions.Items (Slot).Target);
                           end if;
                        end loop;
                        Consume (Published);
                     end;
                  end if;
               end;
            end loop;
         end;
         if Before_Completion /= null then
            Before_Completion.all;
         end if;
      exception
         when others =>
            begin
               Finish (Self, Failed);
            exception
               when others => null; --  Preserve the original failure.
            end;
            raise;
      end;
      Finish (Self, Completed);
   end Run;
end Market.Strategies.Runner;
