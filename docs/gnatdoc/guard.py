# SPDX-License-Identifier: Apache-2.0
"""Documentation regression guard (MARKET-DOC-011).

Compares a proposed change (the working tree) with its base revision so that
feature work cannot add documentation debt without it showing up:

* **Gap baseline.** ``coverage-baseline.txt`` may gain entries only for a
  package that enters the rendered coverage scope in this change and whose
  specification code is unchanged from the base. Those entries are historical
  gaps admitted with the package and are reported separately. Every other
  addition is new debt and fails. ``make docs-coverage`` then requires the
  measured gaps to equal the baseline, so a new undocumented declaration,
  parameter, return value, component or literal in the measured scope fails.
* **Scope.** A package that was published, or measured, must stay so; a
  specification may not be newly hidden by an exclusion rule; a compiled
  example guide may not disappear. Each such reduction fails unless this
  change adds a matching ``scope_reductions`` record (with a reason) to
  ``api-scope.json`` for the owner to approve in review.
* **Classification.** Every new specification and every ``gpr/*.gpr``
  project must be classified in ``api-scope.json``.
* **Source-level check.** Outside the rendered coverage scope (deferred
  components, applications, and private units), each new or changed visible
  declaration needs a comment above it, and each new parameter, discriminant,
  component or literal must have its own comment or be named in the
  declaration's comment. A new specification needs a package description.
  This is a lexical presence check: unlike ``make docs-coverage``, which
  measures what GNATdoc renders, it cannot show that a comment is attached
  the way GNATdoc would attach it, and neither check shows that the text is
  correct. Review does that.

Existing undocumented declarations that a change does not touch are not
reported, so historical debt in deferred components does not block
unrelated work.
"""
from __future__ import annotations

import json
import re
import subprocess
from dataclasses import dataclass, field
from pathlib import Path

import ada_specs

SCOPE = "docs/gnatdoc/api-scope.json"
BASELINE = "docs/gnatdoc/coverage-baseline.txt"
SITE_MAP = "docs/gnatdoc/site-map.json"
RENDERED = ("published", "measured")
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
    site_map: dict
    specs: dict[str, Spec] = field(default_factory=dict)
    texts: dict[str, str] = field(default_factory=dict)
    unreadable: list[str] = field(default_factory=list)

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
    snapshot = Snapshot(label, files, scope, _baseline_lines(optional(BASELINE, "")),
                        json.loads(optional(SITE_MAP, '{"guides": []}')))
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
        else:
            report.admissions.append(line)


def _code(text: str) -> list[tuple[str, str]]:
    return [(t.kind, t.low) for t in ada_specs.code_tokens(text)]


def _reduction_key(record: dict) -> tuple[str, str, str] | None:
    for kind in ("unit", "file", "guide"):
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
    head_guides = {g["id"] for g in head.site_map.get("guides", [])}
    for guide in base.site_map.get("guides", []):
        if guide.get("example") and guide["id"] not in head_guides:
            found.append((("guide", guide["id"].lower(), "removed"),
                          f"compiled example guide {guide['id']}: published -> removed"))
    base_records = base.scope.get("scope_reductions", [])
    records = {}
    for record in head.scope.get("scope_reductions", []):
        if record in base_records:
            continue
        key = _reduction_key(record)
        if key is None or not str(record.get("reason", "")).strip():
            report.failures.append(f"{SCOPE}: scope_reductions record needs unit, file or guide, "
                                   f"to and reason: {record}")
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


def check_sources(base: Snapshot, head: Snapshot, report: Report) -> None:
    base_units = base.by_unit()
    for spec in sorted(head.specs.values(), key=lambda s: s.path):
        if spec.project is None or spec.rendered:
            continue
        unit = spec.unit
        previous = base.specs.get(spec.path)
        if previous is None or previous.unit.name.lower() != unit.name.lower():
            previous = base_units.get(unit.name.lower())
        if previous is None and not (unit.description_after_is or unit.description_before):
            report.failures.append(f"{spec.path}: new {unit.kind} {unit.name} needs a description "
                                   "(a comment after `is`, or above the unit)")
        old = previous.unit.visible if previous is not None else []
        old_code = {d.code for d in old}
        for declaration in unit.visible:
            if declaration.code in old_code:
                continue
            same = [d for d in old if (d.category, d.name.lower())
                    == (declaration.category, declaration.name.lower())]
            change = "changed" if same else "new"
            where = f"{spec.path}:{declaration.line}"
            report.source_checked.append(f"{where}: {change} {declaration.category} "
                                         f"{unit.name}.{declaration.name}")
            comment = declaration.leading_comment
            if not comment:
                report.failures.append(f"{where}: {change} {declaration.category} "
                                       f"{declaration.name} has no comment above it")
            known = {name.lower() for d in same for _, name in _elements(d)}
            words = {w.lower() for w in WORD.findall(comment)}
            for kind, name in _elements(declaration):
                if (name.lower() in known or declaration.element_comments.get(name.lower())
                        or name.lower() in words):
                    continue
                report.failures.append(
                    f"{where}: {kind} {name} of {declaration.name} is neither named in its "
                    f"comment (for example `@{'param' if kind == 'parameter' else 'field'} "
                    f"{name} ...`) nor commented itself")
            if comment and len(same) == 1 and same[0].leading_comment == comment:
                report.review.append(f"{where}: {declaration.name} changed but its comment did "
                                     "not; confirm the documented contract still holds")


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
    check_policy(root, base, report)
    return report
