# MARKET-DOC-032 — Enforcement for the expanded scope

Reviews the documentation checks for the expanded scope (83 packages, 88 since
[R2](MARKET-DOC-CAMPAIGN-006.md#main-integration-r2) and 91 since
[R3](MARKET-DOC-CAMPAIGN-006.md#final-integration-with-validation-015-r3)). No check was
removed, and branch protection was not changed.

| Risk | Check |
| --- | --- |
| A published library gains an unreviewed dependency | `make test-docs`: an import of an external or unpublished project must be recorded in `publication_dependencies` for that importer; an unneeded record fails too |
| A project that is not a supported library is published | `make test-docs` |
| An internal or external package is rendered | `make docs-check`: rendered packages must equal the configured scope |
| An undocumented private declaration in a measured package | `make docs-coverage` now fails on GNATdoc's private-part warnings (41 before MARKET-DOC-031, 0 now) |
| An `@exception` tag whose name GNATdoc truncates at a dot | `make docs-coverage` |
| A missing or wrong source link | `make docs-check`: every declaration and operation has a verified link or a reason that the source confirms; unresolved cases must equal the reviewed records in `api-scope.json`, which identify each overload by its profile |
| Stale evidence, scope reductions, lost comments | `make docs-guard`, unchanged |

`make docs-check` makes its second, byte-compared build while it checks the
pages of the first, and `make docs-browser` uses six tabs. Both still do every check.

## Independent review

The first version of these checks was too loose in three ways, all found by
an independent review and corrected before delivery:

- A renaming could have a body link, if a nested subprogram had the same
  name and profile.
- The comparison of type names between a specification and its body used
  clauses from nested scopes and ignored hiding, so in contrived code the
  body of another overload was accepted. The checker now reads the nesting of
  the source and refuses a file that it cannot read (it reads all 456 tracked
  Ada files), resolves each name at its own level, considers only the
  package's own bodies, and lets no two operations open one body.
- A dependency recorded for one library was accepted for every library.

No link or package on the site was wrong because of this: the corrected
checks confirm the same 351 body links. Every new check has a test that fails
when the check is removed. This was confirmed with 36 modified copies, after
an unmodified copy passed. A second round checked the corrections, compared the
nesting reader with GNAT on all 456 files (12,129 constructs, no difference),
and found gaps for nested packages and for unusual forms of project imports,
which are closed too.

Contributor instructions changed with this: `make docs-check` needs `alr -n
exec --`, and any file of a published library, not only those in `src/` and
`indicators/src/`, needs refreshed evidence when it changes.

## Second independent review (R1)

The owner's independent review of `d62ee29` found three more defects. All are
confirmed and corrected.

**Names were resolved without their place (P2-1).** The check collected the
renamings and `use` clauses of a whole package, so one that follows a profile
changed the meaning of that profile, and the body of another overload could be
accepted. The review's fixture reproduces it: GNAT pairs the declaration with
line 3, the old check chose line 4. The same cause reached further than the
fixture: private parts of ancestors counted in the visible part of a public
child, a nested package was compared by identical words only, and a type or
package declared after the first of two overloads changed both.

`docs/gnatdoc/ada_names.py` replaces that model. It keeps the position of every
declaration and clause and resolves each name at the profile that uses it. A
name that it cannot decide never matches.

| Evidence | Old check | New check |
| --- | --- | --- |
| 25 small legal programs, compiled by GNAT | 7 wrong bodies accepted, 6 right ones missed | All as GNAT, except two left undecided on purpose |
| 14 small programs that GNAT rejects | 11 accepted | None accepted |
| 6,731 declarations in 5,450 random programs that GNAT accepts | 178 wrong bodies, 3,115 undecided | All as GNAT |
| The 392 operations with a body on a published page | – | 390 as GNAT, 2 undecided |

The small programs are regression tests (`tests/test_ada_names.py`). The tests
also compile them where GNAT is installed, as in CI, and take the expected
lines from GNAT's cross references. The 392 are the 390 eligible operations
and the two `"="` functions. The two undecided ones, `Bootstrap.Percentile`
and `Multiple_Testing.Adjust`, name a type through a subtype in the body. They
have no link.

**Reviewed exceptions named operations, not overloads (P2-2).** Exchanging one
unresolved overload for another of the same name went unnoticed. The records
in `api-scope.json` now hold the kind, full name and profile of each, and a
missing, stale or repeated identity fails. The 39 operations are the same as
before. `unlinked_declarations` had the same weakness and also ignored nested
packages and repetitions, so it uses the same identities and comparison. A
heading without a link must now also show exactly one declaration of the
specification.

**Commands without the Alire environment (P3-1).** Instructions, configuration
comments and check messages now give the commands that regenerate evidence with
`alr -n exec --`, and a test keeps them so.

No published link was wrong: the corrected check confirms the same 351 body
links, 1,035 specification links and 143 package links.

## Null procedures as bodies (R2)

`Market.Reference.Intraday.Cash`, which came with the merge of `main`, is the
first published package whose body completes operations with `is null`. The
enhancer recognizes such a body but does not link it, and records
`implementation-null`. The check had no category for this and failed, as it
should.

The check now has the category "null procedure as body". It does not take the
enhancer's word: the one body that the repository's own reading pairs with the
declaration must be a null procedure. The same rule now applies to
`implementation-expression` (an expression function), which was accepted
without proof before and does not occur. Both kinds are listed by identity in
`unresolved_body_links` like every other missing link.

The list grew from 39 to 45 entries; the 39 are unchanged. The six new ones are
`Start` and `On_Release` of `Cash` and the four `Finish` operations, whose
`Market.Strategies.Run_Outcome` the enhancer does not resolve because the
specification has a `with` clause only for `Market.Strategies.Intraday`.

Checked again on the merged state: GNAT's cross references for the 64 published
bodies pair 402 of 407 operations as the check does, all 360 links included.
Two are the undecided ones of R1. For the three null procedures of `Cash` GNAT
records no body, so it neither confirms nor contradicts the check. Compared
with the site that CI built for R1, every declaration, link and reason of the
83 packages is the same.
