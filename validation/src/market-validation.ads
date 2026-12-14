--  SPDX-License-Identifier: Apache-2.0

package Market.Validation is
   --  Offline chronological selection, independent out-of-sample runs and
   --  transaction-cost sensitivity experiments.

   --  Invalid window geometry or insufficient replay history.
   Invalid_Plan : exception;

   --  A fold, scenario-count, evaluation, cumulative workload or retained
   --  row ceiling would be exceeded.
   Limit_Exceeded : exception;
end Market.Validation;
