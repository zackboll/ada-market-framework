--  SPDX-License-Identifier: Apache-2.0

with Market.Bars;
with Market.Replay;
with Market.Storage;

package Market.Strategies is
   --  Dispatches statically linked, provider-independent strategy instances
   --  that turn completed-bar releases into bounded target positions. It does
   --  not execute, simulate or account for positions. See docs/strategies.md
   --  for the separate, compiled synthetic consumer.

   --  Provider-independent strategies are linked as ordinary Ada types. A
   --  concrete type owns its typed configuration and all mutable run state.
   --  Independent instances share no mutable framework state. Serialize all
   --  calls on any one instance; do not reenter it from a callback.
   type Strategy is limited interface;

   --  Exact decimal share quantity, distinct from traded volume. The signed
   --  type allows the decision validator to reject negative proposals. Uses
   --  the same 0.00000001-share grid and magnitude limit as Bars.Volume.
   type Quantity is new Bars.Volume;

   --  A long-only desired position. Zero requests flat; omission leaves the
   --  prior target unchanged. Neither is an order, fill, or holding.
   subtype Target_Quantity is Quantity range 0.0 .. Quantity'Last;

   --  At most this many intentions and at most one per selected series in a
   --  release. Replay.Max_Series bounds the selected series.
   Max_Intentions : constant := 32;

   --  A proposal failed validation. The entire release is rejected even if
   --  the strategy catches this exception and returns normally.
   Invalid_Decision : exception;

   --  Runner-owned, initially empty scratch space for one release callback.
   --  Strategies cannot create or copy it. Use Set_Target during that callback
   --  only; do not retain a reference.
   type Decision_Set (<>) is limited private;

   --  Propose Target for Slot and its exact seven-field Key. Obtain the pair
   --  from the supplied Batch. The slot must be selected and present in this
   --  evaluation release, with no previous proposal for it.
   --  @param Decisions Callback-owned scratch space to append to or invalidate.
   --  @param Slot One-based, stable replay series slot.
   --  @param Key Complete identity returned by Replay.Key_At for Slot.
   --  @param Target Exact shares from zero through the inclusive run ceiling.
   --  @exception Invalid_Decision Invalid context, warm-up, unselected slot,
   --  mismatched key, absent bar, out-of-range quantity, duplicate or full set.
   --  Retains the first fault and rejects the entire release.
   procedure Set_Target
     (Decisions : in out Decision_Set; Slot : Integer; Key : Storage.Series;
      Target : Quantity);

   --  Initialize all run state from the instance's configuration, including
   --  when reusing an instance after failure. See Runner.Run for sequencing.
   --  @param Self Instance whose configuration supplies the initial state.
   procedure Start (Self : in out Strategy) is abstract;

   --  Called once per entire chronological batch, even if all observations
   --  are absent. Read availability before accessing a bar. Use warm-up to
   --  update state only; the runner rejects any warm-up proposal and does not
   --  reseed at evaluation. Batch has no future observations or cursor. This
   --  is an API causality boundary, not a sandbox for arbitrary Ada code.
   --  @param Self Instance receiving the release and owning any retained state.
   --  @param Batch Current release with stable full-key slots, original bars
   --  and labels, presence flags, sequence, UTC availability and phase.
   --  @param Decisions Empty set scoped to this callback; use Set_Target.
   procedure On_Release
     (Self : in out Strategy; Batch : Replay.Batch;
      Decisions : in out Decision_Set) is abstract;

   --  Outcome of processing before Finish; Finish can itself fail.
   type Run_Outcome is
     ( --  Processing reached the end of replay without an exception.
      Completed,
      --  Initialization, release processing or delivery raised an exception.
      Failed);

   --  Called once per attempted Start, even if Start itself raised; cleanup
   --  must tolerate partially initialized state. On failure this hook cannot
   --  mask the original exception. No rollback or callback retry is implied.
   --  @param Self Instance to clean up or complete.
   --  @param Outcome Result before this final callback.
   procedure Finish (Self : in out Strategy; Outcome : Run_Outcome) is abstract;

private
   --  The target proposed for one series slot in this release, if any.
   --  @field Present A target was set.
   --  @field Target The proposed target quantity.
   type Proposal (Present : Boolean := False) is record
      case Present is
         when True => Target : Target_Quantity;
         when False => null;
      end case;
   end record;
   --  Proposals by series slot of the batch.
   type Proposals is array (1 .. Replay.Max_Series) of Proposal;

   --  The first rule a strategy broke while proposing targets. Once set,
   --  it is never cleared for the set.
   --  @enum None No rule broken.
   --  @enum No_Release The batch carries no release.
   --  @enum Warm_Up_Target A target was proposed during warm-up.
   --  @enum Unknown_Slot The slot is outside the batch.
   --  @enum Key_Mismatch The key differs from the batch's key for the slot.
   --  @enum Missing_Observation The slot has no observation in this batch.
   --  @enum Negative_Target The target is negative.
   --  @enum Above_Ceiling The target exceeds the ceiling.
   --  @enum Duplicate_Target The slot already has a target.
   --  @enum Too_Many_Targets More than `Max_Intentions` targets.
   type Decision_Fault is
     (None, No_Release, Warm_Up_Target, Unknown_Slot, Key_Mismatch,
      Missing_Observation, Negative_Target, Above_Ceiling, Duplicate_Target,
      Too_Many_Targets);
   --  The decisions of one strategy call, bound to the batch it saw.
   --  @field Input The batch the strategy decides on.
   --  @field Ceiling Largest allowed target.
   --  @field Items Proposals by slot.
   --  @field Count Number of proposals.
   --  @field Fault First rule broken, or `None`.
   type Decision_Set (Input : not null access constant Replay.Batch) is limited record
      Ceiling : Target_Quantity;
      Items   : Proposals;
      Count   : Natural range 0 .. Max_Intentions := 0;
      Fault   : Decision_Fault := None;
   end record;

   --  `Set_Target` calls this before and after recording a target, and
   --  the runner calls it before using the set: a strategy that catches
   --  the first `Invalid_Decision` can neither continue with, nor return,
   --  a set that broke a rule.
   --  @param Decisions Set to check.
   --  @exception Invalid_Decision The set has a fault; the message is the
   --    `Decision_Fault` literal.
   procedure Check (Decisions : Decision_Set);
   --  Reject a poisoned set, even if the strategy suppressed the first raise.
end Market.Strategies;
