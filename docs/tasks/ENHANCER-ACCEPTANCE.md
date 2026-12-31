# Acceptance matrix for the next enhancer release

What a released ada-gnatdoc-enhancer must show before this repository replaces
v0.1.10. The pin does not change until then. Only published releases count:
a branch, a release candidate or a changelog is no evidence, and no version is
assumed to resolve a finding.

## Baseline

| Item | Value |
| --- | --- |
| Enhancer | v0.1.10, wheel SHA-256 `a330ad5f13ebef89032af80ea6ce170caf4ce78ea0e845e32d4659807ec1c553` |
| GNATdoc | 26.0.0 (20260415) |
| Source | `main` `24f5cb5176df6230dba2fc89feab577d2e8fa3a9` |
| Published site | 346 files, SHA-256 `6df0132f2b0c0a3cac5f5573cc4d14d972122091dbd29c3465d87eeec3c942c7`, live-verified |

## Matrix

The third column is a trial of the released v0.1.11 (wheel SHA-256
`ebe60b3edc7caa1491f58411847633c28dfe8649cb04e271646239f6241d1f1b`) in a separate
checkout: `docs.py build` and `docs.py check` passed. Three tests of `make test-docs`
accept only the pinned version, so all of `make docs-check` cannot pass before
they are updated. **Its site equals the baseline in every file except the version text
in `api/presentation.json`.** It resolves no open finding here, so adopting it
would change nothing for readers. The last column is filled in when v0.1.12 or
a later version is released; "at least" allows for sources that have changed by
then.

| Area | Baseline v0.1.10 | v0.1.11 | Required of the next release | Next release |
| --- | --- | --- | --- | --- |
| Published packages | 91 of 91 | 91 of 91 | At least 91; the same pages from GNATdoc | Open |
| `market_optimization` (7 packages) | Blocked: U13 | Blocked: U13 | 7 pages, 98 in all; `Selection_Order` shown nowhere | Open |
| Specification links | 1,083 of 1,207 declarations | Same | At least 1,083; 1,311 of 1,464 with `market_optimization`, before U14 | Open |
| Implementation links | 362 of 410 operations with a published body | Same | At least 362; 446 with `market_optimization`: 77 new ones and 7 of today's 48 omissions | Open |
| Source pages | 91 specifications, 65 bodies | Same | The same; 98 and 68 with `market_optimization` | Open |
| Generic packages | Public ones published with specification links, no body page | Same | No loss; private generic units excluded; public generic with a private formal still public | Open |
| Operator source links (U14) | 0 of 2 | 0 of 2 | 2 of 2 specification links, body links by the rules for named functions, or an omission reason | Open |
| Search | 1,221 records: 91 packages, 582 operations, 460 other declarations, 88 guides | Same | At least these; 98, 718 and 541 with `market_optimization` | Open |
| Guides | 88; 254 prose, 421 entry-point links | Same | The same | Open |
| Compiled examples | 58 highlighted blocks, 373 links | Same | The same; no block differs from its file | Open |
| Determinism | Second build byte-identical | Same | The same, locally and hosted | Open |
| Independent validation | `source_check.py`, `guide_check.py`, `site_check.py` pass | Same | Pass without a weaker check; a new omission needs a reviewed reason | Open |
| Evidence | Schema 2 source and guide evidence | Accepted unchanged | Accepted unchanged, or every changed entry explained | Open |

The numbers with `market_optimization` were measured with the unmodified v0.1.10
and v0.1.11 on a source copy that lacks the private unit
([U13](ENHANCER-U13.md#authentic-case)). A release that resolves U13 on the real
sources should reach them; a difference must be explained, not accepted.

## Open findings

| Finding | v0.1.10 | v0.1.11 | How to test the next release |
| --- | --- | --- | --- |
| U2: search text repeats declarations | Open | Open | 1,042 of 1,042 declaration records contain comment markers |
| U3: tagged null record | Open | Open | `type Base is tagged null record` ends with `missing local target` |
| U4: package records without text | Open | Open | 91 of 91 are empty |
| U5: names in instantiation actuals | Open | Open | `Market.Bars.Bar` in `Market.Fixtures.Bar_Vectors` |
| U6: guide links to the documented commit | Open | Open | No configuration key |
| U7: exceptions, constants, instances not in search | Open | Open | `Invalid_Bar`, `Max_Period`, `Bar_Vectors` |
| U11: `api:` links to exceptions | Open | Open | `Market.Bars.Invalid_Bar` is no destination |
| U12: `use type` hides example links | Open | Open | The example in the [campaign notes](../gnatdoc-campaign-progress.md#upstream-enhancer-findings-doc-004): 3 links without the clause, 0 with it |
| [U13](ENHANCER-U13.md): private generic packages | Open, blocks | Open, blocks | `qualify.py --corpus` |
| [U14](ENHANCER-U14.md): operator functions | Open | Open | `qualify.py --corpus` |

Only U13 blocks a publication. The others are limitations that readers can
live with, and none of them must be resolved for an adoption.

## How to test a release

1. Check that the release is published and not a prerelease, and compare the files
   with its `SHA256SUMS`.
2. Copy `docs/gnatdoc/toolchain.json` to `build/`, and put the version, addresses
   and SHA-256 values of the release and of its `pin_source_view.py` in the copy.
   The tracked file stays as it is.
3. Test the findings. Both source sets are read, and nothing outside
   `build/docs` is written:

   ```sh
   alr -n exec -- python3 -B docs/gnatdoc/tests/upstream/qualify.py --corpus \
     --toolchain build/toolchain-next.json --gnatdoc PATH_OF_PINNED_GNATDOC
   ```

   Every control must pass; otherwise the result is not usable. `reproduced`
   means the recorded behavior, `resolved` means the expected result: links to the
   right file and line, nothing of the private unit shown, and nothing lost.
   `changed` is anything else, such as a wrong link or a new omission reason, and
   needs a person to look. The fixtures run with both evidence schemas, the
   framework's sources with schema 2, which the site uses.
4. In a separate checkout, put the new `toolchain.json` in place and the new
   version in the pin tests of `test_docs.py`. Run `make docs-check`, and compare
   the site with the baseline file by file. Explain every difference.
5. Fill in the last columns above.

## If the release is adopted

- **Pin.** Update `toolchain.json`, the pin tests in `test_docs.py` and
  [API documentation](../api-documentation.md). Going back means restoring these
  files; the evidence of the 91 packages does not depend on the version.
- **If U13 is resolved.** Publish `gpr/market_optimization.gpr`: `publication` and
  `limitation` in `api-scope.json`, directories and packages in `enhance.toml`, the
  import in `market_api_docs.gpr`, the package lists in `test_docs.py`, and the
  seven entries of `unresolved_body_links` that name `Market.Optimization` types.
  Run `make docs-source-pin-adopt`: it newly authorizes seven specifications and
  three bodies, which show their private parts, and that needs the owner's review.
  Then link the packages from the guides that name them today without links.
- **If U14 is resolved.** Remove `operator` from the accepted unlinked kinds in
  `source_check.py`, so that a missing operator link becomes an error.
- **Always.** Run the browser checks, have the pull request reviewed
  independently, and verify the live site after the merge.
