--  SPDX-License-Identifier: Apache-2.0

package Market.Backtest.Money is
   --  Exact USD arithmetic on the eight-place monetary grid. No floating
   --  point enters the execution ledger.

   --  Signed count of 0.00000001 USD units, bounded to 37 coefficient digits.
   type Amount is range -(10 ** 37 - 1) .. 10 ** 37 - 1;

   --  Number of monetary quanta in one USD.
   Scale : constant := 10 ** 8;

   --  The text is malformed or outside the supported Amount range.
   Invalid_Amount : exception;

   --  Decode ASCII decimal text without rounding. No whitespace, exponent or
   --  leading plus sign; the fraction, if present, has one to eight digits.
   --  @param Text Signed or unsigned USD decimal, at most 39 characters.
   --  @return Exact amount on the monetary grid.
   --  @exception Invalid_Amount Text is malformed or out of range.
   function Parse (Text : String) return Amount;

   --  Encode a locale-independent USD decimal with exactly eight places.
   --  @param Value Amount to encode.
   --  @return ASCII decimal with a minus sign only for negative amounts.
   function Image (Value : Amount) return String;

   --  Multiply exact grid values and round once, to nearest with ties to even.
   --  @param Price Nonnegative USD price.
   --  @param Quantity Nonnegative shares.
   --  @return Rounded USD amount, possibly zero for a sub-grid product.
   --  @exception Constraint_Error Price is negative.
   function Notional (Price : Bars.Price; Quantity : Strategies.Target_Quantity) return Amount;

   --  Allocate weighted-average acquisition basis with ties to even.
   --  @param Basis Nonnegative remaining acquisition cost.
   --  @param Sold Quantity to release from Held.
   --  @param Held Positive share quantity before the sale.
   --  @return Rounded proportional basis, or all Basis for a full sale.
   --  @exception Constraint_Error Held is zero, Sold exceeds Held, or Basis is negative.
   function Released_Basis (Basis : Amount; Sold, Held : Strategies.Target_Quantity) return Amount;
end Market.Backtest.Money;