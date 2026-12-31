# Operator functions have no source links

Issue report for [ada-gnatdoc-enhancer](https://github.com/zackboll/ada-gnatdoc-enhancer),
prepared as campaign finding U14. **Not filed yet:** the enhancer campaign
decides when. On 2026-12-31 no issue or pull request there described it.

## Summary

GNATdoc renders a function such as `"="` or `"+"` with its own section and
anchor. The enhancer adds "View specification" and "View body" to every other
function on the page but not to these. `enhance` and `verify` succeed, and the
missing links are not reported.

This is a request to extend documented behavior, not a regression: the
v0.1.11 documentation says that operators are not inventoried
(`docs/qualified-character-literals-publication-005.md`, Limits). It does not
say that their source links are missing.

| Release | Result |
| --- | --- |
| v0.1.10 | 0 of 5 operators linked, 2 of 2 named functions linked |
| v0.1.11 | The same |

Wheel SHA-256: v0.1.10 `a330ad5f13ebef89032af80ea6ce170caf4ce78ea0e845e32d4659807ec1c553`,
v0.1.11 `ebe60b3edc7caa1491f58411847633c28dfe8649cb04e271646239f6241d1f1b`. GNATdoc: Alire
`gnatdoc_bin=26.0.0`, banner `GNATdoc 26.0.0 (20260415)`. Python 3.13.5, Linux x86-64.

## Reproduction

`src/repro.ads`:

```ada
--  SPDX-License-Identifier: Apache-2.0

package Repro is
   --  Operators and functions with the same profiles.

   --  Two numbers.
   type Pair is private;

   --  Compare two pairs.
   --  @param Left First operand.
   --  @param Right Second operand.
   --  @return The result.
   function "=" (Left, Right : Pair) return Boolean;

   --  Named control with the profile of "=".
   --  @param Left First operand.
   --  @param Right Second operand.
   --  @return The result.
   function Same (Left, Right : Pair) return Boolean;

   --  Add two pairs.
   --  @param Left First operand.
   --  @param Right Second operand.
   --  @return The result.
   function "+" (Left, Right : Pair) return Pair;

   --  Subtract two pairs.
   --  @param Left First operand.
   --  @param Right Second operand.
   --  @return The result.
   function "-" (Left, Right : Pair) return Pair;

   --  Negate a pair; overloads the binary operator.
   --  @param Item The operand.
   --  @return The result.
   function "-" (Item : Pair) return Pair;

   --  Absolute value; the operator symbol is a word.
   --  @param Item The operand.
   --  @return The result.
   function "abs" (Item : Pair) return Pair;

   --  Named control with a unary profile.
   --  @param Item The operand.
   --  @return The result.
   function Negated (Item : Pair) return Pair;
private
   type Pair is record
      A, B : Integer := 0;
   end record;
end Repro;
```

`src/repro.adb`:

```ada
--  SPDX-License-Identifier: Apache-2.0

package body Repro is
   function "=" (Left, Right : Pair) return Boolean is
   begin
      return Left.A = Right.A and then Left.B = Right.B;
   end "=";

   function Same (Left, Right : Pair) return Boolean is
   begin
      return Left = Right;
   end Same;

   function "+" (Left, Right : Pair) return Pair is
   begin
      return (Left.A + Right.A, Left.B + Right.B);
   end "+";

   function "-" (Left, Right : Pair) return Pair is
   begin
      return (Left.A - Right.A, Left.B - Right.B);
   end "-";

   function "-" (Item : Pair) return Pair is
   begin
      return (-Item.A, -Item.B);
   end "-";

   function "abs" (Item : Pair) return Pair is
   begin
      return (abs Item.A, abs Item.B);
   end "abs";

   function Negated (Item : Pair) return Pair is
   begin
      return -Item;
   end Negated;
end Repro;
```

`repro.gpr`:

```text
project Repro is
   for Source_Dirs use ("src");
   for Object_Dir use "obj";
   package Compiler is
      for Default_Switches ("Ada") use ("-gnat2022", "-gnatwa", "-gnatwe");
   end Compiler;
end Repro;
```

`enhance.toml`:

```toml
schema_version = 1
project = "Repro"
[gnatdoc]
version = "26.0.0"
[sources]
directories = ["src"]
packages = ["Repro"]
comment_style = "leading"
language_mode = "gnat2022"
[navigation]
mode = "packages"
[presentation]
theme = true
syntax_highlighting = true
type_links = true
[guides]
mode = "none"
[security]
external_hosts = []
```

`python` is the one the enhancer is installed in, and `pin_source_view.py` comes from
`scripts/` in the release's source distribution.

```sh
mkdir -p obj site
gprbuild -q -c -P repro.gpr
gnatdoc -P repro.gpr --backend html --generate public --style leading -O site/api
python pin_source_view.py --config enhance.toml --source-root . --site site \
  --schema-version 2 --output evidence.json
cat >> enhance.toml <<END
[source_view]
schema_version = 2
mode = "public-specifications-and-bodies"
native_manifest = "evidence.json"
native_manifest_sha256 = "$(sha256sum evidence.json | cut -d' ' -f1)"
END
gnatdoc-enhancer enhance --config enhance.toml --source-root . --site site
gnatdoc-enhancer verify --config enhance.toml --source-root . --site site
grep -ohE '<h4[^>]*>[^<]*</h4>(<a class="view-source"[^>]*>[^<]*</a> ?)*' site/api/*.html
```

Both commands succeed. The last one shows both links after `Negated` and `Same`
and none after `"+"`, `"-"` (twice), `"="` and `"abs"`. The counts in
`presentation.json` do not mention the difference:

| Count | Value | Meaning |
| --- | --- | --- |
| `declaration_snippets` | 8 | One type and seven functions |
| `source_links` | 4 | The package, the type and the two named functions |
| `body_operation_links` | 2 | The two named functions |
| `body_operation_omissions` | **0** | The five operators are not counted |

## Cause

The source inventory accepts identifiers only. In v0.1.11,
`inventory.walk_declarations` masks the quoted designator, sees `function (`
and skips the declaration; the comment there says that quoted operators are
"outside the identifier-only contract". `native_html.native_declarations` leaves
the same names out of its comparison with GNATdoc's entity list. Links and
omission reasons are made only for inventoried declarations.

## Expected result

1. Each operator function links to its declaration, and to its body if the
   package has a published one, under the rules for named functions.
2. Overloads are told apart by profile. The example has a unary and a binary
   `"-"`.
3. Word operators such as `"abs"` work like symbols, compared without
   regard to case.
4. Until links exist, each operator without one is counted and given an
   omission reason, so that a consumer can see it.
5. Named functions and all other destinations are unchanged.

Search records for operators would be a separate extension. The enhancer's
documentation excludes them explicitly.

## Authentic case

Two functions of ada-market-framework at
`24f5cb5176df6230dba2fc89feab577d2e8fa3a9`, both with a body on a published page:

| Package | Declaration |
| --- | --- |
| `Market.Backtest.Intraday.Allocation` | `function "=" (Left, Right : Allocation_Plan) return Boolean` |
| `Market.Replay.Intraday` | `function "=" (Left, Right : Batch) return Boolean` |

The files of the small example are also in the framework's
[`docs/gnatdoc/tests/upstream/u14`](https://github.com/zackboll/ada-market-framework/tree/870568f896a0399703296038ddd6ae92662d89f0/docs/gnatdoc/tests/upstream/u14).

With a fix, this site gains two specification links and up to two
implementation links.
