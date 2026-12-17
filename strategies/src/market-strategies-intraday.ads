--  SPDX-License-Identifier: Apache-2.0

with Market.Replay.Intraday;

package Market.Strategies.Intraday is
   --  Strategies on completed one-minute bars. The runner passes only the
   --  current simultaneous release, not a cursor, future coverage or digest.
   --  This limits framework inputs; it cannot isolate arbitrary Ada code.

   --  Caller-owned configuration and state. Serialize use of one instance;
   --  independent instances may operate on separate sessions concurrently.
   type Strategy is limited interface;

   --  Runner-owned, initially empty scratch space for one release callback.
   --  Strategies cannot create or copy it. Use Set_Target during that callback
   --  only; do not retain a reference.
   type Decision_Set (<>) is limited private;

   --  Propose Target for Slot and its exact seven-field Key. Obtain the pair
   --  from the supplied Batch. The slot must be selected and present in this
   --  evaluation release, with no previous proposal for it.
   --  @param Decisions Callback-owned scratch space to append to or invalidate.
   --  @param Slot One-based, stable replay series slot.
   --  @param Key Complete identity returned by Replay.Intraday.Key_At for Slot.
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
     (Self : in out Strategy; Batch : Replay.Intraday.Batch;
      Decisions : in out Decision_Set) is abstract;

   --  Clean up once per attempted Start, including partial initialization.
   --  @param Self Instance to finish, even after failure.
   --  @param Outcome Completed on exhaustion, Failed on an earlier exception.
   procedure Finish (Self : in out Strategy; Outcome : Run_Outcome) is abstract;

private
   --  The decisions of one strategy call, bound to the batch it saw.
   --  @field Input The batch the strategy decides on.
   --  @field Ceiling Largest allowed target.
   --  @field Items Proposals by slot.
   --  @field Count Number of proposals.
   --  @field Fault First rule broken, or `None`.
   type Decision_Set (Input : not null access constant Replay.Intraday.Batch) is limited record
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
end Market.Strategies.Intraday;
