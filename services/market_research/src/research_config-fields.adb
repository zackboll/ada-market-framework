--  SPDX-License-Identifier: Apache-2.0

with Market.Backtest.Money;
with Market.Bars;
with Market.Indicators;

package body Research_Config.Fields is
   package M renames BT.Money;
   package S renames Market.Strategies;
   package I renames Market.Indicators;
   use type J.Kind, M.Amount, S.Quantity, I.Value;

   procedure Shape (Node : J.Node_Count; Kind : J.Kind; First, Last : Natural) is
   begin
      if J.Kind_Of (Doc, Node) /= Kind or else J.Child_Count (Doc, Node) not in First .. Last then
         raise Invalid_Config;
      end if;
   end Shape;

   function Field (Node : J.Node_Count; Key : Sparrow.UTF8_String) return J.Node_Count is
      Result : constant J.Node_Count := J.Member (Doc, Node, Key);
   begin
      if Result = J.No_Node then
         raise Invalid_Config;
      end if;
      return Result;
   end Field;

   function Text (Node : J.Node_Count; Key : Sparrow.UTF8_String) return String is
      Item : constant J.Node_Count := Field (Node, Key);
   begin
      if J.Kind_Of (Doc, Item) /= J.String_Kind then
         raise Invalid_Config;
      end if;
      return String (J.Value (Doc, Item));
   end Text;

   function Number (Node : J.Node_Count; Key : Sparrow.UTF8_String) return Natural is
      Value : Long_Long_Integer;
      Valid : Boolean;
   begin
      J.Get_Integer (Doc, Field (Node, Key), Value, Valid);
      if not Valid then
         raise Invalid_Config;
      end if;
      return Natural (Value);
   end Number;

   function Exact (Node : J.Node_Count; Key : Sparrow.UTF8_String) return M.Amount is
      Value : constant String := Text (Node, Key);
      Amount : constant M.Amount := M.Parse (Value);
   begin
      if Amount < 0 or else M.Image (Amount) /= Value then
         raise Invalid_Config;
      end if;
      return Amount;
   end Exact;

   function Shares (Node : J.Node_Count; Key : Sparrow.UTF8_String) return S.Target_Quantity is
      Ticks : constant M.Amount := Exact (Node, Key);
   begin
      --  Divide on a fixed-point grid, never through a float.
      return S.Quantity'Fixed_Value (Long_Long_Integer (Ticks));
   end Shares;

   function Threshold (Node : J.Node_Count; Key : Sparrow.UTF8_String) return I.Value is
      Item : constant J.Node_Count := Field (Node, Key);
      Value : constant String := String (J.Value (Doc, Item));
   begin
      if J.Kind_Of (Doc, Item) /= (if Web then J.String_Kind else J.Number_Kind) or else Value'Length > 12 then
         raise Invalid_Config;
      end if;
      --  Decimal numeric thresholds, up to eight fractional places.
      declare
         Ticks : constant M.Amount := M.Parse (Value);
      begin
         if Ticks not in 0 .. 10_000_000_000 or else (Web and then M.Image (Ticks) /= Value) then
            raise Invalid_Config;
         end if;
         return I.Value'Value (M.Image (Ticks));
      end;
   end Threshold;

   function Strategy (Node : J.Node_Count; Ceiling : S.Target_Quantity) return Rule is
      Kind : constant String := Text (Node, "type");
      Params : constant J.Node_Count := Field (Node, "parameters");
      Target : S.Target_Quantity;
   begin
      Shape (Node, J.Object_Kind, 2, 2);
      if Kind = "cash" then
         Shape (Params, J.Object_Kind, 0, 0);
         return (Kind => Cash);
      end if;
      Target := Shares (Params, "target_shares");
      if Target > Ceiling then
         raise Invalid_Config;
      end if;
      if Kind = "buy_hold" then
         Shape (Params, J.Object_Kind, 1, 1);
         return (Buy_Hold, (Long_Target => Target));
      elsif Kind = "dual_sma" then
         Shape (Params, J.Object_Kind, 3, 3);
         declare
            Fast : constant I.Period_Type := Number (Params, "fast_period");
            Slow : constant I.Period_Type := Number (Params, "slow_period");
         begin
            if Fast >= Slow then
               raise Invalid_Config;
            end if;
            return (Dual_SMA, (Fast, Slow, Target));
         end;
      elsif Kind = "rsi" then
         Shape (Params, J.Object_Kind, 4, 4);
         declare
            Entry_Level : constant I.Value := Threshold (Params, "entry_threshold");
            Exit_Level : constant I.Value := Threshold (Params, "exit_threshold");
         begin
            if Entry_Level >= Exit_Level then
               raise Invalid_Config;
            end if;
            return (RSI, (Number (Params, "period"), Entry_Level, Exit_Level, Target));
         end;
      end if;
      raise Invalid_Config;
   end Strategy;

   function Series_Key (Node : J.Node_Count) return Market.Storage.Series is
      package B renames Market.Bars;
      use U;
   begin
      Shape (Node, J.Object_Kind, 7, 7);
      return Result : constant Market.Storage.Series :=
        (B.Parse_Source (Text (Node, "provider")), To_Unbounded_String (Text (Node, "symbol")),
         B.Parse_Feed (Text (Node, "feed")), B.Parse_Adjustment (Text (Node, "adjustment")),
         To_Unbounded_String (Text (Node, "timeframe")), To_Unbounded_String (Text (Node, "currency")),
         To_Unbounded_String (Text (Node, "asof")))
      do
         Market.Storage.Validate (Result);
      end return;
   end Series_Key;
end Research_Config.Fields;
