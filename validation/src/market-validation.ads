--  SPDX-License-Identifier: Apache-2.0

package Market.Validation is
   --  Offline chronological validation of parameter selection on supplied
   --  replays. Intraday validates minute sessions: its Windows child plans
   --  folds, its Holdouts child selects once, and Walk_Forward and
   --  Continuous below Holdouts select per fold. For daily replays
   --  Windows plans the folds. Walk_Forward selects on training
   --  history only and evaluates each frozen winner with fresh capital;
   --  Continuous carries one funded portfolio across folds; Benchmarks
   --  compares a completed continuous validation with one continuously funded
   --  passive simulation; Sensitivity repeats a validation under explicit
   --  cost scenarios. Statistics and its children analyze and resample
   --  completed equity evidence without rerunning strategies. Analysis,
   --  Continuous.Analysis and Sensitivity.Analysis describe completed results.
   --  Stability compares retained training evidence; Regimes and its Analysis
   --  child classify pre-opening conditions and attribute completed portfolios.
   --  Intraday.Stability does the same training comparison for minute folds.

   --  Invalid window geometry or insufficient replay history.
   Invalid_Plan : exception;

   --  A fold, scenario-count, evaluation, cumulative workload or retained
   --  row ceiling would be exceeded.
   Limit_Exceeded : exception;
end Market.Validation;
