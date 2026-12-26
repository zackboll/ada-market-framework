# SPDX-License-Identifier: Apache-2.0
"""Documentation regression guard (MARKET-DOC-011).

Compares a proposed change (the working tree) with its base revision so that
feature work cannot add documentation debt without it showing up:

* **Gap baseline.** ``coverage-baseline.txt`` may gain entries only for a
  package that enters the rendered coverage scope in this change and whose
  specification text (including comments and placement) is unchanged from the
  base. Those entries are historical
  gaps admitted with the package and are reported separately. Every other
  addition is new debt and fails. ``make docs-coverage`` then requires the
  measured gaps to equal the baseline, so a new undocumented declaration,
  parameter, return value, component or literal in the measured scope fails.
* **Scope.** A package that was published, or measured, must stay so; a
  specification may not be newly hidden by an exclusion rule; a published
  guide may not disappear, and Ada example highlighting and example links
  may not be switched off. Each such reduction fails unless this
  change adds a matching ``scope_reductions`` record (with a reason) to
  ``api-scope.json`` for the owner to approve in review.
* **Classification.** Every new specification and every ``gpr/*.gpr``
  project must be classified in ``api-scope.json``.
* **Source-level check.** Outside the rendered coverage scope (deferred
  components, applications, and private units), each new or changed visible
  declaration needs a comment above it, and each of its parameters, discriminants,
  component or literal must have its own comment or be named in the
  declaration's comment. A new specification needs a package description.
  Existing declaration and element documentation may not disappear even when
  code is unchanged. Changed declarations and new overloads must document all
  their own elements; they inherit no documentation credit from other profiles.
  This is a lexical presence check: unlike ``make docs-coverage``, which
  measures what GNATdoc renders, it cannot show that a comment is attached
  the way GNATdoc would attach it, and neither check shows that the text is
  correct. Review does that.
* **Private parts.** GNATdoc does not warn about private types and subtypes,
  so in every classified specification outside the test and example
  exclusion rules, rendered or not, a new private declaration needs a comment
  above it and comments for all its elements, and a changed one for the
  elements it adds. Editing existing private code (a constant's value, an
  expression) needs no new comment. Existing private documentation may not
  disappear (MARKET-DOC-020).
* **Source browsing.** When ``enhance.toml`` enables ``[source_view]``, the
  committed evidence must list exactly the eligible published specifications
  (and, in schema 2, bodies) with their current digests, so a change to a
  published file fails here, before GNATdoc runs, until ``alr -n exec --
  make docs-source-pin-adopt`` refreshes it. A change to the evidence is listed for
  independent review with the files it newly authorizes or changes.
  Disabling source browsing or dropping from schema 2 to schema 1 is a scope
  reduction (MARKET-DOC-022, MARKET-DOC-023).
* **Guides.** The authored contract (``docs/gnatdoc/authored.json``) must pin
  the current bytes of the landing page, the guide stylesheet, every
  published guide and every example program, so an edit to any of them fails
  here until ``alr -n exec -- make docs-source-pin-adopt`` refreshes it; a
  change to the contract is listed for independent review. Every Markdown file in
  ``docs/`` must be published or listed with a reason under
  ``unpublished_guides`` in ``api-scope.json`` (MARKET-DOC-025, 027).

Existing undocumented declarations that a change does not touch are not
reported, so historical debt in deferred components does not block
unrelated work.
"""
from __future__ import annotations

import json
import re
import subprocess
import tomllib
from collections import Counter, defaultdict
from dataclasses import dataclass, field
from pathlib import Path

import ada_specs
import guide_check
import source_check

SCOPE = "docs/gnatdoc/api-scope.json"
CONFIG = "docs/gnatdoc/enhance.toml"
BASELINE = "docs/gnatdoc/coverage-baseline.txt"
SITE_MAP = "docs/gnatdoc/site-map.json"
RENDERED = ("published", "measured")
#: Until MARKET-DOC-025 the enhancer's site map listed the published guides.
#: Files whose change alters what the documentation checks enforce. The
#: guard lists them for independent review; it cannot judge them itself.
POLICY = re.compile(r"^(?:docs/gnatdoc/(?!tests/|coverage-baseline\.txt$).+|\.github/workflows/.+|"
                    r"Makefile|AGENTS\.md|docs/documentation-standard\.md)$")
WORD = re.compile(r"[A-Za-z][A-Za-z0-9_]*|'.'")


class GuardError(Exception):
    """The base revision or the working tree cannot be compared."""


def owner_project(spec: str, projects: list[dict]) -> dict | None:
    """The project whose source directories contain ``spec``."""
    directory = spec.rsplit("/", 1)[0]
    owners = [p for p in projects if directory in p["source_dirs"]]
    if len(owners) > 1:
        raise GuardError(f"{spec} belongs to several classified projects")
    return owners[0] if owners else None


def exclusion_reason(spec: str, rules: list[dict]) -> str | None:
    for rule in rules:
        if re.fullmatch(rule["pattern"], spec):
            return rule["reason"]
    return None


# -- snapshots --------------------------------------------------------------

@dataclass
class Spec:
    path: str
    unit: ada_specs.Unit
    project: dict | None
    excluded: str | None

    @property
    def state(self) -> str:
        """Publication state, ``test`` (excluded by rule) or ``unclassified``."""
        if self.project is not None:
            return self.project["publication"]
        return "test" if self.excluded is not None else "unclassified"

    @property
    def rendered(self) -> bool:
        """Measured from GNATdoc output by ``make docs-coverage``."""
        return self.state in RENDERED and not self.unit.private_unit


@dataclass
class Snapshot:
    label: str
    files: set[str]
    scope: dict
    baseline: list[str]
    specs: dict[str, Spec] = field(default_factory=dict)
    texts: dict[str, str] = field(default_factory=dict)
    unreadable: list[str] = field(default_factory=list)
    #: Parsed enhancer configuration and a reader for other files.
    config: dict = field(default_factory=dict)
    read: object = None

    def source_view(self) -> tuple[source_check.Settings | None, dict | None]:
        """Source-view settings and committed evidence (None if unreadable)."""
        try:
            setting = source_check.settings(self.config)
        except ValueError:
            return None, None
        if setting is None or setting.manifest not in self.files:
            return setting, None
        try:
            return setting, json.loads(self.read(setting.manifest))
        except ValueError:
            return setting, None

    def authored(self) -> tuple[guide_check.Settings | None, dict | None]:
        """Guide settings and the committed authored contract, unverified
        (None if absent or unreadable)."""
        try:
            setting = guide_check.settings(self.config)
        except ValueError:
            return None, None
        if setting.manifest not in self.files:
            return setting, None
        try:
            data = json.loads(self.read(setting.manifest))
        except ValueError:
            return setting, None
        return setting, (data if isinstance(data, dict) and isinstance(data.get("guides"), list)
                         else None)

    def guide_ids(self) -> set[str]:
        """Identities of the published guides: the authored contract's, or
        before MARKET-DOC-025 the site map's."""
        data = self.authored()[1]
        if data is not None:
            return {str(g.get("id")) for g in data["guides"] if isinstance(g, dict)}
        if SITE_MAP in self.files:
            try:
                return {g["id"] for g in json.loads(self.read(SITE_MAP)).get("guides", [])}
            except (ValueError, KeyError, TypeError, AttributeError):
                return set()
        return set()

    def by_unit(self) -> dict[str, Spec]:
        names: dict[str, list[Spec]] = {}
        for spec in self.specs.values():
            names.setdefault(spec.unit.name.lower(), []).append(spec)
        return {name: found[0] for name, found in names.items() if len(found) == 1}


def _baseline_lines(text: str) -> list[str]:
    return [line.strip() for line in text.splitlines()
            if line.strip() and not line.strip().startswith("#")]


def _build(label: str, files: set[str], read) -> Snapshot:
    def optional(path: str, default: str) -> str:
        return read(path) if path in files else default

    scope = json.loads(optional(SCOPE, '{"projects": [], "excluded": []}'))
    snapshot = Snapshot(label, files, scope, _baseline_lines(optional(BASELINE, "")))
    try:
        snapshot.config = tomllib.loads(optional(CONFIG, ""))
    except tomllib.TOMLDecodeError as error:
        snapshot.unreadable.append(f"{CONFIG}: {error}")
    snapshot.read = read
    for path in sorted(f for f in files if f.endswith(".ads")):
        text = read(path)
        snapshot.texts[path] = text
        try:
            unit = ada_specs.scan_text(text, path)
        except ada_specs.SpecError as error:
            snapshot.unreadable.append(f"{path}: {error}")
            continue
        snapshot.specs[path] = Spec(path, unit, owner_project(path, scope.get("projects", [])),
                                    exclusion_reason(path, scope.get("excluded", [])))
    return snapshot


def git(root: Path, *args: str) -> str:
    result = subprocess.run(["git", "-C", str(root), *args], capture_output=True, text=True)
    if result.returncode != 0:
        raise GuardError(f"git {' '.join(args)} failed: {result.stderr.strip()}")
    return result.stdout


def snapshot_at(root: Path, revision: str) -> Snapshot:
    files = set(git(root, "ls-tree", "-r", "--name-only", "-z", revision).split("\0")) - {""}
    return _build(revision[:12], files, lambda path: git(root, "show", f"{revision}:{path}"))


def snapshot_worktree(root: Path) -> Snapshot:
    listed = git(root, "ls-files", "-z", "--cached", "--others", "--exclude-standard")
    files = {f for f in listed.split("\0") if f and (root / f).is_file()}
    return _build("working tree", files, lambda path: (root / path).read_text(encoding="utf-8"))


# -- checks -----------------------------------------------------------------

@dataclass
class Report:
    base: str
    failures: list[str] = field(default_factory=list)
    admissions: list[str] = field(default_factory=list)
    reductions: list[str] = field(default_factory=list)
    review: list[str] = field(default_factory=list)
    new_specs: list[str] = field(default_factory=list)
    source_checked: list[str] = field(default_factory=list)

    def as_json(self) -> dict:
        return {"schema_version": 1, "base": self.base, "failures": self.failures,
                "historical_admissions": self.admissions, "recorded_reductions": self.reductions,
                "review": self.review, "new_specifications": self.new_specs,
                "source_checked_declarations": self.source_checked}


def check_baseline(base: Snapshot, head: Snapshot, report: Report) -> None:
    base_rendered = {s.unit.name.lower() for s in base.specs.values() if s.rendered}
    head_rendered = {s.unit.name.lower(): s for s in head.specs.values() if s.rendered}
    base_units = base.by_unit()
    for line in sorted(set(head.baseline) - set(base.baseline)):
        package = line.split(" | ", 1)[0].strip().lower()
        spec = head_rendered.get(package)
        if package in base_rendered:
            report.failures.append(
                f"{BASELINE} adds a gap in a package the base already measured; document "
                f"the declaration instead: {line}")
        elif spec is None:
            report.failures.append(f"{BASELINE} adds a gap outside the measured scope: {line}")
        elif package not in base_units:
            report.failures.append(
                f"{BASELINE} adds a gap in {spec.unit.name}, which is new in this change; new "
                f"packages are documented before they are measured: {line}")
        elif _code(base.texts[base_units[package].path]) != _code(head.texts[spec.path]):
            report.failures.append(
                f"{BASELINE} admits a gap in {spec.unit.name}, whose specification code also "
                f"changes here; historical gaps are admitted only for unchanged code: {line}")
        elif (base_units[package].path != spec.path or
              base.texts[base_units[package].path] != head.texts[spec.path]):
            report.failures.append(
                f"{BASELINE} admits a gap in {spec.unit.name}, whose specification text or path "
                f"changes here; historical gaps require the unchanged base specification "
                f"including comments and layout: {line}")
        else:
            report.admissions.append(line)


def _code(text: str) -> list[tuple[str, str]]:
    return [(t.kind, t.low) for t in ada_specs.code_tokens(text)]


def _reduction_key(record: dict) -> tuple[str, str, str] | None:
    for kind in ("unit", "file", "guide", "guides", "source_view"):
        if kind in record:
            return kind, str(record[kind]).lower(), str(record.get("to", "")).lower()
    return None


def check_scope(base: Snapshot, head: Snapshot, report: Report) -> None:
    found: list[tuple[tuple[str, str, str], str]] = []
    head_units = {s.unit.name.lower(): s for s in head.specs.values()}
    for spec in base.specs.values():
        before = spec.state
        if before not in RENDERED or spec.unit.private_unit:
            continue
        now = head_units.get(spec.unit.name.lower())
        after = "removed" if now is None else now.state
        lower = (after != "published") if before == "published" else (after not in RENDERED)
        if lower or (now is not None and now.unit.private_unit):
            found.append((("unit", spec.unit.name.lower(), after),
                          f"{spec.unit.name}: {before} -> {after}"))
    base_rules = base.scope.get("excluded", [])
    for spec in head.specs.values():
        if spec.excluded is not None and spec.project is None \
                and exclusion_reason(spec.path, base_rules) is None:
            found.append((("file", spec.path.lower(), "excluded"),
                          f"{spec.path}: excluded by a rule added in this change"))
    for guide in sorted(base.guide_ids() - head.guide_ids()):
        found.append((("guide", guide.lower(), "removed"), f"guide {guide}: published -> removed"))
    before_guides, after_guides = base.authored()[0], head.authored()[0]
    if before_guides is not None:
        for option, label in (("highlighting", "ada_example_highlighting"),
                              ("api_links", "ada_example_api_links")):
            if getattr(before_guides, option) and (after_guides is None
                                                   or not getattr(after_guides, option)):
                found.append((("guides", label, "disabled"),
                              f"guide option {label}: enabled -> disabled"))
    before_view, after_view = base.source_view()[0], head.source_view()[0]
    if before_view is not None and (after_view is None or after_view.schema < before_view.schema):
        to = "disabled" if after_view is None else after_view.mode
        found.append((("source_view", before_view.mode, to),
                      f"source browsing: {before_view.mode} -> {to}"))
    base_records = base.scope.get("scope_reductions", [])
    records = {}
    for record in head.scope.get("scope_reductions", []):
        if record in base_records:
            continue
        key = _reduction_key(record)
        if key is None or not str(record.get("reason", "")).strip():
            report.failures.append(f"{SCOPE}: scope_reductions record needs unit, file, guide, "
                                   f"guides or source_view, to and reason: {record}")
            continue
        records[key] = record
    for key, description in found:
        if key in records:
            report.reductions.append(f"{description} (reason: {records.pop(key)['reason']})")
        else:
            report.failures.append(
                f"documentation scope reduced: {description}; restore it, or add a "
                f"scope_reductions record with the reason to {SCOPE} for owner approval")
    for key in records:
        report.failures.append(f"{SCOPE}: recorded scope reduction does not occur: {records[key]}")


def check_classification(base: Snapshot, head: Snapshot, report: Report) -> None:
    listed = {p["gpr"] for p in head.scope.get("projects", [])}
    for gpr in sorted(f for f in head.files if re.fullmatch(r"gpr/[^/]+\.gpr", f)):
        if gpr not in listed:
            report.failures.append(f"{gpr} is not classified in {SCOPE}")
    base_units = base.by_unit()
    for spec in sorted(head.specs.values(), key=lambda s: s.path):
        if spec.path in base.specs:
            continue
        moved = base_units.get(spec.unit.name.lower())
        origin = f", moved from {moved.path}" if moved is not None else ""
        if spec.state == "unclassified":
            report.failures.append(f"{spec.path} ({spec.unit.name}) is not classified in {SCOPE}")
        else:
            where = spec.project["gpr"] if spec.project else f"excluded: {spec.excluded}"
            report.new_specs.append(f"{spec.path} ({spec.unit.name}): {spec.state}, {where}{origin}")
    for problem in head.unreadable:
        report.failures.append(f"unsupported specification shape: {problem}")


def _elements(declaration: ada_specs.Declaration) -> list[tuple[str, str]]:
    return ([("parameter", n) for n in declaration.parameters]
            + [("discriminant", n) for n in declaration.discriminants]
            + [("component", n) for n in declaration.components]
            + [("literal", n) for n in declaration.literals])


def _family(declaration: ada_specs.Declaration) -> tuple:
    return declaration.scope, declaration.category, declaration.name.lower()


def _identity(declaration: ada_specs.Declaration) -> tuple:
    return (*_family(declaration), declaration.code)


def _documented_elements(declaration: ada_specs.Declaration, *, leading_only: bool = False) -> set[tuple[str, str]]:
    comment = declaration.leading_comment
    if not leading_only:
        comment += " " + declaration.trailing_comment
    words = {w.lower() for w in WORD.findall(comment)}
    return {(kind, name.lower()) for kind, name in _elements(declaration)
            if declaration.element_comments.get(name.lower()) or name.lower() in words}


def _doc_signature(declaration: ada_specs.Declaration) -> tuple:
    return (declaration.leading_comment, declaration.trailing_comment,
            tuple(sorted(declaration.element_comments.items())))


def _check_declarations(path: str, unit_name: str, old: list[ada_specs.Declaration],
                        new: list[ada_specs.Declaration], report: Report) -> None:
    """Compare the visible declarations of a specification with its base."""
    old_groups = defaultdict(list)
    new_groups = defaultdict(list)
    for declaration in old:
        old_groups[_identity(declaration)].append(declaration)
    for declaration in new:
        new_groups[_identity(declaration)].append(declaration)
    unmatched_old = defaultdict(list)
    unmatched_new = defaultdict(list)
    for key, declarations in old_groups.items():
        if key not in new_groups:
            unmatched_old[key[:-1]].extend(declarations)
    for key, declarations in new_groups.items():
        if key not in old_groups:
            unmatched_new[key[:-1]].extend(declarations)

    for key, declarations in new_groups.items():
        prior = old_groups.get(key, [])
        if len(prior) > 1 or len(declarations) > 1:
            # Never guess correspondence of ambiguous same-profile declarations.
            if Counter(map(_doc_signature, prior)) != Counter(map(_doc_signature, declarations)):
                report.failures.append(f"{path}:{declarations[0].line}: ambiguous declaration "
                                       f"identity for {declarations[0].name}; cannot verify documentation")
            continue
        declaration = declarations[0]
        where = f"{path}:{declaration.line}"
        if prior:
            before = prior[0]
            if (before.leading_comment or before.trailing_comment) and not (
                    declaration.leading_comment or declaration.trailing_comment):
                report.failures.append(f"{where}: existing documentation removed from {declaration.name}")
            lost = _documented_elements(before) - _documented_elements(declaration)
            for kind, name in sorted(lost):
                report.failures.append(f"{where}: existing {kind} documentation removed: "
                                       f"{declaration.name}.{name}")
            continue

        # Exact profiles were reserved first. Unmatched same-name profiles are
        # not evidence of inherited documentation, even if this is an edit.
        family = key[:-1]
        candidates = unmatched_old.get(family, [])
        changed = len(candidates) == 1 and len(unmatched_new[family]) == 1
        change = "changed" if changed else "new"
        if candidates and not changed:
            report.review.append(f"{where}: ambiguous prior profile for {declaration.name}; "
                                 "checking all current elements without inherited credit")
        report.source_checked.append(f"{where}: {change} {declaration.category} "
                                     f"{unit_name}.{declaration.name}")
        comment = declaration.leading_comment
        if not comment:
            report.failures.append(f"{where}: {change} {declaration.category} "
                                   f"{declaration.name} has no comment above it")
        documented = _documented_elements(declaration, leading_only=True)
        for kind, name in _elements(declaration):
            if (kind, name.lower()) not in documented:
                report.failures.append(
                    f"{where}: {kind} {name} of {declaration.name} is neither named in its "
                    f"comment nor commented itself")
        if changed and comment and candidates[0].leading_comment == comment:
            report.review.append(f"{where}: {declaration.name} changed but its comment did "
                                 "not; confirm the documented contract still holds")


def _private(unit: ada_specs.Unit) -> list[ada_specs.Declaration]:
    return [d for d in unit.declarations if not d.visible]


def _check_private(path: str, unit_name: str, old: list[ada_specs.Declaration],
                   new: list[ada_specs.Declaration], report: Report) -> None:
    """Private parts may not gain undocumented declarations or elements.

    Unlike the visible check, a changed private declaration owes
    documentation only for the elements it adds, so editing historical
    private code (a constant's value, an expression) is not blocked.
    Existing private documentation may not disappear."""
    old_exact = defaultdict(list)
    old_family = defaultdict(list)
    for declaration in old:
        old_exact[_identity(declaration)].append(declaration)
        old_family[_family(declaration)].append(declaration)
    new_exact = Counter(_identity(d) for d in new)
    for declaration in new:
        where = f"{path}:{declaration.line}"
        same = old_exact.get(_identity(declaration), [])
        prior = same if same else old_family.get(_family(declaration), [])
        if len(prior) > 1 or new_exact[_identity(declaration)] > 1:
            # Never guess which of several same-named declarations this is;
            # require documentation of every element no candidate had.
            report.review.append(f"{where}: ambiguous prior private declaration for {declaration.name}")
        if not prior:
            report.source_checked.append(f"{where}: new private {declaration.category} "
                                         f"{unit_name}.{declaration.name}")
            if not declaration.leading_comment:
                report.failures.append(f"{where}: new private {declaration.category} "
                                       f"{declaration.name} has no comment above it")
            added = _elements(declaration)
        else:
            if len(prior) == 1:
                before = prior[0]
                if (before.leading_comment or before.trailing_comment) and not (
                        declaration.leading_comment or declaration.trailing_comment):
                    report.failures.append(f"{where}: existing documentation removed from "
                                           f"private {declaration.name}")
                current = {(k, n.lower()) for k, n in _elements(declaration)}
                lost = (_documented_elements(before) & current) - _documented_elements(declaration)
                for kind, name in sorted(lost):
                    report.failures.append(f"{where}: existing {kind} documentation removed: "
                                           f"private {declaration.name}.{name}")
            known = {(k, n.lower()) for d in prior for k, n in _elements(d)}
            added = [(k, n) for k, n in _elements(declaration) if (k, n.lower()) not in known]
            if added:
                report.source_checked.append(f"{where}: changed private {declaration.category} "
                                             f"{unit_name}.{declaration.name}")
        documented = _documented_elements(declaration, leading_only=True)
        for kind, name in added:
            if (kind, name.lower()) not in documented:
                report.failures.append(f"{where}: new {kind} {name} of private {declaration.name} is "
                                       f"neither named in its comment nor commented itself")


def check_sources(base: Snapshot, head: Snapshot, report: Report) -> None:
    base_units = base.by_unit()
    for spec in sorted(head.specs.values(), key=lambda s: s.path):
        if spec.project is None:
            continue
        unit = spec.unit
        previous = base.specs.get(spec.path)
        if previous is None or previous.unit.name.lower() != unit.name.lower():
            previous = base_units.get(unit.name.lower())
        # GNATdoc does not warn about private types and subtypes, so private
        # parts are checked here for every classified specification, rendered
        # or not; tests and examples need no private documentation.
        if spec.excluded is None:
            _check_private(spec.path, unit.name, _private(previous.unit) if previous is not None else [],
                           _private(unit), report)
        if spec.rendered:
            continue
        described = bool(unit.description_after_is or unit.description_before)
        if previous is None and not described:
            report.failures.append(f"{spec.path}: new {unit.kind} {unit.name} needs a description "
                                   "(a comment after is, or above the unit)")
        elif previous is not None and not described and (
                previous.unit.description_after_is or previous.unit.description_before):
            report.failures.append(f"{spec.path}: existing package description removed: {unit.name}")
        _check_declarations(spec.path, unit.name, previous.unit.visible if previous is not None else [],
                            unit.visible, report)


def check_source_view(root: Path, base: Snapshot, head: Snapshot, report: Report) -> None:
    """Reject stale source-view evidence and list changed authorization."""
    setting, data = head.source_view()
    try:
        if setting is None:
            source_check.settings(head.config)
    except ValueError as error:
        report.failures.append(f"{CONFIG}: {error}")
        return
    if setting is not None:
        directories = head.config.get("sources", {}).get("directories", [])
        try:
            _, problems = source_check.evidence_problems(root, setting, directories)
        except (ada_specs.SpecError, OSError) as error:
            problems = [str(error)]
        if problems:
            report.failures += [f"source-view evidence: {p}" for p in problems]
            report.failures.append(f"source-view evidence does not match the published files; "
                                   f"{source_check.PIN_HINT}")
    before, before_data = base.source_view()
    if (before, before_data) == (setting, data):
        return
    parts = [f"{before.mode if before else 'disabled'} -> {setting.mode if setting else 'disabled'}"]
    for kind, label in (("sources", "specifications"), ("bodies", "bodies"),
                        ("files", "pristine GNATdoc files")):
        old = {k: str(v) for k, v in ((before_data or {}).get(kind) or {}).items()}
        new = {k: str(v) for k, v in ((data or {}).get(kind) or {}).items()}
        added = sorted(new.keys() - old.keys())
        changed = sorted(k for k in new.keys() & old.keys() if new[k] != old[k])
        if kind == "files" and (added or changed):
            parts.append(f"{len(added) + len(changed)} {label} added or changed")
        elif added or changed:
            parts.append(f"{label} newly authorized: {', '.join(added) or 'none'}; changed: "
                         f"{', '.join(changed) or 'none'}")
    report.review.append("source-view authorization evidence changed (independent review: each "
                         "listed file is published whole, private parts and bodies included; "
                         "compare with the `alr -n exec -- make docs-source-pin` report): " + "; ".join(parts))


def check_guides(root: Path, base: Snapshot, head: Snapshot, report: Report) -> None:
    """Reject stale guide evidence and unclassified Markdown; list changed
    authorization for review."""
    try:
        setting = guide_check.settings(head.config)
    except ValueError as error:
        report.failures.append(f"{CONFIG}: {error}")
        return

    def read(path: str) -> bytes | None:
        target = root / path
        return target.read_bytes() if path in head.files and target.is_file() else None

    data, problems = guide_check.load(read(setting.manifest), setting)
    if data is not None:
        problems = guide_check.input_problems(read, data)
    if problems:
        report.failures += [f"guide evidence: {p}" for p in problems]
        report.failures.append("the authored guide evidence does not match the published files; "
                               + guide_check.PIN_HINT)
    unpublished = head.scope.get("unpublished_guides", {})
    published = {g.get("source") for g in data["guides"]} if data is not None else set()
    for path in sorted(f for f in head.files if re.fullmatch(r"docs/[^/]+\.md", f)):
        if path not in published and path not in unpublished:
            report.failures.append(f"{path} is neither published in {guide_check.MANIFEST} nor "
                                   f"listed with a reason under unpublished_guides in {SCOPE}")
    if data is None:
        return
    before = base.authored()[1]
    if before is None:
        before = {"guides": [{"id": i} for i in sorted(base.guide_ids())]}
    if before == data:
        return
    parts = []
    for label, items in guide_check.changes(before, data).items():
        if items:
            shown = ", ".join(items[:12]) + (f" and {len(items) - 12} more" if len(items) > 12 else "")
            parts.append(f"{label}: {shown}")
    report.review.append("authored guide evidence changed (independent review: each listed guide "
                         "and input is published as rendered; compare with the `alr -n exec "
                         "-- make docs-source-pin` report): " + "; ".join(parts))


def check_policy(root: Path, base: str, report: Report) -> None:
    changed = git(root, "diff", "--name-only", "--no-renames", base).split()
    changed += git(root, "ls-files", "--others", "--exclude-standard").split()
    policy = sorted({path for path in changed if POLICY.match(path)})
    if policy:
        report.review.append("documentation checks or policy changed (needs independent "
                             "review): " + ", ".join(policy))


def run(root: Path, revision: str) -> Report:
    try:
        git(root, "rev-parse", "--verify", f"{revision}^{{commit}}")
    except GuardError:
        raise GuardError(f"base revision {revision!r} is not available; fetch it (CI needs "
                         "fetch-depth: 0) or pass DOCS_BASE=<revision>") from None
    base = git(root, "merge-base", "HEAD", revision).strip()
    report = Report(base)
    before, after = snapshot_at(root, base), snapshot_worktree(root)
    check_baseline(before, after, report)
    check_scope(before, after, report)
    check_classification(before, after, report)
    check_sources(before, after, report)
    check_source_view(root, before, after, report)
    check_guides(root, before, after, report)
    check_policy(root, base, report)
    return report
