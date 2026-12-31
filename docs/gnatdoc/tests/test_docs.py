# SPDX-License-Identifier: Apache-2.0
"""Offline tests for the documentation tooling (no GNATdoc or network)."""
from __future__ import annotations

import functools
import hashlib
import http.server
import json
import os
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import textwrap
import threading
import unittest
from collections import Counter
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import ada_names  # noqa: E402
import ada_specs  # noqa: E402
import coverage  # noqa: E402
import docs  # noqa: E402
import guard  # noqa: E402
import guide_check  # noqa: E402
import pages  # noqa: E402
import site_check  # noqa: E402
import source_check  # noqa: E402


def write(root: Path, name: str, text: str) -> Path:
    path = root / name
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(textwrap.dedent(text).lstrip("\n"), encoding="utf-8")
    return path


class SpecScannerTests(unittest.TestCase):
    def scan(self, text: str, name: str = "demo.ads") -> ada_specs.Unit:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            return ada_specs.scan(write(root, name, text), root)

    def test_visible_and_private_declarations(self):
        unit = self.scan("""
            --  SPDX-License-Identifier: Apache-2.0

            with Ada.Strings.Unbounded;
            private with Demo.Hidden;

            package Demo is
               --  Purpose of the package.

               --  Distinct decimal price.
               type Price is delta 0.01 digits 10;
               A, B : exception;
               Limit : constant := 4;
               Name : constant String := "x;y";
               function Image (Item : Price; Width : Natural := Character'Pos (';')) return String;

               procedure Reset (Item : in out Price) is null;
            private
               Hidden : constant Integer := Price'Digits;
            end Demo;
            """)
        self.assertEqual(unit.name, "Demo")
        self.assertFalse(unit.private_unit)
        self.assertTrue(unit.license_header)
        self.assertEqual(unit.description_after_is, "Purpose of the package.")
        self.assertEqual(unit.withs, ["Ada.Strings.Unbounded", "Demo.Hidden"])
        visible = {d.name: d for d in unit.visible}
        self.assertEqual(list(visible), ["Price", "A", "B", "Limit", "Name", "Image", "Reset"])
        self.assertEqual(visible["Price"].leading_comment, "Distinct decimal price.")
        self.assertEqual(visible["A"].category, "exception")
        self.assertEqual(visible["Limit"].kind, "named number")
        self.assertEqual(visible["Name"].kind, "constant")
        self.assertEqual(visible["Image"].parameters, ["Item", "Width"])
        self.assertTrue(visible["Image"].returns)
        self.assertEqual(visible["Image"].leading_comment, "")   # blank line above
        self.assertEqual(visible["Reset"].modifiers, ["null"])
        self.assertEqual([d.name for d in unit.declarations if not d.visible], ["Hidden"])
        self.assertEqual(unit.private_line, 17)

    def test_records_variants_enumerations_and_overriding(self):
        unit = self.scan("""
            package Demo.Child is
               type Kind is (Alpha, Beta, 'c');
               type Sample (Ready : Boolean := False) is record
                  case Ready is
                     when True =>
                        At_Time, Amount : Integer;
                     when False => null;
                  end case;
               end record;
               type Store is limited interface;
               procedure Open (Item : in out Store) is abstract;
               overriding procedure Close (Item : in out Store);
               package Vectors is new Ada.Containers.Vectors (Positive, Integer);
               type Empty is null record;
            end Demo.Child;
            """)
        decls = {d.name: d for d in unit.visible}
        self.assertEqual(decls["Kind"].literals, ["Alpha", "Beta", "'c'"])
        self.assertEqual(decls["Sample"].kind, "record")
        self.assertEqual(decls["Sample"].discriminants, ["Ready"])
        self.assertEqual(decls["Sample"].components, ["At_Time", "Amount"])
        self.assertEqual(decls["Store"].kind, "interface")
        self.assertEqual(decls["Open"].modifiers, ["abstract"])
        self.assertEqual(decls["Close"].modifiers, ["overriding"])
        self.assertEqual(decls["Vectors"].category, "instantiation")
        self.assertEqual(decls["Empty"].kind, "null record")
        self.assertIsNone(unit.private_line)

    def test_private_units_and_description_before_header(self):
        unit = self.scan("""
            --  Helper that is not part of the public API.
            private package Demo.Hidden is
               procedure Run;
            end Demo.Hidden;
            """)
        self.assertTrue(unit.private_unit)
        self.assertEqual(unit.description_before, "Helper that is not part of the public API.")

    def test_element_comments_and_code_signatures(self):
        unit = self.scan("""
            package Demo is
               --  Runs.
               procedure Run (Count : Natural;  -- passes
                              Fast  : Boolean);
               type Mode is (
                  --  Quick.
                  Quick,
                  Slow);
               type Kind is (A, B);  -- shared
               type State (Size : Natural) is record
                  --  Items held.
                  Items, Spare : Natural;
                  Flag : Boolean;  -- set when full
                  Other : Integer;
               end record;
               package Nested is
                  X : constant := 1;
               end Nested;
            end Demo;
            """)
        decls = {d.name: d for d in unit.visible}
        self.assertEqual(decls["Run"].element_comments, {"count": True, "fast": False})
        self.assertEqual(decls["Mode"].element_comments, {"quick": True, "slow": False})
        self.assertEqual(decls["Kind"].element_comments, {"a": False, "b": False})
        self.assertEqual(decls["State"].element_comments,
                         {"size": False, "items": True, "spare": True, "flag": True, "other": False})
        self.assertEqual(decls["Run"].code[:4], ("procedure", "run", "(", "count"))
        self.assertEqual(decls["Nested"].code, ("package", "nested", "is"))
        self.assertEqual(decls["X"].code, ("x", ":", "constant", ":=", "1", ";"))
        same = self.scan("package Demo is\n   PROCEDURE RUN (COUNT : NATURAL; FAST : BOOLEAN);\nend Demo;\n")
        self.assertEqual(same.visible[0].code, decls["Run"].code)

    def test_unterminated_package_fails_closed(self):
        with self.assertRaises(ada_specs.SpecError):
            self.scan("package Demo is\n   procedure Run;\n")


def native(package: str, description: str, sections: list[tuple[str, str, str, str, str]],
           categories: dict[str, list[str]]) -> str:
    """Minimal page in GNATdoc 26.0.0's HTML shape.

    ``sections`` holds (anchor, name, code, prose, element markup)."""
    lists = "".join(f"<h3>{title}</h3><ul>" +
                    "".join(f"<li><a href=#{a}>x</a>" for a in anchors) + "</ul>"
                    for title, anchors in categories.items())
    body = "".join(f"<h4 id={a}>{n}</h4><pre class=ada-code-snippet><code>{c}\n</code></pre>"
                   f"{('<p>' + p) if p else ''}{e}" for a, n, c, p, e in sections)
    return (f"<!DOCTYPE html>\n<html class=main>\n<link rel=stylesheet href=gnatdoc.css>"
            f"<body class=content><h1>{package}</h1><h2>Entities</h2>{lists}"
            f"<h2>Description</h2>{('<p>' + description) if description else ''}{body}")


A1, A2, A3, A4 = ("a" * 64, "b" * 64, "c" * 64, "d" * 64)


class CoverageTests(unittest.TestCase):
    def test_library_generic_formals_are_inventoried_and_measured(self):
        source = ("generic\n   type T is private;\n   with function Build return T;\n"
                  "   A, B : Natural;\npackage Demo is\nend Demo;\n")
        unit = ada_specs.scan_text(source, "demo.ads")
        self.assertEqual(unit.generic_formals, ["T", "Build", "A", "B"])
        page = coverage.parse_page(native("Demo", "Purpose.", [
            (A1, "T", "type T is private;", "Value type.", ""),
            (A2, "Build", "function Build (X : T) return T", "", "<h5>Parameters</h5><dl><dt>X<dd></dl>"),
        ], {"Generic formal parameters": [A1, A2]}), "demo.html")
        result = coverage.measure({"Demo": page})
        self.assertEqual(result.packages["Demo"]["declarations"]["generic formals"], [1, 2])
        self.assertEqual(result.gaps, ["Demo | function Build (X : T) return T | description",
                                       "Demo | function Build (X : T) return T | parameter X"])

    def page(self, description="Purpose."):
        return coverage.parse_page(native("Demo", description, [
            (A1, "Image", "function Image (Item : Kind) return String", "",
             "<h5>Parameters</h5><dl><dt>Item<dd></dl><h5>Return Value</h5><dl><dd></dl>"),
            (A2, "Image", "function Image (Item : Level) return String", "Level text.",
             "<h5>Parameters</h5><dl><dt>Item<dd>The level.</dl><h5>Return Value</h5><dl><dd>Text.</dl>"),
            (A3, "Kind", "type Kind is (Alpha, Beta);", "Kinds.",
             "<h5>Enumeration Literal</h5><dl><dt>Alpha<dd>First.<dt>Beta<dd></dl>"),
            (A4, "Failed", "Failed : exception;", "", ""),
        ], {"Subprograms": [A1, A2], "Simple Types": [A3], "Exceptions": [A4]}), "demo.html")

    def test_overloads_have_distinct_line_free_identities(self):
        result = coverage.measure({"Demo": self.page()})
        self.assertEqual(result.gaps, sorted([
            "Demo | exception Failed | description",
            "Demo | function Image (Item : Kind) return String | description",
            "Demo | function Image (Item : Kind) return String | parameter Item",
            "Demo | function Image (Item : Kind) return String | return value",
            "Demo | type Kind | literal Beta",
        ]))
        row = result.packages["Demo"]
        self.assertEqual(row["declarations"]["subprograms"], [1, 2])
        self.assertEqual(row["elements"]["literal"], [1, 2])
        self.assertEqual(result.warnings_expected, Counter({
            ("Demo", "entity", "image"): 1, ("Demo", "entity", "failed"): 1,
            ("Demo", "parameter", "item"): 1, ("Demo", "return value", "image"): 1,
            ("Demo", "literal", "beta"): 1}))

    def test_license_header_and_double_attribution_are_not_descriptions(self):
        self.assertEqual(coverage.description_state(self.page("SPDX-License-Identifier: Apache-2.0")),
                         "license-header")
        self.assertEqual(coverage.description_state(self.page("Kinds.")), "shared-with-declaration")
        self.assertEqual(coverage.description_state(self.page("")), "absent")
        gaps = coverage.measure({"Demo": self.page("Kinds.")}).gaps
        self.assertIn("Demo | package | description (shared-with-declaration)", gaps)

    def test_unknown_native_shapes_fail_closed(self):
        markup = native("Demo", "", [(A1, "Run", "procedure Run", "", "")], {"Entries": [A1]})
        with self.assertRaises(coverage.NativeShapeError):
            coverage.parse_page(markup, "demo.html")
        markup = native("Demo", "", [(A1, "Run", "procedure Run", "",
                                      "<h5>Formals</h5><dl><dt>X<dd></dl>")], {"Subprograms": [A1]})
        with self.assertRaises(coverage.NativeShapeError):
            coverage.parse_page(markup, "demo.html")

    def test_ratchet_and_baseline_file(self):
        self.assertEqual(coverage.ratchet(["a", "b"], ["b", "c"]), (["a"], ["c"]))
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "baseline.txt"
            coverage.write_baseline(path, ["z", "a"])
            self.assertEqual(coverage.read_baseline(path), ["a", "z"])
            path.write_text("# comment\na\na\n", encoding="utf-8")
            with self.assertRaises(ValueError):
                coverage.read_baseline(path)


class WarningTests(unittest.TestCase):
    def test_classification_by_visibility(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            public = ada_specs.scan(write(root, "src/demo.ads", """
                package Demo is
                   function Value (X : Integer) return Integer;
                private
                   procedure Hidden;
                end Demo;
                """), root)
            private = ada_specs.scan(write(root, "src/demo-inner.ads", """
                private package Demo.Inner is
                   procedure Run;
                end Demo.Inner;
                """), root)
        log = "\n".join([
            "demo.ads:2:13: warning: entity `Value` is not documented",
            "demo.ads:2:13: warning: parameter `X` is not documented",
            "demo.ads:2:13: warning: return value is not documented",
            "demo.ads:4:14: warning: entity `Hidden` is not documented",
            "demo-inner.ads:2:14: warning: entity `Run` is not documented",
            'demo.gpr:3:23: warning: object directory "obj" not found',
            "demo.ads:2:13: warning: something new",
        ])
        classes, found, unknown = docs.classify_warnings(log, {public.path: public, private.path: private})
        self.assertEqual(classes, Counter({"public": 3, "private part": 1, "private unit": 1,
                                           "project environment": 1}))
        self.assertEqual(found, Counter({("Demo", "entity", "value"): 1, ("Demo", "parameter", "x"): 1,
                                         ("Demo", "return value", "value"): 1}))
        self.assertEqual(unknown, ["demo.ads:2:13: warning: something new"])

    def test_package_renaming_trace_must_match_a_declared_renaming(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            unit = ada_specs.scan(write(root, "src/demo.ads", """
                package Demo is
                   --  Shorter name for the bars package.
                   package B renames Market.Bars;
                   procedure Run;
                end Demo;
                """), root)
        log = "\n".join([
            '<PackageRenamingDecl ["B"] demo.ads:3:4-3:33>',
            '<PackageRenamingDecl ["C"] demo.ads:3:4-3:33>',
            '<PackageRenamingDecl ["B"] other.ads:3:4-3:33>',
        ])
        classes, found, unknown = docs.classify_warnings(log, {unit.path: unit})
        self.assertEqual(classes, Counter({"package renaming (not rendered)": 1}))
        self.assertEqual(found, Counter())
        self.assertEqual(unknown, ['<PackageRenamingDecl ["C"] demo.ads:3:4-3:33>',
                                   '<PackageRenamingDecl ["B"] other.ads:3:4-3:33>'])

    def test_package_renamings_are_not_rendered_but_need_comments(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            unit = ada_specs.scan(write(root, "src/demo.ads", """
                package Demo is
                   --  Demo package.

                   --  Shorter name for the bars package.
                   package B renames Market.Bars;
                   package F renames Market.Fixtures;
                   --  Renamed procedure; GNATdoc renders it.
                   procedure Go renames Run;
                end Demo;
                """), root)
        self.assertEqual([d.name for d in docs.rendered_declarations(unit)], ["Go"])
        self.assertEqual(docs.unrendered_problems({unit.path: unit}), [
            "src/demo.ads:6: package renaming F has no comment above it (GNATdoc 26.0.0 does not "
            "render package renamings, so this is checked lexically)"])

    def test_exception_tags_name_the_simple_exception(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            unit = ada_specs.scan(write(root, "src/demo.ads", """
                package Demo is
                   --  Demo package.

                   --  Runs.
                   --  @exception Costs.Invalid Bad cost.
                   --  @exception Invalid (Costs.Invalid) Bad cost.
                   --  @exception Failed Stops. Nothing is kept.
                   procedure Run;
                end Demo;
                """), root)
            with mock.patch.object(docs, "ROOT", root):
                problems = docs.exception_tag_problems({unit.path: unit})
        self.assertEqual(problems, ['src/demo.ads:5: `@exception Costs.Invalid` renders as "Costs"; '
                                    "write the simple name and its package in parentheses"])
        # The rule holds for every specification, measured or not.
        everything = [ada_specs.scan(docs.ROOT / path, docs.ROOT) for path in docs.tracked_specs()]
        self.assertEqual(docs.exception_tag_problems({u.path: u for u in everything}), [])

    def test_undocumented_private_items_fail_the_measurement(self):
        measurement = mock.Mock(warnings_expected=Counter(), gaps=[], packages=[])
        for count, expected in ((0, None), (2, "GNATdoc reports 2 undocumented private-part items")):
            classes = Counter({"private part": count}) if count else Counter()
            with self.subTest(count), tempfile.TemporaryDirectory() as tmp, \
                    mock.patch.multiple(docs, ROOT=Path(tmp), REPORTS=Path(tmp), OUT=Path(tmp) / "out",
                                        BASELINE=write(Path(tmp), "baseline.txt", ""),
                                        gnatdoc_tool=mock.Mock(return_value={"path": "", "version": ""}),
                                        remove=mock.Mock(), coverage_exclusions=mock.Mock(return_value=[]),
                                        run_gnatdoc=mock.Mock(return_value=""), git_identity=mock.Mock(return_value={}),
                                        projects_with=mock.Mock(return_value=[]),
                                        project_names=mock.Mock(return_value=[]),
                                        coverage_markdown=mock.Mock(return_value=""),
                                        classify_warnings=mock.Mock(return_value=(classes, Counter(), []))), \
                    mock.patch.object(coverage, "read_site", return_value={}), \
                    mock.patch.object(coverage, "measure", return_value=measurement), \
                    mock.patch.object(coverage, "read_baseline", return_value=[]), \
                    mock.patch("builtins.print"):
                args = mock.Mock(gnatdoc="", write_baseline=False)
                if expected is None:
                    docs.cmd_coverage(args)
                else:
                    with self.assertRaisesRegex(docs.DocsError, expected):
                        docs.cmd_coverage(args)


    def test_lexical_findings_fail_the_measurement(self):
        measurement = mock.Mock(warnings_expected=Counter(), gaps=[], packages=[])
        for check in ("unrendered_problems", "exception_tag_problems"):
            with self.subTest(check), tempfile.TemporaryDirectory() as tmp, \
                    mock.patch.multiple(docs, ROOT=Path(tmp), REPORTS=Path(tmp), OUT=Path(tmp) / "out",
                                        gnatdoc_tool=mock.Mock(return_value={"path": "", "version": ""}),
                                        coverage_exclusions=mock.Mock(return_value=[]),
                                        remove=mock.Mock(), run_gnatdoc=mock.Mock(return_value=""),
                                        git_identity=mock.Mock(return_value={}),
                                        projects_with=mock.Mock(return_value=[]),
                                        project_names=mock.Mock(return_value=[]),
                                        coverage_markdown=mock.Mock(return_value=""),
                                        classify_warnings=mock.Mock(return_value=(Counter(), Counter(), []))), \
                    mock.patch.object(docs, check, return_value=["found by the check"]), \
                    mock.patch.object(coverage, "read_site", return_value={}), \
                    mock.patch.object(coverage, "measure", return_value=measurement), \
                    mock.patch("builtins.print"):
                with self.assertRaisesRegex(docs.DocsError, "found by the check"):
                    docs.cmd_coverage(mock.Mock(gnatdoc="", write_baseline=False))


class CheckCommandTests(unittest.TestCase):
    """``docs-check`` acts on what each of its parts reports."""

    def run_check(self, unit: ada_specs.Unit, omissions: list[list], reviewed: list[str], unlinked=(), names=()):
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp)
            write(out, "site/index.html", "")
            write(out, "gnatdoc-publication.log", "")
            facts = mock.Mock()
            facts.as_json.return_value = {
                "source_body_omissions": {}, "source_unlinked_declarations": list(unlinked),
                "source_operations_without_body_link": omissions, "source_pages": 0, "source_lines": 0,
                "source_package_links": 0, "source_declaration_links": 0, "source_body_links": 0}
            site = mock.Mock(return_value=([], {"package_pages": 1, "files": 1, "links_checked": 0,
                                                "search_records": 0}))
            setting = source_check.Settings(2, source_check.MODES[2], "m.json", "0" * 64)
            with mock.patch.multiple(
                    docs, ROOT=out, OUT=out, REPORTS=out, scope_problems=mock.Mock(return_value=[]),
                    gnatdoc_tool=mock.Mock(return_value={"path": ""}),
                    enhancer_tool=mock.Mock(return_value={"path": ""}),
                    produce=mock.Mock(return_value=(out / "native", out / "site", {}, "")),
                    projects_with=mock.Mock(return_value=[]), scan_dirs=mock.Mock(return_value={"u": unit}),
                    tracked_specs=mock.Mock(return_value=[]), tracked_files=mock.Mock(return_value=[]),
                    load_json=mock.Mock(return_value={"guide_url_prefix": "x",
                                                      "unresolved_body_links": reviewed,
                                                      "unlinked_declarations": list(names)}),
                    read_file=mock.Mock(), guide_settings=mock.Mock(),
                    source_settings=mock.Mock(return_value=setting), git_identity=mock.Mock(return_value={}),
                    source_directories=mock.Mock(return_value=[])), \
                    mock.patch.object(guide_check, "load", return_value=(None, [])), \
                    mock.patch.object(source_check, "evidence_problems",
                                      return_value=({"sources": {}, "bodies": {}}, [])), \
                    mock.patch.object(source_check, "native_problems", return_value=[]), \
                    mock.patch.object(source_check, "page_problems", return_value=([], facts)), \
                    mock.patch.object(site_check, "check_site", site), mock.patch("builtins.print"):
                docs.cmd_check(mock.Mock(gnatdoc=""))
        return site.call_args.kwargs["declarations"]

    def test_generic_formals_renamings_and_reviewed_omissions(self):
        text = """generic
               type Element is private;
            package Demo is
               --  Money.
               package Money renames Lib.Money;
               procedure Go;
            end Demo;"""
        unit = ada_specs.scan_text(text, "demo.ads")
        one, two, three = (f"procedure demo.run (x : {t})" for t in ("lib.a", "lib.b", "lib.c"))

        def omitted(*names: str) -> list[list]:
            return [["Demo", "Run", line, source_check.UNRESOLVED, 1, name] for line, name in enumerate(names, 3)] \
                + [["Demo", "Own", 7, "renaming", 0, ""]]
        unresolved, run = omitted(one, two), [one, two]
        self.assertEqual(self.run_check(unit, unresolved, run), {"Demo": ["Go", "Element"]})
        # The reviewed overloads, not only their number: with the same name and
        # count, another overload that loses its link is a failure.
        for found, reviewed, message in (
                (omitted(one, three), run, rf"{re.escape(three)} has no body link .* does not list it"),
                (omitted(one, three), run, rf"unresolved_body_links: {re.escape(two)} has that link now"),
                (omitted(one, two, three), run, rf"{re.escape(three)} has no body link"),
                (omitted(one), run, rf"{re.escape(two)} has that link now"),
                (unresolved, [one], rf"{re.escape(two)} has no body link"),
                (unresolved, [one, two, two], rf"lists {re.escape(two)} 2 times"),
                (omitted(one, one), [one], rf"{re.escape(one)}: 2 declarations share this identity"),
                (unresolved, ["Demo.Run", "Demo.Run"], rf"{re.escape(one)} has no body link"),
                (unresolved, {one: "", two: ""}, "must be a list of identities")):
            with self.subTest(message), self.assertRaisesRegex(docs.DocsError, message):
                self.run_check(unit, found, reviewed)
        failure = ["Demo", "Failure", "exception", ""]
        mark, inner = "constant demo.mark", "constant demo.inner.mark"
        constant = ["Demo", "Mark", "constant", mark]
        self.run_check(unit, unresolved, run, [failure, constant], [mark])
        for found, reviewed, message in (
                ([failure, constant], [], f"{mark} has no specification link"),
                ([failure], [mark], f"unlinked_declarations: {mark} has that link now"),
                ([["Demo", "Mark", "constant", inner]], [mark], f"{inner} has no specification link"),
                ([constant, constant], [mark], f"{mark}: 2 declarations share this identity"),
                ([constant], [mark, mark], f"unlinked_declarations lists {mark} 2 times")):
            with self.subTest(message), self.assertRaisesRegex(docs.DocsError, message):
                self.run_check(unit, unresolved, run, found, reviewed)
        bare = ada_specs.scan_text(text.replace("--  Money.", ""), "demo.ads")
        with self.assertRaisesRegex(docs.DocsError, "package renaming Money has no comment"):
            self.run_check(bare, unresolved, run)


class MeasurementEnvironmentTests(unittest.TestCase):
    """The coverage closure, its exclusions and the publication isolation."""

    def test_closure_follows_imports_beside_the_importer_then_the_search_path(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            top = write(root, "repo/docs/top.gpr", """
                with "../gpr/lib.gpr";
                limited with "../gpr/other";
                abstract project Top is
                end Top;
                """)
            write(root, "repo/gpr/lib.gpr", 'with "dep.gpr";\nwith "absent.gpr";\nproject Lib is end Lib;\n')
            write(root, "repo/gpr/other.gpr", "project Other is end Other;\n")
            dep = write(root, "cache/dep/dep.gpr", 'with "config/dep_config.gpr";\nproject Dep is end Dep;\n')
            write(root, "cache/dep/config/dep_config.gpr", "abstract project Dep_Config is end Dep_Config;\n")
            closure, missing = docs.project_closure(str(top), search_path=str(dep.parent))
            self.assertEqual([p.relative_to(root.resolve()).as_posix() for p in closure], [
                "cache/dep/config/dep_config.gpr", "cache/dep/dep.gpr", "repo/docs/top.gpr",
                "repo/gpr/lib.gpr", "repo/gpr/other.gpr"])
            self.assertEqual(missing, ["lib.gpr imports absent.gpr"])
            closure, missing = docs.project_closure(str(top), search_path="")
            self.assertEqual(missing, ["lib.gpr imports absent.gpr", "lib.gpr imports dep.gpr"])

    def test_exclusions_are_the_unmeasured_projects_of_the_closure(self):
        # market_server.gpr is an excluded application; market_filesystem.gpr
        # is measured.
        closure = [docs.ROOT / docs.COVERAGE_GPR, docs.ROOT / docs.PUBLICATION_GPR,
                   docs.ROOT / "gpr" / "market_storage.gpr", docs.ROOT / "gpr" / "market_filesystem.gpr",
                   docs.ROOT / "gpr" / "market_server.gpr",
                   Path("/cache/sparrow_sqlite/sparrow_sqlite.gpr")]
        with mock.patch.object(docs, "project_closure", return_value=([p.resolve() for p in closure], [])):
            self.assertEqual(docs.coverage_exclusions(), [
                (docs.ROOT / "gpr" / "market_server.gpr").resolve(),
                Path("/cache/sparrow_sqlite/sparrow_sqlite.gpr").resolve()])

    def test_missing_alire_dependencies_explain_how_to_measure(self):
        with mock.patch.object(docs, "project_closure",
                               return_value=([], ["market_storage.gpr imports sparrow_sqlite.gpr"])):
            with self.assertRaises(docs.DocsError) as raised:
                docs.coverage_exclusions()
        self.assertIn("market_storage.gpr imports sparrow_sqlite.gpr", str(raised.exception))
        self.assertIn("alr -n exec -- make docs-coverage", str(raised.exception))

    def test_publication_exclusions_leave_only_published_projects(self):
        closure = [docs.ROOT / docs.PUBLICATION_GPR] + [
            docs.ROOT / "gpr" / name for name in ("market_storage.gpr", "market_filesystem.gpr",
                                                  "market_optimization.gpr")] + [
            Path("/cache/sparrow_json/sparrow_json.gpr")]
        with mock.patch.object(docs, "project_closure", return_value=([p.resolve() for p in closure], [])):
            excluded = docs.publication_exclusions()
        self.assertEqual(docs.project_names(excluded), [
            "gpr/market_filesystem.gpr", "gpr/market_optimization.gpr",
            "sparrow_json.gpr (Alire dependency)"])
        self.assertTrue(docs.exclusion_argument(excluded)[1].startswith("MARKET_DOCS_EXCLUDED_PROJECTS=/"))

    def test_gnatdoc_receives_the_publication_exclusions(self):
        with tempfile.TemporaryDirectory() as tmp, \
                mock.patch.multiple(docs, remove=mock.Mock(), REPORTS=Path(tmp),
                                    publication_exclusions=mock.Mock(return_value=[Path("/x/internal.gpr")])), \
                mock.patch.object(docs, "run_gnatdoc", side_effect=docs.DocsError("stop")) as gnatdoc:
            with self.assertRaisesRegex(docs.DocsError, "stop"):
                docs.produce(Path(tmp), "publication", "", "")
        self.assertIn(("-X", "MARKET_DOCS_EXCLUDED_PROJECTS=/x/internal.gpr"), gnatdoc.call_args.args)

    def test_project_imports_are_read_in_every_form(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = write(Path(tmp), "a.gpr", 'with "one.gpr", "two";\nWith "three.gpr";\n'
                         'limited with\n  "four.gpr";\n--  with "never.gpr";\n'
                         'with "five.gpr", --  a note; and more\n  "six.gpr";project A extends all "base.gpr" is\n'
                         'end A;\n')
            self.assertEqual(docs.gpr_imports(path), [
                "one.gpr", "two.gpr", "three.gpr", "four.gpr", "five.gpr", "six.gpr", "base.gpr"])

    def scope_findings(self, edit=lambda scope: None, extra: dict[str, list[str]] | None = None):
        """What ``scope_problems`` reports after editing the scope record or
        adding imports to a project file."""
        scope, load, imports = docs.load_json(docs.SCOPE), docs.load_json, docs.gpr_imports
        edit(scope)
        with mock.patch.object(docs, "load_json",
                               side_effect=lambda p: scope if p == docs.SCOPE else load(p)), \
                mock.patch.object(docs, "gpr_imports",
                                  side_effect=lambda p: imports(p) + (extra or {}).get(p.name, [])):
            return docs.scope_problems()

    def test_publication_dependencies_are_recorded_for_each_importer(self):
        def record(name, **fields):
            return lambda scope: scope["publication_dependencies"].setdefault(name, {}).update(fields)
        prefix, unrecorded = "publication_dependencies: ", "which is not published and not recorded for it"
        self.assertEqual(self.scope_findings(), [])
        # A new dependency, a recorded one of another library, and a
        # repository project that is not published.
        for name, shown in (("curl.gpr", "curl.gpr"), ("sparrow_json.gpr", "sparrow_json.gpr"),
                            ("market_filesystem.gpr", "gpr/market_filesystem.gpr")):
            with self.subTest(name):
                self.assertEqual(self.scope_findings(extra={"market_framework.gpr": [name]}), [
                    f"{prefix}market_framework.gpr imports {shown}, {unrecorded}"])
        # The closure continues through unpublished projects.
        self.assertEqual(self.scope_findings(extra={"market_optimization.gpr": ["curl.gpr", "market_filesystem.gpr"]}), [
            f"{prefix}market_optimization.gpr imports curl.gpr, {unrecorded}",
            f"{prefix}market_optimization.gpr imports gpr/market_filesystem.gpr, {unrecorded}"])
        self.assertEqual(self.scope_findings(lambda s: s["publication_dependencies"].pop("sparrow_json.gpr")), [
            f"{prefix}market_session_calendar.gpr imports sparrow_json.gpr, {unrecorded}"])
        self.assertEqual(self.scope_findings(record("curl.gpr", importers=["market_replay.gpr"], reason="x")), [
            f"{prefix}market_replay.gpr does not import curl.gpr"])
        self.assertEqual(self.scope_findings(record("sparrow_json.gpr", reason=" ")), [
            f"{prefix}sparrow_json.gpr needs importers and a reason"])

    def test_dependencies_outside_the_repository_are_rejected(self):
        real = docs.project_closure
        with mock.patch.object(docs, "project_closure", side_effect=lambda *a, **k: (
                real(*a, **k)[0] + [Path("/elsewhere/other.gpr")], real(*a, **k)[1])):
            self.assertEqual(docs.dependency_problems(docs.load_json(docs.SCOPE)), [
                f"{docs.PUBLICATION_GPR} imports a project outside the repository: other.gpr"])

    def test_only_supported_libraries_are_published(self):
        def edit(scope):
            next(p for p in scope["projects"] if p["gpr"] == "gpr/market_storage.gpr")["support"] = "component"
        self.assertIn("gpr/market_storage.gpr is published but is not a supported library (component)",
                      self.scope_findings(edit))

    def test_missing_alire_dependencies_explain_how_to_publish(self):
        with mock.patch.object(docs, "project_closure",
                               return_value=([], ["market_storage.gpr imports sparrow_sqlite.gpr"])):
            with self.assertRaises(docs.DocsError) as raised:
                docs.publication_exclusions()
        self.assertIn("alr -n exec -- make docs-check", str(raised.exception))


class SiteCheckTests(unittest.TestCase):
    def build(self, root: Path) -> tuple[Path, Path]:
        site, repo = root / "site", root / "repo"
        write(repo, "docs/guide.md", "# Guide\n")
        page = f"{A1}.html"
        write(site, "index.html",
              '<a href="api/index.html">API</a><a href="guides/g.html">G</a>'
              '<a href="https://example.test/repo/blob/main/docs/guide.md">Guide</a>')
        write(site, "assets/gnatdoc-guides.css", "")
        write(site, "guides/g.html", '<a href="../index.html">Home</a>')
        index = json.dumps({"schema_version": 1, "records": [{"href": page + "#" + A2}]})
        write(site, "api/gnatdoc-search-index.json", index)
        digest = hashlib.sha256(index.encode()).hexdigest()
        write(site, "api/index.html",
              f'<div data-schema="1" data-sha256="{digest}" data-count="1"></div>'
              f'<a href="{page}">Demo</a><a href="#top">top</a><p id="top">')
        for asset in ("gnatdoc.css", "gnatdoc-theme.css", "gnatdoc-navigation.js",
                      "gnatdoc-search.css", "presentation.json"):
            write(site, f"api/{asset}", "")
        write(site, f"api/{page}", f"<h1>Demo</h1><h4 id={A2}>Run</h4>")
        return site, repo

    def check(self, site: Path, repo: Path):
        return site_check.check_site(site, packages={"Demo"}, guides=["g"],
                                     portal_files=frozenset({"index.html", "assets/gnatdoc-guides.css"}),
                                     declarations={"Demo": ["Run"]},
                                     forbidden_packages={"Demo.Hidden"},
                                     external_prefix="https://example.test/repo/blob/main/",
                                     repository=repo)

    def test_valid_site(self):
        with tempfile.TemporaryDirectory() as tmp:
            problems, facts = self.check(*self.build(Path(tmp)))
            self.assertEqual(problems, [])
            self.assertEqual(facts["package_pages"], 1)
            self.assertEqual(facts["search_records"], 1)

    def test_detects_publication_defects(self):
        cases = {
            "broken link": lambda s: write(s, "guides/g.html", '<a href="../missing.html">x</a>'),
            "broken fragment": lambda s: write(s, "guides/g.html", f'<a href="../api/{A1}.html#nope">x</a>'),
            "unexpected published files": lambda s: write(s, "api/source/demo.ads.html", "x"),
            "host path": lambda s: write(s, "guides/g.html", "built in /home/someone/repo"),
            "or file URL leaked": lambda s: write(s, "guides/g.html", "see file:///srv/x"),
            "external link outside the allowlist": lambda s: write(
                s, "guides/g.html", '<a href="https://elsewhere.test/x">x</a>'),
            "has no file in this tree": lambda s: write(
                s, "guides/g.html", '<a href="https://example.test/repo/blob/main/docs/none.md">x</a>'),
            "private or out-of-scope": lambda s: write(s, f"api/{A3}.html", "<h1>Demo.Hidden</h1>"),
            "rendered declarations differ": lambda s: write(
                s, f"api/{A1}.html", f"<h1>Demo</h1><h4 id={A2}>Run</h4><h4 id={A3}>Secret</h4>"),
            "search index digest": lambda s: write(
                s, "api/gnatdoc-search-index.json",
                json.dumps({"schema_version": 1, "records": [{"href": f"{A1}.html#{A2}"}]}) + " "),
        }
        for expected, mutate in cases.items():
            with self.subTest(expected), tempfile.TemporaryDirectory() as tmp:
                site, repo = self.build(Path(tmp))
                mutate(site)
                problems, _ = self.check(site, repo)
                self.assertTrue(any(expected in p for p in problems), problems)


class ToolPinTests(unittest.TestCase):
    def fake_gnatdoc(self, root: Path, output: str) -> Path:
        program = write(root, "gnatdoc", f"#!/bin/sh\necho '{output}'\nexit 1\n")
        program.chmod(program.stat().st_mode | stat.S_IXUSR)
        return program

    def test_gnatdoc_version_and_binary_digest_are_enforced(self):
        with tempfile.TemporaryDirectory() as tmp:
            wrong = self.fake_gnatdoc(Path(tmp), "GNATdoc 26.0.0")
            with self.assertRaisesRegex(docs.DocsError, "expected 'GNATdoc 26.0.0 \\(20260415\\)'"):
                docs.gnatdoc_tool(str(wrong))
            right = self.fake_gnatdoc(Path(tmp), "GNATdoc 26.0.0 (20260415)")
            with mock.patch.object(docs, "platform_key", return_value="linux-x86_64"), \
                    self.assertRaisesRegex(docs.DocsError, "qualified Alire gnatdoc_bin"):
                docs.gnatdoc_tool(str(right))
            with mock.patch.object(docs, "platform_key", return_value="plan9-mips"), \
                    self.assertRaisesRegex(docs.DocsError, "no qualified GNATdoc binary"):
                docs.gnatdoc_tool(str(right))
            with self.assertRaisesRegex(docs.DocsError, "not found"):
                docs.gnatdoc_tool(str(Path(tmp) / "absent"))

    def test_enhancer_wheel_digest_is_enforced(self):
        pin = docs.load_json(docs.TOOLCHAIN)["enhancer"]
        name = pin["wheel_url"].rsplit("/", 1)[1]
        with tempfile.TemporaryDirectory() as tmp:
            wheel = write(Path(tmp), name, "not the published wheel")
            with mock.patch.dict(os.environ, {"ENHANCER_WHEEL": str(wheel)}), \
                    self.assertRaisesRegex(docs.DocsError, "published v0.1.10 digest"):
                docs.acquire_wheel(pin)
            self.assertTrue(wheel.exists())          # a supplied file is never deleted
            other = write(Path(tmp), "other.whl", "x")
            with mock.patch.dict(os.environ, {"ENHANCER_WHEEL": str(other)}), \
                    self.assertRaisesRegex(docs.DocsError, "must name"):
                docs.acquire_wheel(pin)

    def test_pins_match_the_reviewed_release(self):
        pins = docs.load_json(docs.TOOLCHAIN)
        self.assertEqual(pins["enhancer"]["version"], "0.1.10")
        self.assertRegex(pins["enhancer"]["wheel_sha256"], r"^[0-9a-f]{64}$")
        self.assertIn("/v0.1.10/", pins["enhancer"]["wheel_url"])
        self.assertTrue(pins["gnatdoc"]["version_output"].startswith("GNATdoc 26.0.0 "))
        # The source-view pin utility ships only in the same release's sdist.
        self.assertIn("/v0.1.10/", pins["enhancer"]["sdist_url"])
        self.assertTrue(pins["enhancer"]["sdist_url"].endswith("-0.1.10.tar.gz"))
        self.assertRegex(pins["enhancer"]["sdist_sha256"], r"^[0-9a-f]{64}$")
        self.assertEqual(pins["enhancer"]["pin_script"]["path"],
                         "ada_gnatdoc_enhancer-0.1.10/scripts/pin_source_view.py")

    def test_guide_renderer_pins_match_the_enhancer_requirement(self):
        renderer = docs.load_json(docs.TOOLCHAIN)["guide_renderer"]
        # ada-gnatdoc-enhancer 0.1.10 refuses any other renderer versions.
        self.assertEqual([(r["name"], r["version"]) for r in renderer],
                         [("markdown-it-py", "3.0.0"), ("mdurl", "0.1.2")])
        for r in renderer:
            self.assertRegex(r["wheel_sha256"], r"^[0-9a-f]{64}$")
            self.assertTrue(r["wheel_url"].startswith("https://files.pythonhosted.org/"))
            self.assertTrue(r["wheel_url"].endswith(f"-{r['version']}-py3-none-any.whl"))

    def test_renderer_wheel_is_checked_and_cannot_be_substituted(self):
        pin = docs.load_json(docs.TOOLCHAIN)["guide_renderer"][0]
        name = pin["wheel_url"].rsplit("/", 1)[1]
        with tempfile.TemporaryDirectory() as tmp:
            tampered = write(Path(tmp), f"downloads/{name}", "not the published wheel")
            substitute = write(Path(tmp), f"elsewhere/{name}", "also not the wheel")
            with mock.patch.object(docs, "TOOLS", Path(tmp)), \
                    mock.patch.dict(os.environ, {"ENHANCER_WHEEL": str(substitute)}), \
                    self.assertRaisesRegex(docs.DocsError, "published v3.0.0 digest"):
                docs.acquire_wheel(pin, None)
            self.assertFalse(tampered.exists())      # a bad download is removed
            self.assertTrue(substitute.exists())     # the override was not consulted

    def test_removal_is_confined_to_build_docs(self):
        with self.assertRaises(docs.DocsError):
            docs.remove(docs.ROOT / "docs")


class GuideCheckTests(unittest.TestCase):
    """The authored guide contract, publication policy and published pages
    (MARKET-DOC-025 to 027), including the example output fences of
    MARKET-DOC-008."""

    PROGRAM = "with Demo;\nprocedure Example_Demo is\nbegin\n   Demo.Run;\nend Example_Demo;\n"
    PAGE = guide_check.page_name("Demo")

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.program = write(self.root, "examples/ada/example_demo.adb", self.PROGRAM)
        self.expected = write(self.root, "examples/ada/expected/example_demo.txt", "line 1\nline 2\n")
        self.guide = write(self.root, "docs/example-demo.md",
                           "# Demo example\n\n```ada\n" + self.PROGRAM + "```\n\n"
                           "```sh\n./build/bin/example_demo\n```\n\n```text\nline 1\nline 2\n```\n")
        self.home = write(self.root, "docs/index.html",
                          f'<a href="guides/example-demo.html">Demo example</a>'
                          f'<a href="api/{self.PAGE}">Demo</a>\n')
        write(self.root, "docs/gnatdoc/guides.css", "main { margin: 0; }\n")
        self.data = {
            "schema_version": 2,
            "home": {"source": "docs/index.html", "path": "index.html"},
            "stylesheet": {"source": "docs/gnatdoc/guides.css", "path": "guides/gnatdoc-guides.css"},
            "guides": [{"id": "example-demo", "label": "Demo example",
                        "path": "guides/example-demo.html", "source": "docs/example-demo.md",
                        "entry_points": ["Demo"]}],
            "examples": ["examples/ada/example_demo.adb"],
            "languages": ["ada", "sh", "shell", "text", ""],
            "attribution_base": "https://example.test/repo/blob/main/", "title_suffix": "Demo",
            "api_label": "API", "ada_policy": "source-text", "source_links": {},
            "source_inventory": None, "landing_example": None, "example_project": None,
            "landing_project": None, "site_map": None, "anchors": None, "groups": [],
            "directory_pages": [], "renderer_exceptions": [], "inputs": {}, "native_sha256": {}}
        self.setting = guide_check.Settings(guide_check.MANIFEST, "0" * 64, True, True)

    def tearDown(self):
        self.tmp.cleanup()

    def read(self, path: str) -> bytes | None:
        target = self.root / path
        return target.read_bytes() if target.is_file() else None

    def policy(self, unpublished=None) -> list[str]:
        return guide_check.policy_problems(self.root, self.data, packages={"Demo"},
                                           unpublished=unpublished or {},
                                           attribution="https://example.test/repo/blob/main/")

    def test_valid_contract_passes_the_policy(self):
        self.assertEqual(self.policy(), [])

    def test_output_that_differs_from_the_expected_file_is_reported(self):
        self.expected.write_text("line 1\nline 3\n", encoding="utf-8")
        self.assertEqual(self.policy(), ["docs/example-demo.md: the text fence differs from "
                                         "examples/ada/expected/example_demo.txt"])

    def test_example_guide_needs_exactly_one_output_fence(self):
        text = self.guide.read_text(encoding="utf-8")
        self.guide.write_text(text + "\n```text\nmore\n```\n", encoding="utf-8")
        self.assertIn("found 2", self.policy()[0])
        self.guide.write_text(text.replace("```text", "```"), encoding="utf-8")
        self.assertIn("found 0", self.policy()[0])

    def test_example_guide_shows_no_other_ada_fence(self):
        text = self.guide.read_text(encoding="utf-8")
        self.guide.write_text(text + "\n```ada\nnull;\n```\n", encoding="utf-8")
        self.assertIn("must contain no other Ada fence; found 2", self.policy()[0])

    def test_every_example_program_is_shown_by_exactly_one_guide(self):
        write(self.root, "examples/ada/example_other.adb", "procedure Example_Other is null;\n")
        self.data["examples"].append("examples/ada/example_other.adb")
        self.assertIn("example_other.adb is shown verbatim (final line break included) by 0 "
                      "guides", " ".join(self.policy()))
        self.program.write_text(self.PROGRAM.rstrip("\n"), encoding="utf-8")
        self.assertIn("example_demo.adb is shown verbatim (final line break included) by 0",
                      " ".join(self.policy()))

    def test_one_example_cannot_back_two_guides(self):
        write(self.root, "docs/example-copy.md", self.guide.read_text(encoding="utf-8")
              .replace("# Demo example", "# Copy"))
        self.data["guides"].append({"id": "example-copy", "label": "Copy",
                                    "path": "guides/example-copy.html",
                                    "source": "docs/example-copy.md", "entry_points": ["Demo"]})
        self.home.write_text(self.home.read_text() + '<a href="guides/example-copy.html">C</a>')
        self.assertIn("by 2 guides", self.policy()[0])

    def test_examples_must_list_every_program_and_its_output(self):
        write(self.root, "examples/ada/example_other.adb", "procedure Example_Other is null;\n")
        self.assertIn("differ from the example programs", self.policy()[0])
        (self.root / "examples/ada/example_other.adb").unlink()
        self.expected.unlink()
        self.assertIn("no expected output", self.policy()[0])

    def test_tutorial_fences_are_verbatim_parts_of_their_program(self):
        source = "examples/ada/example_daily_research.adb"
        write(self.root, source, "procedure P is\nbegin\n   One;\n   Two;\nend P;\n")
        write(self.root, "examples/ada/expected/example_daily_research.txt", "1. one\n2. two\n")
        ada, text = "```ada\n   One;\n   Two;\n```\n", "```text\n2. two\n```\n"
        def check(body: str, guide: str = "tutorial-daily") -> list[str]:
            return guide_check.tutorial_problems({guide: "# T\n\n" + body}, self.root)
        self.assertEqual(check(ada + "\n" + text + "\n```sh\nmake\n```\n"), [])
        for body in (ada.replace("Two", "Three"), ada.replace("   One", "One"),
                     text.replace("two", "three"), text.replace("2. two", ". two"),
                     #  Output is not Ada, and Ada is not output.
                     "```ada\n1. one\n```\n", "```text\n   One;\n```\n"):
            self.assertEqual([p.count("is not a verbatim part of") for p in check(body)], [1], body)
        for opening in ("~~~ada", "````ada", "```ada x", " ```ada", "```Ada", "- ```ada", "> ```ada",
                        "1. ```ada"):
            closing = opening.strip(" ->1.").rstrip("adAx ")
            self.assertTrue(any("unsupported form of fence" in p for p in
                                check(f"{opening}\n   Wrong;\n{closing}\n")), opening)
        self.assertIn("1 blocks without a language, expected 0", check("```\n   Wrong;\n```\n")[0])
        self.assertIn("empty fence", check("```ada\n```\n")[0])
        self.assertIn("not closed", check("```ada\n   One;\n")[0])
        (self.root / source).unlink()
        self.assertIn("does not exist", check(ada)[0])
        self.assertEqual(guide_check.tutorial_problems({}, self.root), [])

    @staticmethod
    def imports(gpr: str) -> list[str]:
        """The projects in the with clauses of a project file, sorted."""
        code = re.sub(r"--.*", "", gpr)
        head = re.split(r"(?im)^\s*(?:(?:abstract|standard|library|aggregate|configuration)\s+)*"
                        r"project\s", code, maxsplit=1)[0]
        return sorted(Path(n).name.removesuffix(".gpr").lower()
                      for n in re.findall(r'"([^"]+)"', head))

    def test_project_imports_are_read_completely(self):
        self.assertEqual(self.imports('--  with "no.gpr";\nwith "a.gpr", "../x/B.gpr";\n'
                                      'limited with "c";\nlibrary project P is\n'
                                      '   for Library_Name use "p";\nend P;\n'), ["a", "b", "c"])

    def test_library_selection_matches_the_projects(self):
        """docs/library-selection.md lists every supported library once with
        its direct imports and its crate, and its picture has only these
        imports (MARKET-DOC-035)."""
        actual = {Path(p["gpr"]).stem: self.imports((docs.ROOT / p["gpr"]).read_text(encoding="utf-8"))
                  for p in docs.load_json(docs.SCOPE)["projects"] if p["support"] == "library"}
        def own(name: str) -> list[str]:
            return [i for i in actual.get(name, []) if not i.startswith("market_")]
        expected = {}
        for name, imports in actual.items():
            inherited = [(crate, i) for i in imports for crate in own(i)]
            expected[name] = (
                ", ".join(f"`{i}`" for i in sorted(set(imports) - set(own(name)))) or "None",
                ", ".join(f"`{c}`" for c in own(name))
                or "; ".join(["None directly"] + [f"`{c}` through `{i}`" for c, i in inherited])
                if own(name) or inherited else "None")
        text = (docs.ROOT / "docs/library-selection.md").read_text(encoding="utf-8")
        table, rest = text.split("| Library | Imports | Sparrow crate |", 1)[1].split("\n\n", 1)
        rows = [[c.strip() for c in line.strip("|").split("|")] for line in table.splitlines()[2:]]
        self.assertEqual(sorted(r[0].strip("`") for r in rows), sorted(actual))
        for library, imports, crate in rows:
            order = ", ".join(sorted(imports.split(", ")))
            self.assertEqual((order, crate), expected[library.strip("`")], library)
        tasks = text.split("## By task", 1)[1].split("## Dependencies", 1)[0]
        self.assertEqual(sorted(re.findall(r"^\|[^|]*\| `(\w+)\.gpr`", tasks, re.M)), sorted(actual))
        above, shown = None, set()
        for line in rest.split("```text\n", 1)[1].split("```", 1)[0].splitlines():
            parts = line.split()
            if parts[0] == "->":
                self.assertIn(parts[1], actual[above], line)
                parts = parts[1:]
            for left, arrow, right in zip(parts[::2], parts[1::2], parts[2::2]):
                self.assertIn(arrow, ("->", "<-"))
                user, used = (left, right) if arrow == "->" else (right, left)
                self.assertIn(used, actual[user], line)
            above = parts[0]
            shown.update(parts[::2])
        self.assertEqual({s for s in shown if s.startswith("market_")}, set(actual))

    def test_guides_are_published_from_one_directory_under_their_label(self):
        self.data["guides"][0]["source"] = "docs/guides/example-demo.md"
        self.assertIn("must be published from docs/example-demo.md", self.policy()[0])
        self.data["guides"][0]["source"] = "docs/example-demo.md"
        self.data["guides"][0]["label"] = "Other"
        self.assertIn("the first line must be `# Other`", self.policy()[0])
        self.data["guides"][0]["label"] = "Demo example"
        self.data["guides"][0]["entry_points"] = []
        self.assertIn("needs at least one API entry point", self.policy()[0])

    def test_every_markdown_file_in_docs_is_published_or_explained(self):
        write(self.root, "docs/notes.md", "# Notes\n")
        self.assertIn("docs/notes.md is neither published", self.policy()[0])
        self.assertEqual(self.policy({"docs/notes.md": "Internal notes."}), [])
        self.assertIn("needs a reason", self.policy({"docs/notes.md": " "})[0])
        self.assertIn("which does not exist", self.policy({"docs/notes.md": "x", "docs/gone.md": "x"})[0])
        self.assertIn("also listed as unpublished",
                      self.policy({"docs/notes.md": "x", "docs/example-demo.md": "x"})[0])

    def test_landing_page_links_every_guide_and_package_without_tokens(self):
        self.home.write_text(f'<a href="api/{self.PAGE}">Demo</a>{{{{navigation}}}}\n')
        problems = self.policy()
        self.assertIn("double-brace tokens", problems[0])
        self.assertIn("does not link the guide guides/example-demo.html", problems[1])
        self.home.write_text('<a href="guides/example-demo.html">Demo example</a>\n')
        self.assertIn(f"does not link the reference page of Demo (api/{self.PAGE})", self.policy()[0])

    def test_fixed_contract_fields_are_enforced(self):
        self.data["source_links"] = {"../README.md": {"source": "README.md", "url": "x"}}
        self.data["attribution_base"] = "https://example.test/other/"
        problems = self.policy()
        self.assertIn("attribution_base must be", problems[0])
        self.assertIn("source_links must be {}", problems[1])

    def test_settings_accept_only_this_repository_configuration(self):
        table = {"mode": "authored-markdown", "manifest": guide_check.MANIFEST, "sha256": "a" * 64,
                 "ada_example_highlighting": True, "ada_example_api_links": True}
        self.assertEqual(guide_check.settings({"guides": table}),
                         guide_check.Settings(guide_check.MANIFEST, "a" * 64, True, True))
        for change, message in ((dict(mode="markdown"), "mode must be"),
                                (dict(manifest="docs/other.json"), "manifest must be"),
                                (dict(sha256="A" * 64), "lower-case SHA-256"),
                                (dict(verified_examples={}), "unsupported keys"),
                                (dict(ada_example_highlighting="yes"), "Booleans"),
                                (dict(ada_landing_example_highlighting=True), "no example")):
            with self.subTest(change=change), self.assertRaisesRegex(ValueError, message):
                guide_check.settings({"guides": dict(table, **change)})
        with self.assertRaisesRegex(ValueError, "missing"):
            guide_check.settings({})

    def pinned(self) -> tuple[bytes, guide_check.Settings]:
        raw = guide_check.serialize(guide_check.candidate(self.read, self.root / "native", self.data))
        return raw, guide_check.Settings(guide_check.MANIFEST, guide_check.sha256(raw), True, True)

    def test_candidate_pins_every_input_deterministically(self):
        write(self.root, "native/api/index.html", "<h1>Index</h1>")
        write(self.root, f"native/api/{self.PAGE}", "<h1>Demo</h1>")
        write(self.root, "native/api/other.html", "not a package page")
        raw, setting = self.pinned()
        self.assertEqual(raw, self.pinned()[0])
        data, problems = guide_check.load(raw, setting)
        self.assertEqual(problems, [])
        self.assertEqual(sorted(data["inputs"]), ["docs/example-demo.md", "docs/gnatdoc/guides.css",
                                                  "docs/index.html", "examples/ada/example_demo.adb"])
        self.assertEqual(sorted(data["native_sha256"]), sorted(["api/index.html", f"api/{self.PAGE}"]))
        self.assertEqual(guide_check.input_problems(self.read, data), [])
        self.assertEqual(guide_check.native_problems(self.root / "native", data), [])

    def test_stale_or_substituted_evidence_is_reported_by_file(self):
        write(self.root, f"native/api/{self.PAGE}", "<h1>Demo</h1>")
        raw, setting = self.pinned()
        data, _ = guide_check.load(raw, setting)
        self.guide.write_text(self.guide.read_text() + "\nMore.\n")
        write(self.root, f"native/api/{self.PAGE}", "<h1>Demo</h1><h4>New</h4>")
        write(self.root, f"native/api/{guide_check.page_name('Extra')}", "<h1>Extra</h1>")
        self.assertEqual(guide_check.input_problems(self.read, data),
                         ["authored input docs/example-demo.md changed since its evidence was adopted"])
        problems = guide_check.native_problems(self.root / "native", data)
        self.assertIn("is not in the authored evidence", problems[0])
        self.assertIn("changed since the authored evidence was adopted", problems[1])
        (self.root / "docs/gnatdoc/guides.css").unlink()
        self.assertIn("authored input docs/gnatdoc/guides.css does not exist",
                      guide_check.input_problems(self.read, data))
        data["inputs"]["docs/extra.md"] = "0" * 64
        self.assertIn("authored input docs/extra.md is pinned but no longer published",
                      guide_check.input_problems(self.read, data))
        self.assertIn("SHA-256", guide_check.load(raw + b" ", setting)[1][0])
        duplicate = raw.replace(b'"schema_version": 2,', b'"schema_version": 2, "schema_version": 2,')
        self.assertIn("duplicate key", guide_check.load(
            duplicate, guide_check.Settings(guide_check.MANIFEST, guide_check.sha256(duplicate),
                                            True, True))[1][0])

    def site(self, *, block=None, example_anchor="a" * 64, prose="Run", entry="Demo",
             styles=True) -> Path:
        site = self.root / "site"
        anchor = "a" * 64
        write(site, f"api/{self.PAGE}", f"<h1>Demo</h1><h4 id={anchor}>Run</h4><h4 id={'b' * 64}>Stop</h4>")
        write(site, "index.html", self.home.read_text())
        code = block if block is not None else (
            '<span class="ada-keyword">with</span> Demo;\n<span class="ada-keyword">procedure'
            '</span> Example_Demo <span class="ada-keyword">is</span>\n<span class="ada-keyword">'
            f'begin</span>\n   <a class="ada-api-reference" href="../api/{self.PAGE}#{example_anchor}">'
            'Demo.Run</a>;\n<span class="ada-keyword">end</span> Example_Demo;\n'
            '<span class="ada-example-end"></span>')
        sheet = '<link rel="stylesheet" href="../assets/gnatdoc-examples.css">' if styles else ""
        write(site, "guides/example-demo.html",
              f'<html><head>{sheet}</head><body><main><h1>Demo example</h1>'
              f'<pre class="ada-example" tabindex="0"><code class="language-ada">{code}</code></pre>'
              f'<p>See <a href="../api/{self.PAGE}#{anchor}"><code>{prose}</code></a> and '
              f'<a href="https://example.test/repo">the repository</a>.</p>'
              '<pre><code class="language-sh">./build/bin/example_demo\n</code></pre>'
              '<section aria-label="Native API entry points"><h2>Native API entry points</h2>'
              f'<ul><li><a href="../api/{self.PAGE}">{entry}</a></li></ul></section>'
              '</main></body></html>')
        return site

    def pages(self, site: Path) -> tuple[list[str], guide_check.GuideFacts]:
        return guide_check.page_problems(site, self.root, self.data, self.setting)

    def test_published_guide_matches_its_markdown_and_links(self):
        problems, facts = self.pages(self.site())
        self.assertEqual(problems, [])
        self.assertEqual((facts.guide_pages, facts.highlighted_blocks, facts.highlighted_lines,
                          facts.example_links, facts.api_links, facts.entry_point_links),
                         (1, 1, 5, 1, 1, 1))

    def test_highlighted_block_must_hold_exactly_its_fence(self):
        problems, _ = self.pages(self.site(block='<span class="ada-keyword">null</span>;\n'))
        self.assertIn("Ada block 1 differs from fence 1", problems[0])
        problems, _ = self.pages(self.site(block=self.PROGRAM.replace(
            "Example_Demo is", '<b>Example_Demo</b> is')))
        self.assertIn("unexpected markup <b", problems[0])
        problems, _ = self.pages(self.site(block=self.PROGRAM.replace(
            "with", '<span class="ada-other">with</span>')))
        self.assertIn("unexpected markup <span", problems[0])
        problems, _ = self.pages(self.site(styles=False))
        self.assertIn("does not load the example stylesheet", problems[0])

    def test_api_links_must_name_their_destination(self):
        problems, _ = self.pages(self.site(example_anchor="b" * 64))
        self.assertIn("example link text 'Demo.Run' does not name its destination Demo.Stop",
                      problems[0])
        problems, _ = self.pages(self.site(example_anchor="c" * 64))
        self.assertIn("example link 'Demo.Run' targets no declaration", problems[0])
        problems, _ = self.pages(self.site(prose="Other.Run"))
        self.assertIn("reference link text 'Other.Run'", problems[0])
        problems, _ = self.pages(self.site(entry="Other"))
        self.assertIn("API entry points ['Other'] differ from ['Demo']", problems[0])
        site = self.site()
        write(site, "index.html", f'<a href="api/{self.PAGE}">Market</a>')
        self.assertIn("index.html: reference link text 'Market'", self.pages(site)[0][0])

    def test_disabled_highlighting_must_leave_blocks_plain(self):
        self.setting = guide_check.Settings(guide_check.MANIFEST, "0" * 64, False, False)
        problems, _ = self.pages(self.site())
        self.assertIn("highlighted, but highlighting is disabled", problems[0])

    def test_adoption_rewrites_only_the_guide_digest(self):
        text = f'[guides]\nmode = "authored-markdown"\nsha256 = "{"a" * 64}"\n# sha256 = "{"c" * 64}"\n'
        self.assertEqual(docs.with_guide_digest(text, "b" * 64), text.replace("a" * 64, "b" * 64))
        with self.assertRaisesRegex(docs.DocsError, "expected one"):
            docs.with_guide_digest(text + f'sha256 = "{"d" * 64}"\n', "b" * 64)

    def test_repository_guides_are_consistent(self):
        setting = docs.guide_settings()
        data, problems = guide_check.load(docs.read_file(setting.manifest), setting)
        self.assertEqual(problems, [])
        self.assertEqual(guide_check.input_problems(docs.read_file, data), [])
        published = {u.name for u in docs.scan_dirs(
            [d for p in docs.projects_with({"published"}) for d in p["source_dirs"]]).values()
            if not u.private_unit}
        scope = docs.load_json(docs.SCOPE)
        self.assertEqual(guide_check.policy_problems(
            docs.ROOT, data, packages=published, unpublished=scope["unpublished_guides"],
            attribution=scope["guide_url_prefix"]), [])


class TokenTests(unittest.TestCase):
    """Code tokens ignore comments and layout but not literal contents."""

    BASE = textwrap.dedent("""\
        package P is
           Dash  : constant String := "a--b";  --  a "quoted" comment
           Quote : constant String := "say ""--"" now";
           Tick  : constant Character := '-';
           Mark  : constant Character := '"';
           Pos   : constant Natural := Character'Pos (';');
           type E is (A, B);
        end P;
        """)

    def test_comments_and_layout_are_ignored(self):
        documented = textwrap.dedent("""\
            package P is
               --  Package description with a "quote" and an apostrophe's tick.

               Dash  : constant String := "a--b";
               Quote : constant String := "say ""--"" now";  -- trailing
               Tick  : constant Character := '-';
               Mark  : constant Character := '"';
               Pos   : constant Natural := Character'Pos (';');
               --  Enumeration.
               type E is (
                  --  First.
                  A,
                  --  Second.
                  B);
            end P;
            """)
        self.assertIsNone(docs.token_difference(self.BASE, documented))

    def test_literals_containing_comment_markers_are_code(self):
        tokens = ada_specs.code_tokens(self.BASE)
        self.assertEqual([t.text for t in tokens if t.kind == "string"],
                         ['"a--b"', '"say ""--"" now"'])
        self.assertEqual([t.text for t in tokens if t.kind == "char"], ["'-'", "'\"'", "';'"])
        # A regular expression that strips `--` to end of line would accept
        # each of these edits; the token comparison must reject them.
        for edited in (self.BASE.replace('"a--b"', '"a--c"'),
                       self.BASE.replace('""--"" now', '""--"" later'),
                       self.BASE.replace("'-'", "'+'"),
                       self.BASE.replace("(A, B)", "(A, C)"),
                       self.BASE.replace("Dash ", "DASH ")):
            self.assertIsNotNone(docs.token_difference(self.BASE, edited), edited)

    def test_character_literal_after_reserved_word(self):
        # Bodies compare characters after `in` and `when`; a tick there is a
        # literal, while a tick after a name or `.all` is an attribute.
        body = textwrap.dedent("""\
            package body Q is
               function F (Ch : Character) return Boolean is
                 (Ch in '!' .. '~' or else (case Ch is when '"' | '\\' => True, when others => False));
               Size : constant Natural := P.all'Size + Character'Pos ('a');
            end Q;
            """)
        tokens = ada_specs.code_tokens(body)
        self.assertEqual([t.text for t in tokens if t.kind == "char"],
                         ["'!'", "'~'", "'\"'", "'\\'", "'a'"])
        self.assertIn("size", [t.low for t in tokens])
        self.assertIsNotNone(docs.token_difference(body, body.replace("'!'", "'#'")))

    def test_body_unit_follows_its_context_clause(self):
        body = ada_specs.scan_body(textwrap.dedent("""\
            --  SPDX-License-Identifier: Apache-2.0
            limited with A.B; private with C;
            with D; use D;
            use type D.T;
            pragma Ada_2022;
            package body Market.Thing is  -- trailing
            end Market.Thing;
            """), "thing.adb")
        self.assertEqual((body.kind, body.name, body.code_lines, body.comment_lines),
                         ("package body", "Market.Thing", 6, 2))
        sub = ada_specs.scan_body("separate (Market.Web.Server)\nprocedure Serve (X : T) is\n"
                                  "begin\n   null;\nend Serve;\n", "serve.adb")
        self.assertEqual((sub.kind, sub.name), ("subunit", "Market.Web.Server.Serve"))
        main = ada_specs.scan_body("with Ada.Text_IO;\nfunction Main return Integer is (0);\n",
                                   "main.adb")
        self.assertEqual((main.kind, main.name), ("subprogram body", "Main"))
        for text in ("package Spec is\nend Spec;\n", "task body T is begin null; end T;\n",
                     "separate Market procedure X is begin null; end X;\n", ""):
            with self.assertRaises(ada_specs.SpecError, msg=text):
                ada_specs.scan_body(text, "bad.adb")

    def test_added_or_removed_tokens_are_reported(self):
        longer = self.BASE + "pragma Elaborate_Body (P);\n"
        self.assertIn("tokens became", docs.token_difference(self.BASE, longer))
        self.assertIn("tokens became", docs.token_difference(longer, self.BASE))
        shorter = self.BASE.replace("   type E is (A, B);\n", "")
        self.assertIn("'type' at line 7 became 'end'", docs.token_difference(self.BASE, shorter))


DEMO_SPEC = """package Demo is
   --  Demo.

   --  Adds one.
   --  @param Item Value.
   function Next (Item : Integer) return Integer;

   --  Adds Step.
   --  @param Item Value.
   --  @param Step Increment.
   function Next (Item : Integer; Step : Integer) return Integer;

   --  Raised never.
   Failure : exception;
end Demo;
"""
DEMO_BODY = """package body Demo is
   function Next (Item : Integer; Step : Integer) return Integer is
   begin
      return Item + Step;
   end Next;

   function Next (Item : Integer) return Integer is (Item + 1);
end Demo;
"""


def source_page(path: str, text: str, nav: str = "") -> str:
    """Markup shaped like the enhancer's source pages."""
    lines = source_check.source_lines(text)
    body = "".join(f'<span class="source-line" id="L{n}"><a class="source-line-number" '
                   f'href="#L{n}" aria-label="Line {n}"></a><span class="ada-keyword"></span>'
                   f'{line.replace("&", "&amp;").replace("<", "&lt;")}</span>'
                   for n, line in enumerate(lines, 1))
    digest = hashlib.sha256(text.encode()).hexdigest()
    return (f'<!DOCTYPE html><html><head><link rel="stylesheet" href="x.css"></head>'
            f'<body><h1>{path}</h1><p>SHA-256: <samp>{digest}</samp></p>'
            f'<p><a href="../../{A1}.html">Back to API documentation</a></p>{nav}'
            f'<pre class="source-code"><code>{body}</code></pre></body></html>')


LIB = "package Lib is\nend Lib;\n"


def body_lines(spec: str, body: str, name: str, specs: dict[str, str] | None = None) -> list[list[int]]:
    """The body lines found for each visible declaration of ``name``."""
    unit = ada_specs.scan_text(spec, "demo.ads")
    texts = {"lib": LIB} | (specs or {}) | {unit.name.lower(): spec}
    scope = ada_names.Scope(unit.name, {n: ada_names.Source(t) for n, t in texts.items()},
                            ada_names.Source(body))
    return [source_check.body_lines(scope, d) for d in unit.visible if d.name == name]


class SourceViewTests(unittest.TestCase):
    """Source-view evidence and pages (MARKET-DOC-021A/B, 022 negative cases)."""

    def build(self, root: Path, schema: int = 2) -> tuple[source_check.Settings, Path, Path]:
        repo, site, native = root / "repo", root / "site", root / "native"
        write(repo, "src/demo.ads", DEMO_SPEC)
        write(repo, "src/demo.adb", DEMO_BODY)
        write(repo, "src/demo-hidden.ads", "private package Demo.Hidden is\nend Demo.Hidden;\n")
        write(native, "api/index.html", "<p>index</p>")
        write(native, "api/gnatdoc.css", "")
        write(native, f"api/{A1}.html", "<h1>Demo</h1>")
        files = {f"api/{n}": hashlib.sha256((native / "api" / n).read_bytes()).hexdigest()
                 for n in ("index.html", "gnatdoc.css", f"{A1}.html")}
        digest = {p: hashlib.sha256((repo / p).read_bytes()).hexdigest()
                  for p in ("src/demo.ads", "src/demo.adb")}
        if schema == 1:
            data = {"schema_version": 1, "files": files, "sources": {"src/demo.ads": digest["src/demo.ads"]}}
        else:
            data = {"schema_version": 2, "mode": source_check.MODES[2], "files": files,
                    "sources": {"src/demo.ads": {"package": "Demo", "sha256": digest["src/demo.ads"]}},
                    "bodies": {"src/demo.adb": {"package": "Demo", "sha256": digest["src/demo.adb"]}}}
        raw = json.dumps(data, sort_keys=True).encode()
        manifest = repo / "docs/source.json"
        manifest.parent.mkdir(parents=True, exist_ok=True)
        manifest.write_bytes(raw)
        setting = source_check.Settings(schema, source_check.MODES[schema], "docs/source.json",
                                        hashlib.sha256(raw).hexdigest())
        spec_link = "View source" if schema == 1 else "View specification"

        def links(spec_line: int, body_line: int | None) -> str:
            result = f'<a class="view-source" href="source/src/demo.ads.html#L{spec_line}">{spec_link}</a>'
            if schema == 2 and body_line:
                result += f' <a class="view-source" href="source/src/demo.adb.html#L{body_line}">View body</a>'
            return result
        write(site, f"api/{A1}.html",
              f"<h1>Demo</h1>{links(1, 1)}"
              f"<h4 id={A2}>Next</h4>{links(6, 7)}<pre class=ada-code-snippet><code>"
              f"function Next (Item : Integer) return Integer</code></pre>"
              f"<h4 id={A3}>Next</h4>{links(11, 2)}<pre class=ada-code-snippet><code>"
              f"function Next (Item : Integer; Step : Integer) return Integer</code></pre>"
              f"<h4 id={A4}>Failure</h4><pre class=ada-code-snippet><code>Failure : exception;"
              f"</code></pre>")
        spec_nav = body_nav = ""
        if schema == 2:
            spec_nav = ('<nav><p><a href="demo.adb.html#L1">View body</a></p><ul>'
                        '<li><a href="#L6">Demo.Next (line 6)</a> <a href="demo.adb.html#L7">x</a></li>'
                        '<li><a href="#L11">Demo.Next (line 11)</a> <a href="demo.adb.html#L2">x</a></li>'
                        '</ul></nav>')
            body_nav = ('<nav><p><a href="demo.ads.html#L1">View specification</a></p><ul>'
                        '<li><a href="#L7">Demo.Next (line 7)</a> <a href="demo.ads.html#L6">x</a></li>'
                        '<li><a href="#L2">Demo.Next (line 2)</a> <a href="demo.ads.html#L11">x</a></li>'
                        '</ul></nav>')
            write(site, "api/source/src/demo.adb.html", source_page("src/demo.adb", DEMO_BODY, body_nav))
        write(site, "api/source/src/demo.ads.html", source_page("src/demo.ads", DEMO_SPEC, spec_nav))
        return setting, repo, site

    def problems(self, setting, repo: Path, site: Path) -> list[str]:
        data, problems = source_check.evidence_problems(repo, setting, ["src"])
        self.assertIsNotNone(data, problems)
        problems += source_check.native_problems(repo.parent / "native", data, setting.manifest)
        page, self.facts = source_check.page_problems(site, repo, setting, data)
        return problems + page

    def test_valid_specification_and_body_pages(self):
        for schema in (1, 2):
            with self.subTest(schema=schema), tempfile.TemporaryDirectory() as tmp:
                setting, repo, site = self.build(Path(tmp), schema)
                self.assertEqual(self.problems(setting, repo, site), [])
                self.assertEqual(self.facts.spec_links, 2)
                self.assertEqual(self.facts.body_links, 2 if schema == 2 else 0)
                self.assertEqual(self.facts.unlinked, [("Demo", "Failure", "exception", "")])
                self.assertEqual(source_check.expected_files(
                    json.loads((repo / setting.manifest).read_text()), schema),
                    {"api/gnatdoc-source.css", "api/source/src/demo.ads.html"}
                    | ({"api/source/src/demo.adb.html"} if schema == 2 else set()))

    def test_missing_stale_and_mismatched_evidence(self):
        def stale(setting, repo, site):
            (repo / "src/demo.ads").write_text(DEMO_SPEC.replace("Adds one.", "Adds 1."))
            return setting

        def new_spec(setting, repo, site):
            write(repo, "src/extra.ads", "package Extra is\nend Extra;\n")
            return setting

        def body_change(setting, repo, site):
            (repo / "src/demo.adb").write_text(DEMO_BODY.replace("Item + 1", "1 + Item"))
            return setting

        def rewrite(edit):
            def mutate(setting, repo, site):
                path = repo / setting.manifest
                data = json.loads(path.read_text())
                edit(data)
                raw = json.dumps(data).encode()
                path.write_bytes(raw)
                return source_check.Settings(setting.schema, setting.mode, setting.manifest,
                                             hashlib.sha256(raw).hexdigest())
            return mutate

        cases = {
            "is missing": lambda st, r, s: (r / st.manifest).unlink() or st,
            "pins source-view evidence": lambda st, r, s: source_check.Settings(
                st.schema, st.mode, st.manifest, "0" * 64),
            "src/demo.ads: changed since": stale,
            "src/demo.adb: changed since": body_change,
            "eligible specification of Extra is not in": new_spec,
            "is not an eligible specification": rewrite(
                lambda d: d["sources"].update({"src/demo-hidden.ads": {"package": "Demo.Hidden",
                                                                       "sha256": "0" * 64}})),
            "recorded for package Other": rewrite(
                lambda d: d["sources"]["src/demo.ads"].update({"package": "Other"})),
            "not schema-2 source-view evidence": rewrite(lambda d: d.update({"extra": 1})),
            f"api/{A1}.html (Demo) changed": rewrite(
                lambda d: d["files"].update({f"api/{A1}.html": "0" * 64})),
            "api/gnatdoc.css is new": rewrite(lambda d: d["files"].pop("api/gnatdoc.css")),
            "api/index.html is gone": lambda st, r, s: (r.parent / "native/api/index.html").unlink() or st,
        }
        for expected, mutate in cases.items():
            with self.subTest(expected), tempfile.TemporaryDirectory() as tmp:
                setting, repo, site = self.build(Path(tmp))
                setting = mutate(setting, repo, site)
                data, problems = source_check.evidence_problems(repo, setting, ["src"])
                if data is not None:
                    problems += source_check.native_problems(Path(tmp) / "native", data,
                                                             setting.manifest)
                self.assertTrue(any(expected in p for p in problems), problems)

    def test_published_pages_must_show_the_file_and_verified_links(self):
        spec_page, body_page = "api/source/src/demo.ads.html", "api/source/src/demo.adb.html"
        package_page = f"api/{A1}.html"

        def edit(name, old, new):
            def mutate(site):
                text = (site / name).read_text()
                self.assertIn(old, text)
                (site / name).write_text(text.replace(old, new, 1))
            return mutate
        cases = {
            "the code text differs": edit(spec_page, "Adds one.", "Adds two."),
            "line anchors are not": edit(spec_page, 'id="L3"', 'id="L33"'),
            "empty #L<n> link": edit(spec_page, 'aria-label="Line 4"', 'aria-label="Line four"'),
            "shows SHA-256": edit(spec_page, "<samp>", "<samp>0"),
            "link inside the source text": edit(spec_page, '<span class="ada-keyword"></span>',
                                                '<a href="https://example.test/">x</a>'),
            "script or event handler": edit(spec_page, "<pre", '<script></script><pre'),
            "missing source page": lambda site: (site / body_page).unlink(),
            # Overloads: each heading must open the declaration it shows.
            "is not the one shown under this heading": edit(
                package_page, 'demo.ads.html#L6">View specification', 'demo.ads.html#L11">View specification'),
            "declares no Next": edit(package_page, 'demo.ads.html#L6"', 'demo.ads.html#L5"'),
            # A body link must reach the only body with the same profile.
            "but the matching subprogram bodies are on lines [7]": edit(
                package_page, 'demo.adb.html#L7"', 'demo.adb.html#L2"'),
            "a exception has no body destination": edit(
                package_page, "<pre class=ada-code-snippet><code>Failure",
                '<a class="view-source" href="source/src/demo.ads.html#L14">View specification</a>'
                '<a class="view-source" href="source/src/demo.adb.html#L1">View body</a>'
                "<pre class=ada-code-snippet><code>Failure"),
            "package links of Demo": edit(package_page, 'demo.adb.html#L1"', 'demo.adb.html#L2"'),
            "is not a verified correspondence": edit(body_page, 'demo.ads.html#L6">x', 'demo.ads.html#L5">x'),
            # Every source page returns to its own package's reference page, once.
            "return links open []": edit(
                body_page, f'<p><a href="../../{A1}.html">Back to API documentation</a></p>', ""),
            f"return links open ['api/{A2}.html']": edit(
                spec_page, f'../../{A1}.html', f'../../{A2}.html'),
            f"return links open ['api/{A1}.html#{A2}']": edit(
                spec_page, f'../../{A1}.html', f'../../{A1}.html#{A2}'),
            f"return links open ['api/{A1}.html', 'api/{A1}.html']": edit(
                spec_page, "<nav>", f'<a href="../../{A1}.html">Back to API documentation</a><nav>'),
            "no corresponding-operation link": edit(
                spec_page, '<li><a href="#L11">Demo.Next (line 11)</a> <a href="demo.adb.html#L2">x</a></li>', ""),
        }
        for expected, mutate in cases.items():
            with self.subTest(expected), tempfile.TemporaryDirectory() as tmp:
                setting, repo, site = self.build(Path(tmp))
                mutate(site)
                problems = self.problems(setting, repo, site)
                self.assertTrue(any(expected in p for p in problems), problems)

    def test_body_destinations_need_one_matching_body(self):
        self.assertEqual(body_lines(DEMO_SPEC, DEMO_BODY, "Next"), [[7], [2]])
        stub = DEMO_BODY.replace("is (Item + 1);", "is separate;")
        self.assertEqual(body_lines(DEMO_SPEC, stub, "Next"), [[], [2]])
        declared = ("package body Demo is\n   function Next (Item : Integer) return Integer;\nend Demo;\n")
        self.assertEqual(body_lines(DEMO_SPEC, declared, "Next"), [[], []])

    def test_profiles_match_through_verified_package_names_only(self):
        spec = """with Lib.Money;
            package Lib.Demo is
               package Perf renames Lib.Performance;
               function Cost (Item : Lib.Money.Amount) return Money.Amount;
            end Lib.Demo;"""

        def lines(context: str, declarations: str, profile: str) -> list[int]:
            body = (f"{context}\npackage body Lib.Demo is\n{declarations}\n"
                    f"function Cost {profile} is (Item);\nend Lib.Demo;\n")
            return body_lines(spec, body, "Cost")[0]
        same = "(Item : Money.Amount) return Lib.Money.Amount"
        self.assertEqual(lines("", "", same), [4])
        self.assertEqual(lines("", "package M renames Money;",
                               "(Item : M.Amount) return M.Amount"), [4])
        self.assertEqual(lines("", "use Money;", "(Item : Amount) return Amount"), [4])
        # Never by the last name alone: another package, no use clause, an
        # alias with two meanings, another type, mode or parameter name.
        for context, declarations, profile in (
                ("with Lib.Other;", "", "(Item : Other.Amount) return Money.Amount"),
                ("with Lib.Other;", "use Other;", "(Item : Amount) return Amount"),
                ("", "", "(Item : Amount) return Amount"),
                ("", "use type Money.Amount;", "(Item : Amount) return Amount"),
                ("with Lib.Other;", "package M renames Money; package M renames Lib.Other;",
                 "(Item : M.Amount) return M.Amount"),
                # Clauses and renamings of a nested unit do not apply here.
                ("", "procedure Q is use Money; begin null; end Q;", "(Item : Amount) return Amount"),
                ("", "procedure Q is package M renames Money; begin null; end Q;",
                 "(Item : M.Amount) return M.Amount"),
                # A declaration of the package hides what a use clause shows.
                ("", "use Money; type Amount is range 0 .. 5;", "(Item : Amount) return Amount"),
                ("", "package Money is type Amount is range 0 .. 5; end Money;",
                 "(Item : Money.Amount) return Money.Amount"),
                ("", "", "(Item : Money.Rate) return Money.Amount"),
                ("", "", "(Item : in out Money.Amount) return Money.Amount"),
                ("", "", "(Value : Money.Amount) return Money.Amount")):
            with self.subTest(profile, context=context, declarations=declarations):
                self.assertEqual(lines(context, declarations, profile), [])
        for first, second in (("Money", "Lib.Other"), ("Lib.Other", "Money")):
            self.assertEqual(lines("with Lib.Other;", f"package M renames {first}; package M renames {second};",
                                   "(Item : M.Amount) return M.Amount"), [])

    def test_ancestor_names_and_overriding_indicators_are_resolved(self):
        specs = {"lib": "package Lib is\n   type Id is range 1 .. 9;\nend Lib;",
                 "lib.demo": "package Lib.Demo is\n   overriding procedure Go (Item : Lib.Id);\n"
                             "end Lib.Demo;"}
        body = "package body Lib.Demo is\nprocedure Go (Item : Id) is null;\nend Lib.Demo;\n"
        self.assertEqual(body_lines(specs["lib.demo"], body, "Go", specs), [[2]])

    def test_only_bodies_of_the_package_itself_count(self):
        body = ("package body Demo is\n   procedure Run is\n      procedure Go is null;\n   begin\n"
                "      Go;\n   end Run;\n   procedure Go is null;\nend Demo;\n")
        self.assertEqual(body_lines("package Demo is\n   procedure Go;\nend Demo;", body, "Go"), [[7]])

    def test_operations_of_a_nested_package_open_their_own_bodies(self):
        spec = ("package Lib.Demo is\n   package Inner is\n      procedure Go;\n   end Inner;\n"
                "end Lib.Demo;\n")
        body = ("package body Lib.Demo is\n   procedure Go is null;\n   package body Inner is\n"
                "      procedure Go is null;\n   end Inner;\nend Lib.Demo;\n")
        self.assertEqual(self.published(spec, body, [("Go", 3, 4)]), [])
        self.assertIn("the matching subprogram bodies are on lines [4]",
                      "\n".join(self.published(spec, body, [("Go", 3, 2)])))

    def test_clauses_and_names_apply_on_their_own_side(self):
        def lines(spec: str, body: str) -> list[int]:
            return body_lines(spec, body, "P")[0]
        spec = "with Lib.Money;{} package Lib.Demo is\nprocedure P (X : {});\nend Lib.Demo;"
        body = "package body Lib.Demo is\n{}\nprocedure P (X : {}) is null;\nend Lib.Demo;"
        # The body's use clause does not explain a direct name in the
        # specification; the specification's explains both.
        self.assertEqual(lines(spec.format("", "Amount"), body.format("use Money;", "Money.Amount")), [])
        self.assertEqual(lines(spec.format(" use Lib.Money;", "Amount"), body.format("", "Money.Amount")), [3])
        self.assertEqual(lines(spec.format("", "Money.Amount"), body.format("use Money;", "Amount")), [3])
        # A parameter keeps its name when the body declares a type like it.
        self.assertEqual(lines(spec.format("", "Money.Amount"),
                               body.format("type X is (A, B);", "Money.Amount")), [3])

    def test_a_body_link_must_open_the_body_page(self):
        with tempfile.TemporaryDirectory() as tmp:
            setting, repo, site = self.build(Path(tmp))
            page = site / f"api/{A1}.html"
            page.write_text(page.read_text().replace("demo.adb.html#L7", "demo.ads.html#L7"))
            self.assertIn("body link does not open api/source/src/demo.adb.html",
                          "\n".join(self.problems(setting, repo, site)))

    def test_nesting_is_read_exactly_or_not_at_all(self):
        def depths(text: str) -> list[int]:
            return [len(a) for a in ada_names.nesting([t.low for t in ada_specs.code_tokens(text)])]
        body = """with Lib;
            package body P is
               type R (D : Boolean) is record
                  case D is when True => X : Integer; when False => null; end case;
               end record with Size => 64;
               type N is new T with null record;
               type A is access protected procedure (X : Integer);
               package I is new G (T);
               function "=" (L, R : N) return Boolean is (if L.X = 1 then True else False);
               function F return Integer with Pre => True is
               begin
                  return X : Integer := 1 do if X = 1 then null; end if; end return;
               end F;
               protected Lock is procedure Take; entry Wait; private Busy : Boolean; end Lock;
               protected body Lock is
                  procedure Take is null;
                  entry Wait when not Busy is begin null; end Wait;
               end Lock;
               task body Work is begin select accept Stop do null; end Stop; or terminate; end select; end Work;
               procedure Q is separate;
               function Three return Numbers is [1, 2, 3];
               Mark : Integer;
            begin
               Outer : while True loop declare Y : Integer; begin null; end; exit Outer; end loop Outer;
            end P;"""
        words = [t.low for t in ada_specs.code_tokens(body)]
        self.assertEqual({w: depths(body)[words.index(w)] for w in ("lib", "case", "i", "take", "mark")},
                         {"lib": 0, "case": 2, "i": 1, "take": 2, "mark": 1})
        for wrong in ("package P is", "package P is end Q;", "package P is end P; end P;",
                      "package body P is procedure Q is begin if X then null; end loop; end Q; end P;",
                      "package P is procedure Q (X : Integer; end P;",
                      "package P is X : Integer := 1); end P;", "package P is end P; (",
                      "package P is ) X : Integer ( ; end P;"):
            with self.subTest(wrong), self.assertRaises(ValueError):
                depths(wrong)

    def published(self, spec: str, body: str, links: list[tuple[str, int | None, int | None]],
                  omissions: dict[int, str] | None = None, lib: str = LIB) -> list[str]:
        """Problems of a site that shows ``spec`` and ``body`` of Lib.Demo and
        whose headings have ``links``: name, specification line, body line."""
        with tempfile.TemporaryDirectory() as tmp:
            repo, site = Path(tmp) / "repo", Path(tmp) / "site"
            files = {"src/demo.ads": spec, "src/demo.adb": body}
            write(repo, "src/lib.ads", lib)
            line = next(n for n, text in enumerate(lib.splitlines(), 1) if text.startswith("package "))
            write(site, f"api/{A2}.html", f'<h1>Lib</h1><a class="view-source" href="source/src/lib.ads.html#L{line}'
                                          '">View specification</a>')
            write(site, "api/source/src/lib.ads.html", source_page("src/lib.ads", lib, "").replace(A1, A2))
            for path, text in files.items():
                write(repo, path, text)
            shown = {d.line: " ".join(d.code) for d in ada_specs.scan_text(spec, "demo.ads").visible}
            own = [next(n for n, line in enumerate(t.splitlines(), 1) if "package " in line)
                   for t in files.values()]
            opens = '<a class="view-source" href="source/src/demo.{}.html#L{}">View {}</a>'
            page = "<h1>Lib.Demo</h1>" + opens.format("ads", own[0], "specification") + \
                opens.format("adb", own[1], "body")
            navigation = {"ads": f'<a href="demo.adb.html#L{own[1]}">b</a>',
                          "adb": f'<a href="demo.ads.html#L{own[0]}">s</a>'}
            for name, line, target in links:
                page += f"<h4 id=x>{name}</h4>"
                if line:
                    page += opens.format("ads", line, "specification")
                if target:
                    page += opens.format("adb", target, "body")
                    navigation["ads"] += f'<a href="demo.adb.html#L{target}">b</a>'
                    navigation["adb"] += f'<a href="demo.ads.html#L{line}">s</a>'
                page += f"<pre class=ada-code-snippet><code>{shown.get(line, name)}</code></pre>"
            write(site, f"api/{A1}.html", page)
            for suffix, (path, text) in zip(("ads", "adb"), files.items()):
                write(site, f"api/source/{path}.html",
                      source_page(path, text, f"<nav>{navigation[suffix]}</nav>"))
            write(site, "api/presentation.json", json.dumps({"source_view": {"files": [
                {"source": "src/demo.ads", "declarations": [
                    {"line": n, "body_omission": r} for n, r in (omissions or {}).items()]}]}}))
            data = {"sources": {"src/demo.ads": {"package": "Lib.Demo"}, "src/lib.ads": {"package": "Lib"}},
                    "bodies": {"src/demo.adb": {"package": "Lib.Demo"}}}
            setting = source_check.Settings(2, source_check.MODES[2], "m", "0" * 64)
            problems, self.facts = source_check.page_problems(site, repo, setting, data)
            return problems

    def test_a_renaming_never_opens_a_body(self):
        spec = "package Lib.Demo is\n   procedure Run;\n   procedure Go renames Run;\nend Lib.Demo;\n"
        body = ("package body Lib.Demo is\n   procedure Run is\n      procedure Go is\n      begin\n"
                "         null;\n      end Go;\n   begin\n      Go;\n   end Run;\nend Lib.Demo;\n")
        reason = {3: "specification-renaming"}
        self.assertEqual(self.published(spec, body, [("Run", 2, 2), ("Go", 3, None)], reason), [])
        self.assertIn("a renaming has no body of its own",
                      "\n".join(self.published(spec, body, [("Run", 2, 2), ("Go", 3, 3)])))
        # Its missing link needs the enhancer's reason like any other.
        self.assertIn("the source shows a renaming",
                      "\n".join(self.published(spec, body, [("Run", 2, 2), ("Go", 3, None)])))

    def test_overloads_keep_their_own_bodies(self):
        spec = ("with Lib.Money;\npackage Lib.Demo is\n   type Amount is range 0 .. 5;\n"
                "   procedure P (X : Money.Amount);\n   procedure P (X : Amount);\nend Lib.Demo;\n")
        body = ("with Lib.Other;\npackage body Lib.Demo is\n   package M renames Lib.Money;\n"
                "   procedure P (X : M.Amount) is\n      package M renames Lib.Other;\n"
                "      use Money;\n   begin\n      null;\n   end P;\n"
                "   procedure P (X : Amount) is null;\nend Lib.Demo;\n")
        kind = ("Amount", 3, None)
        self.assertEqual(self.published(spec, body, [kind, ("P", 4, 4), ("P", 5, 10)]), [])
        for links in ([kind, ("P", 4, 10), ("P", 5, 10)], [kind, ("P", 4, 10), ("P", 5, 4)]):
            with self.subTest(links):
                self.assertIn("but the matching subprogram bodies are on lines [4]",
                              "\n".join(self.published(spec, body, links)))
        # A nested package hides the library package with the same simple name.
        spec = ("with Lib.Money;\npackage Lib.Demo is\n   package Money is\n"
                "      type Amount is range 0 .. 5;\n   end Money;\n"
                "   procedure P (X : Lib.Money.Amount);\n   procedure P (X : Money.Amount);\n"
                "end Lib.Demo;\n")
        body = ("package body Lib.Demo is\n   procedure P (X : Lib.Money.Amount) is null;\n"
                "   procedure P (X : Money.Amount) is null;\nend Lib.Demo;\n")
        self.assertEqual(self.published(spec, body, [("P", 6, 2), ("P", 7, 3)]), [])
        self.assertTrue(self.published(spec, body, [("P", 6, 3), ("P", 7, 2)]))

    def test_a_later_renaming_does_not_move_a_link(self):
        """The independent review's fixture as a published site."""
        lib = ("with Types_A, Types_B;\npackage Lib is\n   package R1 renames Types_A;\n"
               "   package R2 renames Types_B;\nend Lib;\n")
        spec = "package Lib.Demo is\n   procedure P (X : R1.T);\nend Lib.Demo;\n"
        body = ("with Types_A, Types_C;\npackage body Lib.Demo is\n   procedure P (X : R1.T) is null;\n"
                "   procedure P (X : R2.T) is null;\n   package R1 renames Types_C;\n"
                "   package R2 renames Types_A;\nend Lib.Demo;\n")
        self.assertEqual(self.published(spec, body, [("P", 2, 3)], lib=lib), [])
        self.assertIn("body link opens line 4 of src/demo.adb, but the matching subprogram bodies are on lines [3]",
                      "\n".join(self.published(spec, body, [("P", 2, 4)], lib=lib)))

    def test_a_lost_link_of_one_overload_is_not_the_reviewed_one(self):
        """A link that disappears, end to end: the enhancer's reason is
        plausible, but the reviewed record names another overload."""
        spec = ("package Lib.Demo is\n   type A is new Integer;\n   type B is new Integer;\n"
                "   procedure P (X : A);\n   procedure P (X : B);\nend Lib.Demo;\n")
        body = ("package body Lib.Demo is\n   procedure P (X : A) is null;\n"
                "   procedure P (X : B) is null;\nend Lib.Demo;\n")
        kinds = [("A", 2, None), ("B", 3, None)]
        reviewed = {"unresolved_body_links": ["procedure lib.demo.p (x : lib.demo.a)"]}
        why = "unsupported-or-unresolved-profile"
        self.assertEqual(self.published(spec, body, kinds + [("P", 4, None), ("P", 5, 3)], {4: why}), [])
        self.assertEqual(docs.unresolved_problems(reviewed, self.facts.no_body_link), [])
        self.assertEqual(self.published(spec, body, kinds + [("P", 4, 2), ("P", 5, None)], {5: why}), [])
        self.assertEqual([p.split(" has ")[0] for p in docs.unresolved_problems(reviewed, self.facts.no_body_link)],
                         ["procedure lib.demo.p (x : lib.demo.b)",
                          "api-scope.json unresolved_body_links: procedure lib.demo.p (x : lib.demo.a)"])

    def test_a_body_form_excuses_a_missing_link_only_where_the_source_has_it(self):
        """The enhancer does not link null procedures and expression functions
        that complete a declaration. Its word is not enough: the one matching
        body must have that form, and the operation is reviewed like others."""
        spec = ("package Lib.Demo is\n   procedure P (X : Integer);\n   procedure P (X : Boolean);\n"
                "   function F return Integer;\nend Lib.Demo;\n")
        body = ("package body Lib.Demo is\n   procedure P (X : Integer) is null;\n"
                "   procedure P (X : Boolean) is\n   begin\n      null;\n   end P;\n"
                "   function F return Integer is (1);\nend Lib.Demo;\n")
        null, expression = "implementation-null", "implementation-expression"
        integer, boolean = ("procedure lib.demo.p (x : standard.integer)",
                            "procedure lib.demo.p (x : standard.boolean)")
        links = [("P", 2, None), ("P", 3, 3), ("F", 4, None)]
        self.assertEqual(self.published(spec, body, links, {2: null, 4: expression}), [])
        self.assertEqual([(line, category) for _, _, line, category, _, _ in self.facts.no_body_link],
                         [(2, "null procedure as body"), (4, "expression function as body")])
        reviewed = {"unresolved_body_links": [integer, "function lib.demo.f return standard.integer"]}
        self.assertEqual(docs.unresolved_problems(reviewed, self.facts.no_body_link), [])
        for entries in ([], reviewed["unresolved_body_links"][:1],
                        [boolean, reviewed["unresolved_body_links"][1]]):
            with self.subTest(entries):
                self.assertTrue(docs.unresolved_problems({"unresolved_body_links": entries},
                                                         self.facts.no_body_link))
        # Another form, an ordinary body, no matching body, or two of them.
        missing = body.replace("P (X : Integer) is null", "P (X : Float) is null")
        twice = body.replace("   function F", "   procedure P (X : Integer) is null;\n   function F")
        for source, reasons in ((body, {2: expression, 4: expression}), (body, {2: null, 4: null}),
                                (missing, {2: null, 4: expression}), (twice, {2: null, 4: expression})):
            with self.subTest(reasons, source=source):
                self.assertIn("the source shows a unsupported or unresolved profile, but the enhancer recorded",
                              "\n".join(self.published(spec, source, links, reasons)))
        self.assertIn("P: no body link; the source shows a unsupported or unresolved profile", "\n".join(
            self.published(spec, body, [("P", 2, 2), ("P", 3, None), ("F", 4, 7)], {3: null})))

    def test_two_operations_cannot_open_one_body(self):
        spec = "package Lib.Demo is\n   procedure P;\n   procedure P;\nend Lib.Demo;\n"
        body = "package body Lib.Demo is\n   procedure P is null;\nend Lib.Demo;\n"
        self.assertIn("two operations open the body on line 2",
                      "\n".join(self.published(spec, body, [("P", 2, 2), ("P", 3, 2)])))

    def test_unknown_headings_and_unreadable_bodies_are_reported(self):
        spec = "package Lib.Demo is\n   procedure P;\nend Lib.Demo;\n"
        body = "package body Lib.Demo is\n   procedure P is null;\nend Lib.Demo;\n"
        self.assertEqual(self.published(spec, body, [("P", 2, 2)]), [])
        self.assertIn("P: 0 declarations are the one shown under this heading without a source link",
                      "\n".join(self.published(spec, body, [("P", None, None)])))
        self.assertIn("the specification declares no Ghost",
                      "\n".join(self.published(spec, body, [("P", 2, 2), ("Ghost", None, None)])))
        self.assertIn("cannot read the declarations", "\n".join(self.published(
            spec, body.replace("end Lib.Demo", "end Lib.Other"), [("P", 2, 2)])))

    def test_rendered_declarations_are_modelled_exactly(self):
        literals = [f"L{n}" for n in range(1, 13)]
        unit = ada_specs.scan_text(f"""package Demo is
               type Kind is ({", ".join(literals)});
               type Short is (A, B);
               procedure Go (Self : Kind) is abstract;
               overriding procedure Stop (Self : in out Kind);
               function Own (Value : String) return Text renames Lib.Convert;
            end Demo;""", "demo.ads")
        kind, short, go, stop, own = unit.visible

        def shown(declaration, text):
            return source_check.snippet_tokens(text) in source_check.rendered_code(declaration)
        first = ", ".join(literals[:8])
        self.assertTrue(shown(kind, f"type Kind is ({first},\n,\n,\n\u2026, L12);"))
        for wrong in (f"type Kind is ({first},\n,\n\u2026, L12);",       # an excess comma short
                      f"type Kind is ({first},\n,\n,\n\u2026, L11);",   # another last literal
                      f"type Kind is ({first}, \u2026, L12);", "type Kind is (\u2026);"):
            with self.subTest(wrong):
                self.assertFalse(shown(kind, wrong))
        self.assertIsNone(source_check.abbreviated(short))
        self.assertTrue(shown(go, "procedure Go (Self : Kind)"))
        self.assertFalse(shown(go, "procedure Go (Self : in out Kind)"))
        self.assertTrue(shown(stop, "procedure Stop (Self : in out Kind)"))
        self.assertFalse(shown(stop, "procedure Stop (Self : in out Kind) is null"))
        self.assertTrue(shown(own, "function Own (Value : String) return Text"))
        self.assertFalse(shown(own, "function Own (Value : String) return Other"))

    def test_generic_packages_publish_a_specification_but_no_body(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write(root, "src/pool.ads", "generic\n   type Item is private;\npackage Pool is\nend Pool;\n")
            write(root, "src/pool.adb", "package body Pool is\nend Pool;\n")
            write(root, "src/pool-secret.ads",
                  "private generic\n   type T is private;\npackage Pool.Secret is\nend Pool.Secret;\n")
            self.assertEqual(source_check.eligible(root, ["src"]), ({"src/pool.ads": "Pool"}, {}))

    def test_missing_body_links_need_the_reason_the_source_shows(self):
        text = """package Demo is
               procedure A is abstract;
               procedure N is null;
               function E return Integer is (1);
               procedure R renames Lib.Run;
               procedure P;
            end Demo;"""
        unit = ada_specs.scan_text(text, "demo.ads")
        generic = ada_specs.scan_text("generic\n" + text, "demo.ads")
        self.assertEqual([source_check.omission(d, unit, True) for d in unit.visible], [
            "abstract declaration", "null declaration", "specification-only implementation",
            "renaming", "unsupported or unresolved profile"])
        self.assertEqual(source_check.omission(unit.visible[4], unit, False), "package without a body")
        self.assertEqual(source_check.omission(generic.visible[4], generic, False),
                         "generic package without a published body")
        # A link that disappears must be explained by the enhancer's own record.
        for reason, accepted in (("unsupported-or-unresolved-profile", True),
                                 ("specification-abstract", False), (None, False)):
            with self.subTest(reason), tempfile.TemporaryDirectory() as tmp:
                setting, repo, site = self.build(Path(tmp))
                for name, old in ((f"api/{A1}.html", '<a class="view-source" href="source/src/demo.adb.html#L7">'
                                   'View body</a>'),
                                  ("api/source/src/demo.ads.html", '<li><a href="#L6">Demo.Next (line 6)</a> '
                                   '<a href="demo.adb.html#L7">x</a></li>'),
                                  ("api/source/src/demo.adb.html", '<li><a href="#L7">Demo.Next (line 7)</a> '
                                   '<a href="demo.ads.html#L6">x</a></li>')):
                    page = (site / name).read_text()
                    self.assertIn(old, page)
                    (site / name).write_text(page.replace(old, ""))
                entry = {"line": 6} | ({"body_omission": reason} if reason else {})
                write(site, "api/presentation.json", json.dumps(
                    {"source_view": {"files": [{"source": "src/demo.ads", "declarations": [entry]}]}}))
                problems = self.problems(setting, repo, site)
                self.assertEqual(problems == [], accepted, problems)
                self.assertEqual(self.facts.no_body_link,
                                 [("Demo", "Next", 6, "unsupported or unresolved profile", 1,
                                   "function demo.next (item : standard.integer) return standard.integer")])
                self.assertEqual(self.facts.packages["Demo"], {
                    "declarations": 3, "specification_links": 2, "operations": 2, "body_links": 1})

    def test_only_operators_may_lack_a_specification_link(self):
        def problems(name: str) -> list[str]:
            with tempfile.TemporaryDirectory() as tmp:
                setting, repo, site = self.build(Path(tmp))
                spec = DEMO_SPEC.replace("   --  Raised never.", f"   --  Compares.\n   function {name} "
                                         "(Left, Right : Integer) return Boolean;\n\n   --  Raised never.")
                write(repo, "src/demo.ads", spec)
                page = site / f"api/{A1}.html"
                page.write_text(page.read_text() + f"<h4 id={A2}>{name}</h4><pre class=ada-code-snippet>"
                                f"<code>function {name} (Left, Right : Integer) return Boolean</code></pre>")
                found = self.problems(setting, repo, site)
                self.kinds = [kind for _, title, kind, _ in self.facts.unlinked if title == name]
                return [p for p in found if "needs a specification link" in p]
        self.assertEqual(problems('"="'), [])
        self.assertEqual(self.kinds, ["operator"])
        self.assertEqual(len(problems("Same")), 1)

    def test_settings_require_a_supported_pinned_table(self):
        self.assertIsNone(source_check.settings({}))
        good = {"schema_version": 1, "mode": "public-specifications",
                "native_manifest": "docs/x.json", "native_manifest_sha256": "a" * 64}
        self.assertEqual(source_check.settings({"source_view": good}).schema, 1)
        for bad in ({"schema_version": 2}, {"mode": "public-specifications-and-bodies"},
                    {"native_manifest": "../x.json"}, {"native_manifest_sha256": "abc"},
                    {"extra": 1}):
            with self.subTest(bad), self.assertRaises(ValueError):
                source_check.settings({"source_view": dict(good, **bad)})

    def test_configuration_table_is_replaced_not_duplicated(self):
        text = '[sources]\ndirectories = ["src"]\n\n[source_view]\nschema_version = 1\n\n[x]\ny = 1\n'
        self.assertNotIn("source_view", docs.without_source_view(text))
        self.assertIn("[x]", docs.without_source_view(text))
        updated = docs.with_source_view(text, 2, "docs/b.json", "f" * 64)
        self.assertEqual(updated.count("[source_view]"), 1)
        self.assertEqual(source_check.settings(__import__("tomllib").loads(updated)).manifest,
                         "docs/b.json")

    def test_ci_never_adopts_evidence(self):
        with mock.patch.dict(os.environ, {"GITHUB_ACTIONS": "true"}), \
                self.assertRaisesRegex(docs.DocsError, "CI and publication only verify"):
            docs.cmd_source_pin(mock.Mock(adopt=True, schema=None, gnatdoc="gnatdoc"))

    def test_pin_utility_comes_from_the_reviewed_source_distribution(self):
        pin = docs.load_json(docs.TOOLCHAIN)["enhancer"]
        name = pin["sdist_url"].rsplit("/", 1)[1]
        with tempfile.TemporaryDirectory() as tmp:
            fake = write(Path(tmp), name, "not the release")
            with mock.patch.object(docs, "TOOLS", Path(tmp) / "tools"), \
                    mock.patch.dict(os.environ, {"ENHANCER_SDIST": str(fake)}), \
                    self.assertRaisesRegex(docs.DocsError, "published v0.1.10 digest"):
                docs.pin_tool()
            # An archive with the right digest but another script is refused.
            archive = Path(tmp) / "x" / name
            archive.parent.mkdir()
            script = write(Path(tmp), "pin_source_view.py", "print('substitute')\n")
            import tarfile
            with tarfile.open(archive, "w:gz") as tar:
                tar.add(script, arcname=pin["pin_script"]["path"])
            digest = hashlib.sha256(archive.read_bytes()).hexdigest()
            with mock.patch.object(docs, "TOOLS", Path(tmp) / "tools"), \
                    mock.patch.object(docs, "load_json", return_value={
                        "enhancer": dict(pin, sdist_sha256=digest)}), \
                    mock.patch.dict(os.environ, {"ENHANCER_SDIST": str(archive)}), \
                    self.assertRaisesRegex(docs.DocsError, "differs from the reviewed utility"):
                docs.pin_tool()

    def test_repository_evidence_matches_the_tree(self):
        setting = docs.source_settings()
        if setting is None:
            self.skipTest("source browsing is disabled")
        _, problems = source_check.evidence_problems(docs.ROOT, setting, docs.source_directories())
        self.assertEqual(problems, [])


class QuietHandler(http.server.SimpleHTTPRequestHandler):
    """Static file handler that keeps request logs out of the test output."""

    def log_message(self, format, *args):
        pass


class PagesTests(unittest.TestCase):
    """Only the verified build of the current commit is staged, and verified live."""

    IDENTITY = {"commit": "a" * 40, "tree": "b" * 40, "modified": False}

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.site = self.root / "site"
        write(self.site, "index.html", '<a href="api/index.html">API</a>\n')
        write(self.site, "api/index.html", '<script src="gnatdoc-navigation.js"></script>\n')
        write(self.site, "api/gnatdoc-navigation.js", "fetch('gnatdoc-search-index.json')\n")
        files = site_check.tree(self.site)
        source = {k: self.IDENTITY[k] for k in ("commit", "tree")} | {"modified": False}
        tools = {"gnatdoc": {"path": "/local/gnatdoc", "version": "GNATdoc 26.0.0", "release": "r",
                             "sha256": "c" * 64, "archive_sha256": "d" * 64},
                 "enhancer": {"path": "/local/enhancer", "version": "0.1.10",
                              "wheel_sha256": "e" * 64, "wheel_url": "https://example.invalid/w"}}
        self.build = {"source": source, "tools": tools, "site_files": files,
                      "site_sha256": pages.tree_digest(files), "native_sha256": "f" * 64}
        self.check = {"source": dict(source), "problems": [],
                      "facts": {"reproducible": True, "site_sha256": pages.tree_digest(files)}}

    def tearDown(self):
        self.tmp.cleanup()

    def stage(self, identity=None, **options):
        return pages.stage(self.site, self.root / "pages", self.build, self.check,
                           identity or self.IDENTITY, {"id": "7", "attempt": "1"}, **options)

    def test_stages_exact_copy_with_record(self):
        record = self.stage()
        staged = site_check.tree(self.root / "pages")
        self.assertEqual(set(staged), set(self.build["site_files"]) | {pages.RECORD})
        self.assertEqual(record["source"], self.IDENTITY)
        self.assertEqual(record["files"], self.build["site_files"])
        text = (self.root / "pages" / pages.RECORD).read_text()
        self.assertNotIn("/local/", text)  # tool paths of the build host are not published
        self.assertEqual(json.loads(text)["run"], {"id": "7", "attempt": "1"})

    def assertRefused(self, fragment, **options):
        with self.assertRaises(pages.PagesError) as caught:
            self.stage(**options)
        self.assertIn(fragment, str(caught.exception))
        self.assertFalse((self.root / "pages").exists())

    def test_refuses_build_of_another_commit(self):
        self.assertRefused("not the current commit", identity=dict(self.IDENTITY, commit="9" * 40))

    def test_refuses_uncommitted_changes_unless_previewing(self):
        modified = dict(self.IDENTITY, modified=True)
        self.assertRefused("uncommitted changes", identity=modified)
        self.assertTrue(self.stage(identity=modified, allow_modified=True)["source"]["modified"])

    def test_refuses_site_that_differs_from_verified_build(self):
        write(self.site, "api/index.html", "<p>changed after verification</p>\n")
        self.assertRefused("differs from the verified build")

    def test_refuses_extra_hidden_and_root_absolute_files(self):
        write(self.site, ".nojekyll", "")
        write(self.site, "guides/x.html", '<a href="/api/index.html">root</a>\n')
        self.build["site_files"] = site_check.tree(self.site)
        digest = pages.tree_digest(self.build["site_files"])
        self.build["site_sha256"] = self.check["facts"]["site_sha256"] = digest
        with self.assertRaises(pages.PagesError) as caught:
            self.stage()
        self.assertIn("hidden files", str(caught.exception))
        self.assertIn('guides/x.html:1: href="/', str(caught.exception))

    def test_refuses_failed_or_unreproducible_check(self):
        self.check["problems"] = ["broken link"]
        self.check["facts"]["reproducible"] = False
        self.assertRefused("reported 1 problems")

    def serve(self, folder: Path):
        handler = functools.partial(QuietHandler, directory=str(folder))
        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        return f"http://127.0.0.1:{server.server_address[1]}/ada-market-framework/"

    def live(self, record_bytes, url, **options):
        return pages.verify_live(url, record_bytes, "n", timeout=options.get("timeout", 5),
                                 interval=0.01, sleep=lambda _: None)

    def test_live_site_under_repository_path_is_verified(self):
        self.stage()
        published = self.root / "www" / "ada-market-framework"
        shutil.copytree(self.root / "pages", published)
        record = (self.root / "pages" / pages.RECORD).read_bytes()
        url = self.serve(self.root / "www")
        evidence = self.live(record, url)
        self.assertEqual(evidence["status"], "verified")
        self.assertEqual(evidence["urls_checked"], len(self.build["site_files"]) + 3)
        (published / "api/gnatdoc-navigation.js").write_text("tampered\n")
        with self.assertRaises(pages.PagesError) as caught:
            self.live(record, url, timeout=0.05)
        self.assertIn("api/gnatdoc-navigation.js: content differs", str(caught.exception))

    def test_live_site_serving_another_publication_is_rejected(self):
        self.stage()
        published = self.root / "www" / "ada-market-framework"
        shutil.copytree(self.root / "pages", published)
        stale = json.loads((published / pages.RECORD).read_text())
        stale["source"]["commit"] = "0" * 40
        (published / pages.RECORD).write_text(json.dumps(stale))
        record = (self.root / "pages" / pages.RECORD).read_bytes()
        with self.assertRaises(pages.PagesError) as caught:
            self.live(record, self.serve(self.root / "www"), timeout=0.05)
        self.assertIn("publication.json: content differs", str(caught.exception))

    def test_live_check_requires_https_outside_loopback(self):
        with self.assertRaises(pages.PagesError):
            self.live(b"{}", "http://zackboll.github.io/ada-market-framework/")


class InstructionTests(unittest.TestCase):
    """Commands that regenerate reviewed evidence run GNATdoc on libraries
    that import Sparrow, so without Alire they fail: every active instruction
    and message gives them with ``alr -n exec --``."""

    COMMAND = re.compile(r"(alr -n exec -- )?make docs-(?:source-pin-adopt|source-pin|coverage-baseline)\b")

    def bare(self, text: str) -> list[str]:
        # A table of targets names them under a heading that says how to run them.
        lines = [re.sub(r"^\| `make [a-z-]+` \|", "|", line) for line in text.split("\n")]
        joined = re.sub(r"\s+", " ", re.sub(r'(?m)^\s*#+|"\s*\n\s*f?"', " ", "\n".join(lines)))
        return [match[0] for match in self.COMMAND.finditer(joined) if not match[1]]

    def test_evidence_commands_name_the_alire_environment(self):
        for bare in ("run `make docs-source-pin`", "# then `make\n# docs-source-pin-adopt`",
                     'f"run `make "\n    f"docs-coverage-baseline`"'):
            self.assertEqual(len(self.bare(bare)), 1, bare)
        self.assertEqual(self.bare("`alr -n exec --\n  make docs-source-pin`"), [])
        self.assertEqual(self.bare("| `make docs-source-pin` | Writes it. |"), [])
        active = [docs.ROOT / name for name in (
            "AGENTS.md", "README.md", "Makefile", "docs/api-documentation.md", "docs/documentation-standard.md",
            "docs/gnatdoc/enhance.toml")] + sorted((docs.ROOT / "docs/gnatdoc").glob("*.py"))
        self.assertGreater(sum(len(self.COMMAND.findall(p.read_text())) for p in active), 5)
        for path in active:
            with self.subTest(path.name):
                self.assertEqual(self.bare(path.read_text(encoding="utf-8")), [])


class ScopeTests(unittest.TestCase):
    """The committed scope, GPRs and enhancer configuration agree."""

    def test_repository_scope_is_consistent(self):
        self.assertEqual(docs.scope_problems(), [])

    def test_every_tracked_specification_is_classified(self):
        data, unclassified = docs.inventory()
        self.assertEqual(unclassified, [])
        public = {state: {r["unit"] for r in data["units"]
                          if r["publication"] == state and not r["private_unit"]}
                  for state in ("published", "measured")}
        self.assertEqual(public["published"], {
            "Market", "Market.Backtest", "Market.Backtest.Allocation", "Market.Backtest.Benchmarks",
            "Market.Backtest.Costs", "Market.Backtest.Intraday", "Market.Backtest.Intraday.Allocation",
            "Market.Backtest.Intraday.Benchmarks", "Market.Backtest.Intraday.Performance",
            "Market.Backtest.Intraday.Performance.Relative", "Market.Backtest.Intraday.Portfolios",
            "Market.Backtest.Money", "Market.Backtest.Performance",
            "Market.Backtest.Performance.Relative", "Market.Backtest.Portfolios",
            "Market.Backtest.Portfolios.Segmented", "Market.Backtest.Sizing", "Market.Bars",
            "Market.Collection", "Market.Collection.Calendars", "Market.Collection.Intraday",
            "Market.Collection.Intraday.Calendars", "Market.Fixtures", "Market.Indicators",
            "Market.Indicators.ATR", "Market.Indicators.Bollinger", "Market.Indicators.EMA",
            "Market.Indicators.MACD", "Market.Indicators.RSI", "Market.Indicators.SMA",
            "Market.Reference", "Market.Reference.Buy_Hold", "Market.Reference.Cash",
            "Market.Reference.Dual_SMA", "Market.Reference.Intraday",
            "Market.Reference.Intraday.Buy_Hold", "Market.Reference.Intraday.Cash",
            "Market.Reference.Intraday.Dual_SMA", "Market.Reference.Intraday.RSI",
            "Market.Reference.RSI", "Market.Replay",
            "Market.Replay.Intraday", "Market.Replay.Intraday.SQLite", "Market.Replay.SQLite",
            "Market.Storage", "Market.Storage.SQLite", "Market.Strategies",
            "Market.Strategies.Intraday", "Market.Strategies.Intraday.Runner",
            "Market.Strategies.Runner", "Market.Validation", "Market.Validation.Analysis",
            "Market.Validation.Benchmarks", "Market.Validation.Continuous",
            "Market.Validation.Continuous.Analysis", "Market.Validation.Continuous.Sensitivity",
            "Market.Validation.Continuous.Sensitivity.Analysis", "Market.Validation.Intraday",
            "Market.Validation.Intraday.Holdouts", "Market.Validation.Intraday.Holdouts.Continuous",
            "Market.Validation.Intraday.Holdouts.Continuous.Benchmarks",
            "Market.Validation.Intraday.Holdouts.Continuous.Benchmarks.Sources",
            "Market.Validation.Intraday.Holdouts.Continuous.Sensitivity",
            "Market.Validation.Intraday.Holdouts.Continuous.Sensitivity.Analysis",
            "Market.Validation.Intraday.Holdouts.Continuous.Sources",
            "Market.Validation.Intraday.Holdouts.Continuous.Stability",
            "Market.Validation.Intraday.Holdouts.Walk_Forward",
            "Market.Validation.Intraday.Holdouts.Walk_Forward.Stability",
            "Market.Validation.Intraday.Stability", "Market.Validation.Intraday.Windows",
            "Market.Validation.Regimes", "Market.Validation.Regimes.Analysis",
            "Market.Validation.Sensitivity", "Market.Validation.Sensitivity.Analysis",
            "Market.Validation.Sensitivity.Runs", "Market.Validation.Sensitivity.Scenarios",
            "Market.Validation.Stability", "Market.Validation.Statistics",
            "Market.Validation.Statistics.Bootstrap", "Market.Validation.Statistics.Continuous",
            "Market.Validation.Statistics.Distributions", "Market.Validation.Statistics.Inference",
            "Market.Validation.Statistics.Intraday", "Market.Validation.Statistics.Multiple_Testing",
            "Market.Validation.Statistics.Overfitting",
            "Market.Validation.Statistics.Overfitting.CSCV", "Market.Validation.Statistics.Random",
            "Market.Validation.Statistics.Trials", "Market.Validation.Statistics.Trials.From_Sweeps",
            "Market.Validation.Walk_Forward", "Market.Validation.Windows"})
        # The optimization library waits for finding U13; the others are
        # internal components.
        self.assertEqual(public["measured"], {
            "Alpaca", "Alpaca.Collector", "Alpaca.Datasets", "Alpaca.HTTPS", "Alpaca.JSON",
            "Alpaca.Pages", "Alpaca.Requests", "Alpaca.Storage_Import", "Alpaca.Sync", "Alpaca.Times",
            "Market.Analysis", "Market.Data_Access", "Market.Data_Access.Client",
            "Market.Data_Access.Exports", "Market.Data_Access.Protocol",
            "Market.Data_Access.Storage_Import", "Market.Data_Access.Wire", "Market.Filesystem",
            "Market.Filesystem.Paths", "Market.Filesystem.Privacy", "Market.Optimization",
            "Market.Optimization.Analysis", "Market.Optimization.Analysis.From_Sweeps",
            "Market.Optimization.Intraday_Analysis",
            "Market.Optimization.Intraday_Analysis.From_Sweeps", "Market.Optimization.Intraday_Sweeps",
            "Market.Optimization.Sweeps", "Market.Web", "Market.Web.Server", "Research_Config",
            "Research_Config.Minute", "Research_Report", "Research_Report.Minute",
            "Research_Simulation", "Research_Simulation.Minute", "Sparrow.Http.Requests.Market_Local"})
        by_unit = {r["unit"]: r for r in data["units"]}
        # The credential policy, fixed destination and native filesystem
        # binding stay private units of measured projects, so GNATdoc never
        # renders them.
        for unit in ("Alpaca.HTTPS_Credentials", "Alpaca.HTTPS_Destination",
                     "Market.Filesystem.Native"):
            self.assertEqual((by_unit[unit]["publication"], by_unit[unit]["private_unit"]),
                             ("measured", True))
        # The HTTP server's route handlers, fixtures, assets and token check
        # are private children: internal to the server compositions.
        for unit in ("Market.Web.API", "Market.Web.Assets", "Market.Web.Chart_Data",
                     "Market.Web.Demo", "Market.Web.Queries", "Market.Web.Terminal_Assets",
                     "Market.Web.Server.Local_Auth"):
            self.assertEqual((by_unit[unit]["publication"], by_unit[unit]["private_unit"]),
                             ("measured", True))
        self.assertEqual((by_unit["Market.Replay.SQLite"]["support"],
                          by_unit["Market.Replay.SQLite"]["publication"]), ("library", "published"))
        self.assertEqual((by_unit["Market.Optimization.Selection_Order"]["publication"],
                          by_unit["Market.Optimization.Selection_Order"]["private_unit"]), ("measured", True))
        self.assertEqual((by_unit["Research_Config"]["support"],
                          by_unit["Research_Config"]["publication"]), ("component", "measured"))
        self.assertEqual(by_unit["Replay_Test_Data"]["publication"], "excluded")
        self.assertEqual(by_unit["Example_Averages"]["publication"], "excluded")

    def test_unclassified_specification_is_reported(self):
        with mock.patch.object(docs, "tracked_specs", return_value=["newcomponent/src/thing.ads"]):
            data, unclassified = docs.inventory()
        self.assertEqual(unclassified, ["newcomponent/src/thing.ads"])
        self.assertEqual(data["units"], [])

    def test_every_tracked_body_is_classified(self):
        data, unclassified = docs.inventory()
        self.assertEqual(unclassified, [])
        by_file = {r["file"]: r for r in data["bodies"]}
        self.assertEqual(set(by_file), set(docs.tracked_bodies()))
        # Production bodies either implement a classified specification
        # (subunits through their parent) or are application main programs.
        self.assertEqual({r["treatment"] for r in data["bodies"] if r["excluded_reason"] is None},
                         {"implementation", "application entry point"})
        self.assertEqual({r["unit"] for r in data["bodies"]
                          if r["treatment"] == "application entry point"},
                         {"Market_CLI", "Market_Alpaca", "Market_Backtest_Main",
                          "Market_Backtest_Terminal", "Market_Collection_Terminal",
                          "Market_Data_Request", "Market_Data_Service", "Market_History_Server",
                          "Market_Server", "Market_Storage_CLI", "Market_Sync_CLI"})
        # An exclusion rule decides the treatment even inside a project: the
        # compiled examples of api_examples.gpr are examples, not application code.
        example = by_file["examples/ada/example_bar.adb"]
        self.assertEqual((example["project"], example["treatment"]),
                         ("examples/ada/api_examples.gpr", "test or example"))
        helper = {r["file"]: r for r in data["units"]}["examples/ada/optimization_data.ads"]
        self.assertEqual(helper["treatment"], "test or example")
        load = by_file["sync/alpaca/alpaca-sync-load.adb"]
        self.assertEqual((load["kind"], load["specification"]),
                         ("subunit", "sync/alpaca/alpaca-sync.ads"))
        self.assertEqual(by_file["examples/ada/example_bar.adb"]["treatment"], "test or example")
        treatment = {r["unit"]: r["treatment"] for r in data["units"]}
        self.assertEqual([treatment[u] for u in ("Market.Backtest", "Market.Optimization", "Alpaca.Pages",
                                                 "Market.Data_Access.Coordinator",
                                                 "Market.Filesystem.Native", "Replay_Test_Data")],
                         ["published library API", "library API awaiting publication",
                          "measured engineering interface", "application-internal interface",
                          "private implementation unit", "test or example"])

    def test_unclassified_body_is_reported(self):
        with mock.patch.object(docs, "tracked_bodies", return_value=["newcomponent/src/thing.adb"]):
            data, unclassified = docs.inventory()
        self.assertEqual(unclassified, ["newcomponent/src/thing.adb"])
        self.assertEqual(data["bodies"], [])

    def test_scope_disagreement_is_reported(self):
        scope = docs.load_json(docs.SCOPE)
        for project in scope["projects"]:
            if project["gpr"] == "gpr/market_storage_interface.gpr":
                project["publication"] = "measured"
        with mock.patch.object(docs, "load_json",
                               side_effect=lambda path: scope if path == docs.SCOPE else
                               json.loads(path.read_text(encoding="utf-8"))):
            problems = docs.scope_problems()
        self.assertTrue(any("storage" in p for p in problems), problems)

    def test_unlisted_project_file_is_reported(self):
        real = docs.tracked_files
        with mock.patch.object(docs, "tracked_files", side_effect=lambda pattern: real(pattern) +
                               (["gpr/market_new.gpr"] if pattern == "gpr/*.gpr" else [])):
            problems = docs.scope_problems()
        self.assertEqual(problems, ["gpr/market_new.gpr is not classified in "
                                    "docs/gnatdoc/api-scope.json"])

    def test_unpublished_library_needs_a_recorded_limitation(self):
        scope = docs.load_json(docs.SCOPE)
        for project in scope["projects"]:
            if project["gpr"] == "gpr/market_optimization.gpr":
                del project["limitation"]
        with mock.patch.object(docs, "load_json",
                               side_effect=lambda path: scope if path == docs.SCOPE else
                               json.loads(path.read_text(encoding="utf-8"))):
            problems = docs.scope_problems()
        self.assertEqual(problems, ["gpr/market_optimization.gpr: an unpublished library must record "
                                    "the limitation that blocks its publication"])


class GuardTests(unittest.TestCase):
    """docs-guard on a small Git repository (MARKET-DOC-011 negative cases)."""

    SCOPE = {
        "projects": [
            {"gpr": "gpr/core.gpr", "source_dirs": ["core"], "support": "library",
             "publication": "published", "evidence": "x"},
            {"gpr": "gpr/store.gpr", "source_dirs": ["store"], "support": "library",
             "publication": "measured", "evidence": "x", "limitation": "y"},
            {"gpr": "gpr/tool.gpr", "source_dirs": ["tool"], "support": "component",
             "publication": "deferred", "evidence": "x"},
        ],
        "excluded": [{"pattern": "(?:.+/)?tests/.+\\.ads", "reason": "test"}],
    }
    GUIDES = {"guides": [{"id": "example-core", "label": "Core example",
                          "path": "guides/example-core.html", "source": "docs/example-core.md",
                          "entry_points": ["Core"]}],
              "examples": ["examples/ada/example_core.adb"]}

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.git("init", "-q", "-b", "main")
        self.json("docs/gnatdoc/api-scope.json", self.SCOPE)
        write(self.root, "examples/ada/example_core.adb", "procedure Example_Core is null;\n")
        write(self.root, "docs/example-core.md",
              "# Core example\n\n```ada\nprocedure Example_Core is null;\n```\n")
        write(self.root, "docs/index.html", '<a href="guides/example-core.html">Core example</a>\n')
        write(self.root, "docs/gnatdoc/guides.css", "main { margin: 0; }\n")
        self.pin_guides()
        write(self.root, "docs/gnatdoc/coverage-baseline.txt", "# accepted gaps\n")
        for name in ("core", "store", "tool"):
            write(self.root, f"gpr/{name}.gpr", f"project {name} is end {name};\n")
        write(self.root, "core/core.ads", """
            package Core is
               --  Core values.

               --  Adds one to Item.
               --  @param Item Value to increase.
               function Next (Item : Integer) return Integer;
            end Core;
            """)
        write(self.root, "store/store.ads", """
            package Store is
               --  Storage contract.

               --  Opens the store.
               procedure Open;
            end Store;
            """)
        write(self.root, "tool/tool.ads", """
            package Tool is
               --  Internal tool.

               procedure Legacy (Item : Integer);

               --  Runs Count passes.
               procedure Run (Count : Natural);
            private
               Hidden : constant := 1;
            end Tool;
            """)
        write(self.root, "tool/tool.adb", "package body Tool is end Tool;\n")
        write(self.root, "tool/tests/tool_probe.ads", "package Tool_Probe is end Tool_Probe;\n")
        self.commit("base")

    def tearDown(self):
        self.tmp.cleanup()

    def git(self, *args: str) -> str:
        return subprocess.run(["git", "-C", str(self.root), "-c", "user.name=t", "-c",
                               "user.email=t@example.invalid", *args], check=True,
                              capture_output=True, text=True).stdout

    def commit(self, message: str) -> None:
        self.git("add", "-A")
        self.git("commit", "-q", "-m", message)

    def json(self, name: str, data: dict) -> None:
        write(self.root, name, json.dumps(data, indent=1) + "\n")

    def scope(self, edit) -> None:
        data = json.loads(json.dumps(self.SCOPE))
        edit(data)
        self.json("docs/gnatdoc/api-scope.json", data)

    def run_guard(self) -> guard.Report:
        return guard.run(self.root, "main")

    def pin_guides(self, edit=None, highlighting: bool = True) -> None:
        """Pin the fixture's guide inputs in an authored contract, as
        ``make docs-source-pin-adopt`` does, and configure it."""
        data = {key: None for key in guide_check.ORDER}
        data.update(schema_version=2, home={"source": "docs/index.html", "path": "index.html"},
                    stylesheet={"source": "docs/gnatdoc/guides.css",
                                "path": "guides/gnatdoc-guides.css"},
                    languages=["ada", "text"], attribution_base="https://example.test/",
                    title_suffix="T", api_label="API", ada_policy="source-text", source_links={},
                    groups=[], directory_pages=[], renderer_exceptions=[], inputs={},
                    native_sha256={}, **json.loads(json.dumps(self.GUIDES)))
        if edit:
            edit(data)
        read = lambda path: (self.root / path).read_bytes() if (self.root / path).is_file() else None
        raw = guide_check.serialize(guide_check.candidate(read, self.root / "build", data))
        (self.root / guide_check.MANIFEST).write_bytes(raw)
        flag = "true" if highlighting else "false"
        self.guide_config = (f'[guides]\nmode = "authored-markdown"\nmanifest = "{guide_check.MANIFEST}"\n'
                             f'sha256 = "{guide_check.sha256(raw)}"\n'
                             f'ada_example_highlighting = {flag}\nada_example_api_links = {flag}\n')
        write(self.root, "docs/gnatdoc/enhance.toml", self.config_text())

    def config_text(self) -> str:
        return '[sources]\ndirectories = ["core"]\n\n' + self.guide_config

    def assertFails(self, report: guard.Report, *fragments: str) -> None:
        for fragment in fragments:
            self.assertTrue(any(fragment in f for f in report.failures),
                            f"{fragment!r} not in {report.failures}")

    def test_unchanged_tree_passes(self):
        report = self.run_guard()
        self.assertEqual((report.failures, report.source_checked), ([], []))

    def test_baseline_cannot_accept_a_gap_in_a_measured_package(self):
        write(self.root, "docs/gnatdoc/coverage-baseline.txt",
              "Store | procedure Close | description\n")
        self.assertFails(self.run_guard(), "package the base already measured")

    def test_historical_gaps_are_admitted_only_with_unchanged_code(self):
        self.scope(lambda d: d["projects"][2].update(publication="measured", support="library",
                                                     limitation="z"))
        write(self.root, "docs/gnatdoc/coverage-baseline.txt",
              "Tool | procedure Legacy (Item : Integer) | description\n")
        report = self.run_guard()
        self.assertEqual(report.failures, [])
        self.assertEqual(report.admissions, ["Tool | procedure Legacy (Item : Integer) | description"])
        text = (self.root / "tool/tool.ads").read_text().replace("procedure Run", "procedure Go")
        (self.root / "tool/tool.ads").write_text(text)
        self.assertFails(self.run_guard(), "whose specification code also changes here")

    def test_new_package_cannot_enter_the_baseline(self):
        write(self.root, "store/store-extra.ads", "package Store.Extra is\n   procedure Go;\nend Store.Extra;\n")
        write(self.root, "docs/gnatdoc/coverage-baseline.txt", "Store.Extra | procedure Go | description\n")
        self.assertFails(self.run_guard(), "new in this change")

    def test_measured_package_cannot_leave_coverage_silently(self):
        self.scope(lambda d: d["projects"][1].update(publication="deferred"))
        self.assertFails(self.run_guard(), "documentation scope reduced: Store: measured -> deferred")
        self.scope(lambda d: (d["projects"][1].update(publication="deferred"),
                              d.update(scope_reductions=[{"unit": "Store", "to": "deferred",
                                                          "reason": "owner decision"}])))
        report = self.run_guard()
        self.assertEqual(report.failures, [])
        self.assertEqual(report.reductions, ["Store: measured -> deferred (reason: owner decision)"])

    def test_published_package_cannot_drop_to_measured_or_disappear(self):
        self.scope(lambda d: d["projects"][0].update(publication="measured", limitation="z"))
        self.assertFails(self.run_guard(), "Core: published -> measured")
        self.scope(lambda d: None)
        (self.root / "store/store.ads").unlink()
        self.assertFails(self.run_guard(), "Store: measured -> removed")

    def test_unused_or_incomplete_reduction_records_fail(self):
        self.scope(lambda d: d.update(scope_reductions=[{"unit": "Store", "to": "deferred",
                                                         "reason": "x"},
                                                        {"unit": "Core", "to": "measured"}]))
        self.assertFails(self.run_guard(), "does not occur", "needs unit, file, guide, guides or source_view")

    def test_a_new_exclusion_rule_cannot_hide_production_specifications(self):
        self.scope(lambda d: (d["projects"].pop(2),
                              d["excluded"].append({"pattern": "tool/.+\\.ads", "reason": "hide"})))
        report = self.run_guard()
        self.assertFails(report, "tool/tool.ads: excluded by a rule added in this change",
                         "gpr/tool.gpr is not classified")

    def test_removing_a_published_guide_is_a_reduction(self):
        write(self.root, "docs/example-other.md", "# Other\n")
        self.pin_guides(lambda d: d["guides"].append(
            {"id": "example-other", "label": "Other", "path": "guides/example-other.html",
             "source": "docs/example-other.md", "entry_points": ["Core"]}))
        self.commit("second guide")
        (self.root / "docs/example-other.md").unlink()
        self.pin_guides()
        self.assertFails(self.run_guard(), "documentation scope reduced: guide example-other: "
                                           "published -> removed")
        self.scope(lambda d: d.update(scope_reductions=[
            {"guide": "example-other", "to": "removed", "reason": "merged into example-core"}]))
        report = self.run_guard()
        self.assertEqual(report.failures, [])
        self.assertTrue(any("guides removed: example-other" in r for r in report.review))

    def test_legacy_site_map_guides_count_as_published(self):
        (self.root / guide_check.MANIFEST).unlink()
        write(self.root, "docs/gnatdoc/enhance.toml", '[sources]\ndirectories = ["core"]\n')
        self.json("docs/gnatdoc/site-map.json", {"guides": [{"id": "example-core"},
                                                            {"id": "architecture"}]})
        self.commit("legacy guides")
        (self.root / "docs/gnatdoc/site-map.json").unlink()
        self.pin_guides()
        self.assertFails(self.run_guard(), "guide architecture: published -> removed")

    def test_disabling_example_highlighting_is_a_reduction(self):
        self.pin_guides(highlighting=False)
        report = self.run_guard()
        self.assertFails(report, "guide option ada_example_highlighting: enabled -> disabled",
                         "guide option ada_example_api_links: enabled -> disabled")

    def test_stale_guide_evidence_fails_before_gnatdoc(self):
        guide = self.root / "docs/example-core.md"
        guide.write_text(guide.read_text() + "\nMore.\n")
        self.assertFails(self.run_guard(),
                         "guide evidence: authored input docs/example-core.md changed since",
                         "make docs-source-pin")
        self.pin_guides()                               # refreshed evidence passes
        report = self.run_guard()
        self.assertEqual(report.failures, [])
        self.assertTrue(any("authored guide evidence changed" in r
                            and "inputs changed: docs/example-core.md" in r for r in report.review),
                        report.review)

    def test_new_markdown_must_be_published_or_explained(self):
        write(self.root, "docs/notes.md", "# Notes\n")
        self.assertFails(self.run_guard(), "docs/notes.md is neither published")
        self.scope(lambda d: d.update(unpublished_guides={"docs/notes.md": "Internal notes."}))
        self.assertEqual(self.run_guard().failures, [])

    def test_unreadable_guide_configuration_fails(self):
        write(self.root, "docs/gnatdoc/enhance.toml", '[sources]\ndirectories = ["core"]\n')
        self.assertFails(self.run_guard(), "enhance.toml: [guides] is missing")

    def test_new_projects_and_specifications_must_be_classified(self):
        write(self.root, "gpr/extra.gpr", "project Extra is end Extra;\n")
        write(self.root, "extra/extra.ads", "--  Extra.\npackage Extra is\nend Extra;\n")
        self.assertFails(self.run_guard(), "gpr/extra.gpr is not classified",
                         "extra/extra.ads (Extra) is not classified")

    def test_new_undocumented_procedure_in_a_deferred_component_fails(self):
        self.add_to_tool("   procedure Stop;\n")
        self.assertFails(self.run_guard(), "tool/tool.ads:8: new subprogram Stop has no comment")

    def test_documented_extension_of_a_deferred_component_passes(self):
        self.add_to_tool("""
           --  Stops after Limit passes and reports Done.
           procedure Stop (Limit : Natural; Done : out Boolean);

           --  Run state.
           --  @field Count Passes completed.
           type State is record
              Count : Natural := 0;
              --  True once stopped.
              Stopped : Boolean := False;
              Late : Boolean := False;  -- set after the deadline
           end record;

           --  Mode of a run: Fast skips validation; Slow does not.
           type Mode is (Fast, Slow);
        """)
        report = self.run_guard()
        self.assertEqual(report.failures, [])
        self.assertEqual(len(report.source_checked), 3)

    def test_undocumented_parameter_component_and_literal_fail(self):
        self.add_to_tool("""
           --  Stops the tool.
           procedure Stop (Limit : Natural);

           --  Run state.
           type State is record
              Count : Natural := 0;
           end record;

           --  Mode of a run.
           type Mode is (Fast, Slow);
        """)
        self.assertFails(self.run_guard(), "parameter Limit of Stop", "component Count of State",
                         "literal Fast of Mode", "literal Slow of Mode")

    def test_new_specification_needs_a_package_description(self):
        write(self.root, "tool/tool-extra.ads", "package Tool.Extra is\nend Tool.Extra;\n")
        self.assertFails(self.run_guard(), "new package Tool.Extra needs a description")

    def test_private_implementation_changes_and_existing_debt_pass(self):
        text = (self.root / "tool/tool.ads").read_text().replace("Hidden : constant := 1;",
                                                                 "Hidden : constant := 2;")
        (self.root / "tool/tool.ads").write_text(text)
        write(self.root, "tool/tool.adb", "package body Tool is\n   X : Integer := 0;\nend Tool;\n")
        report = self.run_guard()
        self.assertEqual((report.failures, report.source_checked), ([], []))

    def test_private_part_cannot_gain_undocumented_declarations(self):
        # GNATdoc does not report these, even in a measured package.
        text = (self.root / "store/store.ads").read_text().replace(
            "   procedure Open;\n", "   procedure Open;\nprivate\n   type Handle is record\n"
            "      Count : Natural;\n   end record;\n   subtype Small is Natural range 0 .. 9;\n")
        (self.root / "store/store.ads").write_text(text)
        report = self.run_guard()
        self.assertFails(report, "new private type Handle has no comment above it",
                         "new component Count of private Handle",
                         "new private subtype Small has no comment above it")
        documented = text.replace("   type Handle is record\n",
                                  "   --  Open handle.\n   --  @field Count Users.\n   type Handle is record\n")
        documented = documented.replace("   subtype Small", "   --  Small counts.\n   subtype Small")
        (self.root / "store/store.ads").write_text(documented)
        report = self.run_guard()
        self.assertEqual(report.failures, [])
        self.assertIn("store/store.ads:9: new private type Store.Handle", report.source_checked)

    def test_changed_private_declaration_documents_added_elements_and_keeps_comments(self):
        write(self.root, "tool/tool-state.ads", """
            package Tool.State is
               --  Tool state.
               type Item is private;
            private
               --  Counters.
               --  @field Used Calls made.
               type Item is record
                  Used : Natural := 0;
               end record;
               Limit : constant := 3;
            end Tool.State;
            """)
        self.commit("state")
        text = (self.root / "tool/tool-state.ads").read_text()
        (self.root / "tool/tool-state.ads").write_text(
            text.replace("Used : Natural := 0;", "Used : Natural := 0;\n      Spare : Natural := 0;")
            .replace("Limit : constant := 3;", "Limit : constant := 4;"))
        report = self.run_guard()
        self.assertEqual(report.failures, ["tool/tool-state.ads:7: new component Spare of private Item "
                                           "is neither named in its comment nor commented itself"])
        undocumented = text.replace("   --  Counters.\n   --  @field Used Calls made.\n", "")
        self.assertNotEqual(undocumented, text)
        (self.root / "tool/tool-state.ads").write_text(undocumented)
        self.assertFails(self.run_guard(), "existing documentation removed from private Item")

    def test_test_and_example_private_parts_are_not_checked(self):
        write(self.root, "tool/tests/tool_probe.ads",
              "package Tool_Probe is\nprivate\n   type Probe is null record;\nend Tool_Probe;\n")
        report = self.run_guard()
        self.assertEqual(report.failures, [])

    def test_changed_declarations_need_comments_and_new_elements(self):
        text = (self.root / "tool/tool.ads").read_text()
        text = text.replace("procedure Legacy (Item : Integer);", "procedure Legacy (Item : Long_Integer);")
        text = text.replace("procedure Run (Count : Natural);", "procedure Run (Count : Natural; Fast : Boolean);")
        (self.root / "tool/tool.ads").write_text(text)
        report = self.run_guard()
        self.assertFails(report, "changed subprogram Legacy has no comment", "parameter Fast of Run")
        self.assertFails(report, "parameter Item of Legacy")
        self.assertFalse(any("parameter Count" in f for f in report.failures))
        self.assertTrue(any("Run changed but its comment did not" in r for r in report.review))

    def remove_comments(self, *comments: str) -> None:
        path = self.root / "tool/tool.ads"
        path.write_text("".join(line for line in path.read_text().splitlines(keepends=True)
                                if line.strip() not in comments))

    def test_removing_existing_description_and_comment_fails_without_code_change(self):
        self.remove_comments("--  Internal tool.", "--  Runs Count passes.")
        report = self.run_guard()
        self.assertFails(report, "existing package description removed",
                         "existing documentation removed from Run",
                         "existing parameter documentation removed: Run.count")

    def test_removing_existing_element_comment_fails_without_code_change(self):
        self.add_to_tool("""
           --  State for the tool.
           type State is record
              --  Completed passes.
              Count : Natural;
           end record;
           --  Stops the tool.
           --  @param Limit Maximum passes.
           procedure Stop (Limit : Natural);
        """)
        self.commit("documented elements")
        self.remove_comments("--  Completed passes.", "--  @param Limit Maximum passes.")
        self.assertFails(self.run_guard(), "existing component documentation removed: State.count",
                         "existing parameter documentation removed: Stop.limit")

    def test_new_overload_requires_its_own_parameter_documentation(self):
        self.add_to_tool("""
           --  Runs in another mode.
           procedure Run (Count : Long_Integer);
        """)
        self.assertFails(self.run_guard(), "parameter Count of Run")

    def test_documented_new_overload_passes(self):
        self.add_to_tool("""
           --  Runs in another mode.
           --  @param Count Number of passes.
           procedure Run (Count : Long_Integer);
        """)
        report = self.run_guard()
        self.assertEqual(report.failures, [])
        self.assertEqual(len(report.source_checked), 1)
        self.assertIn("new subprogram", report.source_checked[0])

    def test_historical_admission_rejects_comment_removal(self):
        self.scope(lambda d: d["projects"][2].update(publication="measured", support="library",
                                                     limitation="z"))
        self.remove_comments("--  Runs Count passes.")
        write(self.root, "docs/gnatdoc/coverage-baseline.txt",
              "Tool | procedure Run (Count : Natural) | description\n")
        self.assertFails(self.run_guard(), "historical gaps require the unchanged base specification")

    def test_same_profile_in_distinct_nested_packages_is_not_shared(self):
        self.add_to_tool("""
           --  Nested first.
           package First is
              --  Work uses Count passes.
              procedure Work (Count : Natural);
           end First;
           --  Nested second.
           package Second is
              procedure Work (Count : Natural);
           end Second;
        """)
        self.commit("nested scope baseline")
        self.remove_comments("--  Work uses Count passes.")
        self.assertFails(self.run_guard(), "existing documentation removed from Work")

    def test_policy_changes_are_listed_for_review(self):
        write(self.root, "docs/gnatdoc/docs.py", "# changed\n")
        report = self.run_guard()
        self.assertEqual(report.failures, [])
        self.assertIn("docs/gnatdoc/docs.py", report.review[0])

    def enable_source_view(self) -> None:
        """Pin core/core.ads (the published package) as schema-1 evidence."""
        digest = hashlib.sha256((self.root / "core/core.ads").read_bytes()).hexdigest()
        raw = json.dumps({"schema_version": 1, "files": {}, "sources": {"core/core.ads": digest}})
        write(self.root, "docs/gnatdoc/source-native.json", raw)
        write(self.root, "docs/gnatdoc/enhance.toml", docs.with_source_view(
            self.config_text(), 1, "docs/gnatdoc/source-native.json",
            hashlib.sha256(raw.encode()).hexdigest()))

    def test_stale_source_view_evidence_fails_before_gnatdoc(self):
        self.enable_source_view()
        self.commit("source view")
        path = self.root / "core/core.ads"
        path.write_text(path.read_text().replace("Adds one", "Adds 1"))
        self.assertFails(self.run_guard(), "source-view evidence: core/core.ads: changed since",
                         "make docs-source-pin")
        self.enable_source_view()                       # refreshed evidence passes
        report = self.run_guard()
        self.assertEqual(report.failures, [])
        self.assertTrue(any("source-view authorization evidence changed" in r
                            and "changed: core/core.ads" in r for r in report.review), report.review)

    def test_newly_authorized_files_are_listed_for_review(self):
        self.enable_source_view()
        report = self.run_guard()
        self.assertEqual(report.failures, [])
        self.assertTrue(any("disabled -> public-specifications" in r
                            and "newly authorized: core/core.ads" in r for r in report.review))

    def test_disabling_source_browsing_is_a_scope_reduction(self):
        self.enable_source_view()
        self.commit("source view")
        write(self.root, "docs/gnatdoc/enhance.toml", self.config_text())
        self.assertFails(self.run_guard(),
                         "documentation scope reduced: source browsing: public-specifications -> disabled")
        self.scope(lambda d: d.update(scope_reductions=[
            {"source_view": "public-specifications", "to": "disabled", "reason": "owner decision"}]))
        report = self.run_guard()
        self.assertEqual(report.failures, [])
        self.assertIn("source browsing: public-specifications -> disabled (reason: owner decision)",
                      report.reductions)

    def test_unavailable_base_is_reported(self):
        with self.assertRaises(guard.GuardError):
            guard.run(self.root, "no-such-revision")

    def add_to_tool(self, text: str) -> None:
        path = self.root / "tool/tool.ads"
        path.write_text(path.read_text().replace("private\n", textwrap.dedent(text) + "private\n", 1))

    def test_committed_repository_specifications_are_comparable(self):
        # Independent of uncommitted changes: HEAD compared with itself.
        if not (docs.ROOT / ".git").exists():
            self.skipTest("not a Git checkout")
        snapshot = guard.snapshot_at(docs.ROOT, "HEAD")
        self.assertEqual(snapshot.unreadable, [])
        self.assertGreater(len(snapshot.specs), 0)
        report = guard.Report("HEAD")
        for check in (guard.check_baseline, guard.check_scope, guard.check_classification,
                      guard.check_sources):
            check(snapshot, snapshot, report)
        self.assertEqual((report.failures, report.source_checked), ([], []))



class UpstreamFixtureTest(unittest.TestCase):
    """tests/upstream: the reproductions of enhancer findings U13 and U14."""
    HERE = Path(__file__).resolve().parent / "upstream"

    def test_issue_reports_show_the_fixtures(self):
        for report, sources in (("U13", {"repro.ads": "u13/base", "repro.adb": "u13/base",
                                         "repro-hidden.ads": "u13/private_generic",
                                         "repro-hidden.adb": "u13/base"}),
                                ("U14", {"repro.ads": "u14", "repro.adb": "u14"})):
            text = (docs.ROOT / f"docs/tasks/ENHANCER-{report}.md").read_text(encoding="utf-8")
            shown = dict(re.findall(r"`src/([\w.-]+)`:\n\n```ada\n(.*?)```", text, re.S))
            self.assertEqual(shown, {name: (self.HERE / folder / name).read_text(encoding="utf-8")
                                     for name, folder in sources.items()})

    def setUp(self):
        with mock.patch.object(sys, "path", [str(self.HERE), *sys.path]):
            import qualify
        self.qualify = qualify
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)

    def site(self, name: str, page: str, records=()) -> None:
        write(self.root, f"{name}/api/page.html", page)
        write(self.root, f"{name}/api/index.html", "<li>Repro</li>")
        write(self.root, f"{name}/api/gnatdoc-search-index.json",
              json.dumps({"records": [{"name": record} for record in records]}))

    def test_private_unit_states(self):
        failure = "gnatdoc-enhancer: public package inventory mismatch: ['repro.hidden']"
        steps = self.qualify.steps()
        good = {step: [0, ""] for step in steps} | {"steps": steps, "counts": dict(self.qualify.LEAST)}

        def state(change: dict) -> str:
            return self.qualify.private_state(good | change, self.root, "Repro.Hidden", self.qualify.LEAST)

        for name in ("site-plain", "site-1", "site-2"):
            self.site(name, "<h1>Repro</h1>", ["Repro", "Repro.Hiddenness"])
        self.assertEqual(state({}), "resolved")
        self.assertEqual(state({"enhance-plain": [2, failure]}), "reproduced")
        self.assertEqual(state({"enhance-plain": [2, "gnatdoc-enhancer: another error"]}), "changed")
        for step in steps[1:]:
            self.assertEqual(state({step: [2, "x"]}), "changed", step)
        # The public package must keep its body page and its links.
        for count, least in self.qualify.LEAST.items():
            self.assertEqual(state({"counts": self.qualify.LEAST | {count: least - 1}}), "changed", count)
        # A release that shows the private unit in any site does not resolve the finding.
        for name in ("site-plain", "site-1", "site-2"):
            for page, records in (("<h1>Repro.Hidden</h1>", ()), ("<h1>Repro</h1>", ["Repro.Hidden.Same"])):
                self.site(name, page, records)
                self.assertEqual(state({}), "changed")
            self.site(name, "<h1>Repro</h1>")
            source = write(self.root, f"{name}/api/source/src/repro-hidden.ads.html", "x")
            self.assertEqual(state({}), "changed")
            source.unlink()
            index = write(self.root, f"{name}/api/index.html", "<li>Repro</li><li>Repro.Hidden</li>")
            self.assertEqual(state({}), "changed")
            index.write_text("<li>Repro</li>", encoding="utf-8")
            self.assertEqual(state({}), "resolved")

    def test_corpus_keeps_every_destination(self):
        before = {("A", "A", 1), ("A", "A.F", 2), ("A", "A.F", 2, "a.adb", 3), ("A", "A.G", 4)}
        new = {("B", "B", 1), ("B", "B.F", 2), ("B", "B.F", 2, "b.adb", 3)}
        gain = {("A", "A.G", 4, "a.adb", 9)}
        compare = self.qualify.compare
        self.assertEqual(compare(before, before | new | gain, 1), ("resolved", []))
        for lost in before:      # hidden in the sums, because the library adds more
            self.assertEqual(compare(before, (before | new | gain) - {lost}, 1), ("changed", [lost]))
        self.assertEqual(compare(before, before | new, 2)[0], "changed")
        self.assertEqual(compare(before, before | {("B", "B", 1)}, 1)[0], "changed")
        self.assertEqual(compare(before, before | gain | {d for d in new if len(d) == 3}, 1)[0], "changed")

    def test_operator_states(self):
        write(self.root, "src/repro.ads", """
            package Repro is
               function "-" (Item : Pair) return Pair;
               function "-" (Left, Right : Pair) return Pair;
            end Repro;
            """)
        body = """
            package body Repro is
               function "-" (Item : Pair) return Pair is (Item);
            end Repro;
            """
        write(self.root, "src/repro.adb", body)
        write(self.root, "src/other.adb", body)

        def state(*links: tuple[str, str], inventoried=(), package="Repro") -> str:
            markup = " ".join(f'<a class="view-source" target="_top" href="source/src/{target}">View {kind}</a>'
                              for kind, target in links)
            self.site("site", f"<h1>{package}</h1><h4 id=a>&quot;-&quot;</h4>{markup}<pre class=ada-code-snippet>"
                              "<code>function &quot;-&quot; (Item : Pair) return Pair;</code></pre>")
            return self.qualify.operator_state(self.qualify.callables(self.root / "site", self.root), inventoried)

        spec, impl = ("specification", "repro.ads.html#L2"), ("body", "repro.adb.html#L2")
        self.assertEqual(state(), "reproduced")
        self.assertEqual(state(spec, impl), "resolved")
        write(self.root, "src/repro.ads", """
            package Repro is
               function "-" (Item : Pair) return Pair;
               function "-" (Left, Right : Pair) return Pair;
               --  A comment is not the declaration.
               function "-" (Item : Pair) return Pair;
            end Repro;
            """)
        write(self.root, "site/api/source/src/repro.ads.html", "x")
        self.assertEqual(state(spec, impl, package="Repro.Nested"), "resolved")
        child = write(self.root, "site/api/source/src/repro-nested.ads.html", "x")
        self.assertEqual(state(spec, impl, package="Repro.Nested"), "changed")   # it has its own files
        child.unlink()
        self.assertEqual(state(("specification", "repro.ads.html#L5"), impl), "resolved")
        for links in ([("specification", "repro.ads.html#L4"), impl],
                      [spec], [impl],                                      # one of the two
                      [("specification", "repro.ads.html#L3"), impl],      # the other overload
                      [("specification", "repro.ads.html#L3")],
                      [spec, ("body", "repro.ads.html#L2")],               # the wrong file
                      [("specification", "repro.adb.html#L2"), impl],
                      [("specification", "repro.adb.html#L2"), ("body", "repro.ads.html#L2")],
                      [spec, ("body", "other.adb.html#L2")],               # another unit
                      [spec, ("body", "missing.adb.html#L2")],
                      [spec, spec, impl],                                  # twice
                      [spec, impl, ("declaration", "repro.ads.html#L2")]):
            self.assertEqual(state(*links), "changed", links)
        self.assertEqual(state(inventoried=['Repro."-"']), "changed")      # recorded, but without a link
        self.assertEqual(self.qualify.operator_state([]), "changed")       # nothing was tested


if __name__ == "__main__":
    unittest.main()
