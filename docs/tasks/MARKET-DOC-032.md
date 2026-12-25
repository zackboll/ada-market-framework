# MARKET-DOC-032 — Enforcement for the expanded scope

Reviews the documentation checks for the 83-package scope. No check was
removed, and branch protection was not changed.

| Risk | Check |
| --- | --- |
| A published library gains an unreviewed dependency | `make test-docs`: an import of an external or unpublished project must be recorded in `publication_dependencies` for that importer; an unneeded record fails too |
| A project that is not a supported library is published | `make test-docs` |
| An internal or external package is rendered | `make docs-check`: rendered packages must equal the configured scope |
| An undocumented private declaration in a measured package | `make docs-coverage` now fails on GNATdoc's private-part warnings (41 before MARKET-DOC-031, 0 now) |
| An `@exception` tag whose name GNATdoc truncates at a dot | `make docs-coverage` |
| A missing or wrong source link | `make docs-check`: every declaration and operation has a verified link or a reason that the source confirms; unresolved cases must equal the reviewed records in `api-scope.json` |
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
