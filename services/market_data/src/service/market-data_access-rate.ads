--  SPDX-License-Identifier: Apache-2.0

with Interfaces;

package Market.Data_Access.Rate is
   Limited_Rate : exception;
   subtype Tick is Interfaces.Integer_64;
   function Now return Tick;
   function Available (State : String; Limit : Positive) return Boolean;
   procedure Reserve (State : String; Limit : Positive; Until_Tick : Tick);
   procedure Finish (State : String);
end Market.Data_Access.Rate;