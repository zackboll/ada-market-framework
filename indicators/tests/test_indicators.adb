--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with Ada.Unchecked_Conversion;
with Interfaces;
with Indicator_Fixtures;

procedure Test_Indicators is
   use Indicator_Fixtures;
   use type I.Sample, I.Value, MACD.Reading, Bands.Reading;

   procedure Check (Condition : Boolean; Message : String) is
   begin
      if not Condition then
         raise Program_Error with Message;
      end if;
   end Check;

   generic
      type State is limited private;
      type Reading is private;
      with procedure Setup (Self : in out State; Period : Integer);
      with procedure Update (Self : in out State; Item : B.Bar);
      with function Current (Self : State) return Reading;
      with function Is_Ready (Self : State) return Boolean;
      with procedure Reset (Self : in out State);
      Name : String;
   procedure Stream_Contract;

   procedure Stream_Contract is
      Self, Control : State;
      First : constant B.Bar := Observation (10, 8.0, Source => B.Alpaca, Feed => B.IEX);
      Second : constant B.Bar := Observation (20, 12.0, Source => B.Alpaca, Feed => B.IEX);
      Third : constant B.Bar := Observation (60_000, 15.0, Source => B.Alpaca, Feed => B.IEX);
      Empty : Reading;
      Bad_Periods : constant array (1 .. 3) of Integer := (0, -1, I.Max_Period + 1);

      procedure Reject (Item : B.Bar) is
         Before : constant Reading := Current (Self);
      begin
         begin
            Update (Self, Item);
            raise Program_Error with Name & " accepted invalid stream";
         exception
            when I.Invalid_Stream => null;
         end;
         Check (Current (Self) = Before, Name & " rejected bar changed output");
      end Reject;
   begin
      Check (not Is_Ready (Self), Name & " default ready");
      Empty := Current (Self);
      begin
         Update (Self, First);
         raise Program_Error with Name & " accepted update before initialize";
      exception
         when I.Not_Initialized => null;
      end;
      begin
         Reset (Self);
         raise Program_Error with Name & " accepted reset before initialize";
      exception
         when I.Not_Initialized => null;
      end;
      Setup (Self, 2);
      Setup (Control, 2);
      Check (Current (Self) = Empty, Name & " initialized ready");
      Update (Self, First);
      Reject (First);
      Reject (Observation (9, 800.0, Source => B.Alpaca, Feed => B.IEX));
      Reject (Observation (20, 800.0, Symbol => "OTHER", Source => B.Alpaca, Feed => B.IEX));
      Reject (Observation (20, 800.0)); --  A valid source change also changes the feed.
      Reject (Observation (20, 800.0, Source => B.Alpaca, Feed => B.SIP));
      Reject (Observation (20, 800.0, Source => B.Alpaca, Feed => B.IEX, Adjustment => B.Split));
      Update (Self, Second);
      Update (Control, First);
      Update (Control, Second);
      Check (Current (Self) = Current (Control), Name & " rejected bar affected warm-up");
      Update (Self, Third);
      Update (Control, Third);
      Check (Is_Ready (Self) and then Current (Self) = Current (Control), Name & " gap reset state");
      Reject (Third);
      Reject (Observation (65_000, 800.0, Symbol => "OTHER"));
      for P of Bad_Periods loop
         begin
            Setup (Self, P);
            raise Program_Error with Name & " accepted invalid period";
         exception
            when I.Invalid_Parameter => null;
         end;
      end loop;
      declare
         Next : constant B.Bar := Observation (65_000, 42.0, Source => B.Alpaca, Feed => B.IEX);
      begin
         Update (Self, Next);
         Update (Control, Next);
         Check (Current (Self) = Current (Control), Name & " rejection changed internal state");
      end;
      Reset (Self);
      Check (not Is_Ready (Self) and then Current (Self) = Empty, Name & " reset retained result");
      Setup (Control, 2);
      for J in 1 .. 4 loop
         declare
            Item : constant B.Bar := Observation (J, B.Price (22 + J));
         begin
            Update (Self, Item);
            Update (Control, Item);
            Check (Current (Self) = Current (Control), Name & " reset differs from initialize");
         end;
      end loop;
      Setup (Self, 3);
      Check (Current (Self) = Empty, Name & " reinitialize retained result");
   end Stream_Contract;

   procedure Setup_MACD (Self : in out MACD.State; Period : Integer) is
   begin
      MACD.Initialize (Self, 1, Period, 2);
   end Setup_MACD;

   procedure Setup_Bands (Self : in out Bands.State; Period : Integer) is
   begin
      Bands.Initialize (Self, Period, 2.0);
   end Setup_Bands;

   procedure Test_SMA is new Stream_Contract
     (SMA.State, I.Sample, SMA.Initialize, SMA.Update, SMA.Current, SMA.Is_Ready, SMA.Reset, "SMA");
   procedure Test_EMA is new Stream_Contract
     (EMA.State, I.Sample, EMA.Initialize, EMA.Update, EMA.Current, EMA.Is_Ready, EMA.Reset, "EMA");
   procedure Test_RSI is new Stream_Contract
     (RSI.State, I.Sample, RSI.Initialize, RSI.Update, RSI.Current, RSI.Is_Ready, RSI.Reset, "RSI");
   procedure Test_MACD is new Stream_Contract
     (MACD.State, MACD.Reading, Setup_MACD, MACD.Update, MACD.Current, MACD.Is_Ready, MACD.Reset, "MACD");
   procedure Test_Bands is new Stream_Contract
     (Bands.State, Bands.Reading, Setup_Bands, Bands.Update, Bands.Current, Bands.Is_Ready, Bands.Reset, "Bollinger");
   procedure Test_ATR is new Stream_Contract
     (ATR.State, I.Sample, ATR.Initialize, ATR.Update, ATR.Current, ATR.Is_Ready, ATR.Reset, "ATR");

   procedure Check_Parameters is
      M : MACD.State;
      W : Bands.State;

      procedure Reject_MACD (F, S, G : Integer) is
      begin
         MACD.Initialize (M, F, S, G);
         raise Program_Error with "accepted invalid MACD parameters";
      exception
         when I.Invalid_Parameter => null;
      end Reject_MACD;

      procedure Reject_Multiplier (K : I.Value) is
      begin
         Bands.Initialize (W, 2, K);
         raise Program_Error with "accepted invalid Bollinger multiplier";
      exception
         when I.Invalid_Parameter => null;
      end Reject_Multiplier;

      function Binary64 is new Ada.Unchecked_Conversion (Interfaces.Unsigned_64, Long_Float);
   begin
      Reject_MACD (1, 1, 1);
      Reject_MACD (3, 2, 1);
      Reject_MACD (0, 2, 1);
      Reject_MACD (1, 2, 0);
      Reject_MACD (1, 2, I.Max_Period + 1);
      Reject_Multiplier (-1.0);
      Reject_Multiplier (0.0);
      if Long_Float'Machine_Mantissa = 53 and then Long_Float'Size = 64 then
         Reject_Multiplier (I.Value (Binary64 (16#7FF8_0000_0000_0000#)));
         Reject_Multiplier (I.Value (Binary64 (16#7FF0_0000_0000_0000#)));
      end if;
      Bands.Initialize (W, 2, I.Value'Last);
      Bands.Update (W, Observation (1, 1.0));
      begin
         Bands.Update (W, Observation (2, 9.0));
         raise Program_Error with "accepted overflowing Bollinger width";
      exception
         when I.Numerical_Error => null;
      end;
      Check (not Bands.Is_Ready (W), "Bollinger overflow changed readiness");
      Bands.Update (W, Observation (2, 1.0));
      Check (Bands.Current (W).Lower = 1.0, "overflow was not transactional");
      declare
         Before : constant Bands.Reading := Bands.Current (W);
      begin
         begin
            Bands.Update (W, Observation (3, 9.0));
            raise Program_Error with "accepted overflowing ready Bollinger update";
         exception
            when I.Numerical_Error => null;
         end;
         Check (Bands.Current (W) = Before, "overflow changed published bands");
         Bands.Update (W, Observation (3, 1.0));
         Check (Bands.Current (W).Lower = 1.0, "overflow replaced an existing ring entry");
      end;
   end Check_Parameters;

   procedure Check_Hand_Values is
      Self : Suite;
      B1 : constant B.Bar := Observation (1, 2.0, Spread => 1.0);
      B2 : constant B.Bar := Observation (2, 4.0);
      B3 : constant B.Bar := Observation (1_000, 3.0);
      B4 : constant B.Bar := Observation (1_001, 9.0);
      X : Snapshot;
   begin
      Initialize (Self, (2, 2, 2, 1, 2, 2, 2, 2), K => 4.0);
      Update (Self, B1);
      Update (Self, B2);
      X := Current (Self);
      Check (X.S.Amount = 3.0 and X.E.Amount = 3.0 and X.A.Amount = 2.0, "incorrect seed");
      Check (X.W.Middle = 3.0 and X.W.Upper = 7.0 and X.W.Lower = -1.0
             and X.W.Standard_Deviation = 1.0, "Bollinger population variance or signed lower");
      Check (MACD.Is_Ready (Self.M) and not MACD.Signal_Ready (Self.M) and X.M.Line.Amount = 1.0,
             "MACD line must be ready before signal");
      Check (not X.R.Ready, "RSI used closes rather than changes during warm-up");
      Update (Self, B3);
      X := Current (Self);
      Check (X.S.Amount = 3.5 and X.S.At_Time = B.Timestamp (B3), "SMA eviction/timestamp");
      Check (X.A.Amount = 1.5 and X.E.Amount = 3.0 and abs (X.R.Amount - 200.0 / 3.0) < 1.0E-13,
             "ATR/EMA recursion or RSI seed");
      Check (MACD.Signal_Ready (Self.M) and X.M.Line.Amount = 0.0 and X.M.Signal.Amount = 0.5
             and X.M.Histogram.Amount = -0.5, "MACD signal seed or histogram");
      Update (Self, B4);
      X := Current (Self);
      Check (X.E.Amount = 7.0 and X.A.Amount = 3.75, "EMA recursion or ATR price gap");
   end Check_Hand_Values;

   procedure Check_RSI_Flat_Tail is
      Self : RSI.State;
      Seed : I.Value;
   begin
      RSI.Initialize (Self, 2);
      RSI.Update (Self, Observation (1, 10.0));
      RSI.Update (Self, Observation (2, 12.0));
      RSI.Update (Self, Observation (3, 11.0));
      Seed := RSI.Current (Self).Amount;
      for J in 4 .. 25_000 loop
         RSI.Update (Self, Observation (J, 11.0));
         Check (RSI.Current (Self).Amount = Seed, "RSI ratio drifted on flat tail");
      end loop;
      RSI.Update (Self, Observation (25_001, 10.99999999));
      Check (RSI.Current (Self).Amount < 1.0E-18, "RSI did not decay across flat tail");
   end Check_RSI_Flat_Tail;

   procedure Check_Replay is
      Whole, Chunks, Singles, Prefix, Other : Suite;
      Last : constant := 8_300;
      Cut : constant := 8_200;
      History : array (1 .. Last) of Snapshot;

      procedure Feed (Self : in out Suite; First, Stop : Positive; Compare : Boolean) is
      begin
         for J in First .. Stop loop
            Update (Self, Observation (J * 2, B.Price (10 + (J * 37) mod 127)));
            if Compare then
               Check (Current (Self) = History (J), "replay/prefix mismatch at" & J'Image);
            else
               History (J) := Current (Self);
            end if;
         end loop;
      end Feed;
   begin
      Initialize (Whole, Maximum);
      Initialize (Chunks, Maximum);
      Initialize (Singles, Maximum);
      Initialize (Prefix, Maximum);
      Initialize (Other, Representative);
      Feed (Whole, 1, Last, False);
      Feed (Prefix, 1, Cut, True);
      Feed (Chunks, 1, 37, True);
      Feed (Chunks, 38, 4_096, True);
      Feed (Chunks, 4_097, 8_190, True);
      Feed (Chunks, 8_191, Last, True);
      for J in 1 .. Last loop
         Update (Other, Observation (J, 70.0, "OTHER"));
         Feed (Singles, J, J, True);
      end loop;
      Check (Current (Prefix) = History (Cut), "suffix changed existing prefix result");
      Check (Current (Other).R.Amount = 50.0 and Current (Other).W.Standard_Deviation = 0.0,
             "independent flat series changed");
      Check (Current (Whole).M.Histogram.Ready, "maximum signal never became ready");
   end Check_Replay;
begin
   Test_SMA;
   Test_EMA;
   Test_RSI;
   Test_MACD;
   Test_Bands;
   Test_ATR;
   Check_Parameters;
   Check_Hand_Values;
   Check_RSI_Flat_Tail;
   Check_Replay;
   Ada.Text_IO.Put_Line ("indicator API, rejection, hand values and replay: PASS");
end Test_Indicators;