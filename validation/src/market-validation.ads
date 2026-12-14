--  SPDX-License-Identifier: Apache-2.0

package Market.Validation is
   --  Offline chronological selection with independent or continuous-capital evaluation.

   --  Invalid window geometry or insufficient replay history.
   Invalid_Plan : exception;

   --  A fold, cumulative workload or retained row ceiling would be exceeded.
   Limit_Exceeded : exception;
end Market.Validation;
