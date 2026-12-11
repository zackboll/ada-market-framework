--  SPDX-License-Identifier: Apache-2.0

with GNAT.SHA256;
with Market.Bars;
with Market.Data_Access.Protocol; use Market.Data_Access.Protocol;
with Sparrow;

package body Market.Data_Access.Exports is
   use type J.Kind, Bars.Data_Source, Bars.Data_Feed, Bars.Price_Adjustment;

   Kind : constant String := "market-normalized-export";
   Build_Prefix : constant String := "market-alpaca/";
   --  32-byte symbol + 20-byte timestamp + five 19-byte decimals +
   --  alpaca/sip/raw (12 bytes) + nine commas + LF. Only LF escapes.
   Max_CSV : constant := Bars.CSV_Header'Length + 1 + Max_Bars * 169;
   Max_Encoded : constant := Max_CSV + Max_Bars + 1 + 4_096;
   pragma Compile_Time_Error (Max_Encoded > Max_Response - 128, "export exceeds worker response budget");

   procedure Require (Condition : Boolean) is
   begin
      if not Condition then
         raise Invalid_Message;
      end if;
   end Require;

   function Is_SHA256 (Value : String) return Boolean is
     (Value'Length = 64 and then (for all C of Value => C in '0' .. '9' | 'a' .. 'f'));

   procedure Validate_Source (Source : Acquisition; Verified_At : String) is
      Asof : constant String := To_String (Source.Asof);
      Started : constant String := To_String (Source.Started_At);
      Retrieved : constant String := To_String (Source.Retrieved_At);
      Build : constant String := To_String (Source.Build);
   begin
      Require (Valid_Run_ID (To_String (Source.Run_ID)) and then
               Is_SHA256 (To_String (Source.Manifest_SHA256)) and then Source.Manifest_Schema = 1 and then
               Source.Source_Parser = "alpaca-stock-bars/1+sparrow_json/1.0.0" and then
               Build'Length in Build_Prefix'Length + 1 .. 256 and then
               Build (1 .. Build_Prefix'Length) = Build_Prefix and then
               (for all C of Build (Build_Prefix'Length + 1 .. Build'Last) =>
                  C in 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '.' | '_' | '+' | '-') and then
               Source.Pages <= 10 and then Source.Observations <= Max_Bars);
      Bars.Validate_Timestamp (Started);
      Bars.Validate_Timestamp (Retrieved);
      Bars.Validate_Timestamp (Verified_At);
      Require (Started <= Retrieved and then Asof'Length = 10 and then
               Asof (1 .. 4) >= "1901" and then Asof (1 .. 4) <= "2399");
      Bars.Validate_Timestamp (Asof & "T00:00:00Z");
   exception
      when Bars.Invalid_Bar => raise Invalid_Message;
   end Validate_Source;

   function Validate_CSV (CSV : String; Expected : Positive) return Fixtures.Bar_Vectors.Vector is
      Summary : Fixtures.Summary;
   begin
      Require (CSV'Length in 1 .. Max_CSV);
      return Verified : Fixtures.Bar_Vectors.Vector do
         Fixtures.Parse (CSV, Expected, Max_Symbols, Verified, Summary);
         Require (Summary.Count = Expected and then Summary.Source = Bars.Alpaca and then
                  Summary.Feed = Bars.SIP and then Summary.Adjustment = Bars.Raw);
         for I in Verified.First_Index + 1 .. Verified.Last_Index loop
            Require (Bars.Symbol (Verified (I - 1)) <= Bars.Symbol (Verified (I)));
         end loop;
      end return;
   exception
      when Fixtures.Invalid_Fixture => raise Invalid_Message;
   end Validate_CSV;

   --  Domain-separated persistent identity: this exact compact JSON, with
   --  fixed member order and no trailing LF. No transport fields or CSV copy.
   function Document (Source : Acquisition; CSV_SHA256 : String) return String is
     ("{""kind"":" & Quote (Kind) & ",""export_schema_version"":" & Image (Schema_Version) &
      ",""export_parser"":" & Quote (Parser) & ",""provider"":""alpaca"",""source_run_id"":" &
      Quote (To_String (Source.Run_ID)) & ",""source_manifest_sha256"":" &
      Quote (To_String (Source.Manifest_SHA256)) & ",""source_manifest_schema_version"":" &
      Image (Source.Manifest_Schema) & ",""source_parser"":" & Quote (To_String (Source.Source_Parser)) &
      ",""source_build"":" & Quote (To_String (Source.Build)) & ",""started_at"":" &
      Quote (To_String (Source.Started_At)) & ",""retrieved_at"":" & Quote (To_String (Source.Retrieved_At)) &
      ",""page_count"":" & Image (Source.Pages) & ",""observation_count"":" & Image (Source.Observations) &
      ",""feed"":""sip"",""adjustment"":""raw"",""timeframe"":""1Day"",""currency"":""USD"",""asof"":" &
      Quote (To_String (Source.Asof)) & ",""normalized_csv_sha256"":" & Quote (CSV_SHA256) & "}");

   function Encode (Source : Acquisition; CSV, Verified_At : String) return String is
   begin
      Validate_Source (Source, Verified_At);
      declare
         Checked : constant Fixtures.Bar_Vectors.Vector := Validate_CSV (CSV, Source.Observations);
         pragma Unreferenced (Checked);
         Data : constant String := Document (Source, GNAT.SHA256.Digest (CSV));
      begin
         return Reply : constant String :=
           "{""ok"":true,""disposition"":""dataset_exported"",""verified_at"":" & Quote (Verified_At) &
           ",""dataset_sha256"":" & Quote (GNAT.SHA256.Digest (Data)) & ",""dataset"":" & Data &
           ",""csv"":" & Quote (CSV) & "}" do
            Require (Reply'Length <= Max_Encoded);
         end return;
      end;
   end Encode;

   function Decode (Reply, Requested_ID : String) return Dataset is
   begin
      Require (Reply'Length in 1 .. Max_Response and then Valid_Run_ID (Requested_ID));
      declare
         Doc : J.Document (40, Reply'Length);
         OK : Boolean;
         function Get (Parent : J.Node_Count; Name : Sparrow.UTF8_String) return J.Node_Count is
           (J.Member (Doc, Parent, Name));
         function Text (Parent : J.Node_Count; Name : Sparrow.UTF8_String; Max : Positive) return String is
            Node : constant J.Node_Count := Get (Parent, Name);
            Value : constant String := String (J.Value (Doc, Node));
         begin
            Require (J.Kind_Of (Doc, Node) = J.String_Kind and then Value'Length in 1 .. Max);
            return Value;
         end Text;
         function Number (Parent : J.Node_Count; Name : Sparrow.UTF8_String) return Long_Long_Integer is
            Value : Long_Long_Integer;
            Valid : Boolean;
         begin
            J.Get_Integer (Doc, Get (Parent, Name), Value, Valid);
            Require (Valid);
            return Value;
         end Number;
         Root : constant J.Node_Count := J.Root;
         Meta : J.Node_Count;
      begin
         J.Parse (Doc, Reply, OK);
         Check_Object (Doc);
         if Number (Root, "v") /= 1 then
            raise Unsupported_Export;
         end if;
         Require (Number (Root, "request_id") in 1 .. Long_Long_Integer (Natural'Last));
         case J.Kind_Of (Doc, Get (Root, "ok")) is
            when J.False_Kind =>
               Require (J.Child_Count (Doc, Root) = 5 and then Text (Root, "disposition", 16) = "failed");
               declare
                  Category : constant String := Text (Root, "category", 32);
               begin
                  if Category = "invalid_request" then
                     raise Unsupported_Export;
                  elsif Category = "export_disabled" then
                     raise Export_Denied;
                  elsif Category = "busy" then
                     raise Service_Busy;
                  elsif Category in "run_unavailable" | "deadline" | "request_timeout" |
                    "worker_unavailable" | "worker_failed" | "archive_or_worker_failed"
                  then
                     raise Export_Failed;
                  end if;
                  raise Invalid_Message;
               end;
            when J.True_Kind =>
               Require (J.Child_Count (Doc, Root) = 8 and then
                        Text (Root, "disposition", 16) = "dataset_exported");
            when others => raise Invalid_Message;
         end case;
         Meta := Get (Root, "dataset");
         Require (J.Kind_Of (Doc, Meta) = J.Object_Kind and then Text (Meta, "kind", 32) = Kind);
         if Number (Meta, "export_schema_version") /= Schema_Version then
            raise Unsupported_Export;
         end if;
         --  Exact field count plus every required field below also rejects
         --  unknown or duplicate decoded member names (including escapes).
         Require (J.Child_Count (Doc, Meta) = 19 and then Text (Meta, "export_parser", 64) = Parser and then
                  Text (Meta, "provider", 6) = "alpaca" and then Text (Meta, "feed", 3) = "sip" and then
                  Text (Meta, "adjustment", 3) = "raw" and then Text (Meta, "timeframe", 4) = "1Day" and then
                  Text (Meta, "currency", 3) = "USD");
         declare
            Pages : constant Long_Long_Integer := Number (Meta, "page_count");
            Count : constant Long_Long_Integer := Number (Meta, "observation_count");
            CSV_Hash : constant String := Text (Meta, "normalized_csv_sha256", 64);
            Digest : constant String := Text (Root, "dataset_sha256", 64);
            Verified_At : constant String := Text (Root, "verified_at", 20);
         begin
            Require (Pages in 1 .. 10 and then Count in 1 .. Max_Bars and then
                     Number (Meta, "source_manifest_schema_version") = 1 and then
                     Is_SHA256 (CSV_Hash) and then Is_SHA256 (Digest));
            declare
               Origin : constant Acquisition :=
                 (To_Unbounded_String (Text (Meta, "source_run_id", 6)),
                  To_Unbounded_String (Text (Meta, "source_manifest_sha256", 64)),
                  To_Unbounded_String (Text (Meta, "source_parser", 64)),
                  To_Unbounded_String (Text (Meta, "source_build", 256)), 1,
                  To_Unbounded_String (Text (Meta, "started_at", 20)),
                  To_Unbounded_String (Text (Meta, "retrieved_at", 20)),
                  To_Unbounded_String (Text (Meta, "asof", 10)), Positive (Pages), Positive (Count));
               Canonical : constant String := Document (Origin, CSV_Hash);
               CSV : constant String := Text (Root, "csv", Max_CSV);
            begin
               Validate_Source (Origin, Verified_At);
               Require (Origin.Run_ID = Requested_ID and then GNAT.SHA256.Digest (Canonical) = Digest and then
                        GNAT.SHA256.Digest (CSV) = CSV_Hash);
               return (Origin, To_Unbounded_String (Canonical), Validate_CSV (CSV, Origin.Observations));
            end;
         end;
      end;
   end Decode;

   function Source (Item : Dataset) return Acquisition is (Item.Origin);
   function Provenance (Item : Dataset) return Unbounded_String is (Item.Document);
   function Rows (Item : Dataset) return Fixtures.Bar_Vectors.Vector is (Item.Observations);
end Market.Data_Access.Exports;