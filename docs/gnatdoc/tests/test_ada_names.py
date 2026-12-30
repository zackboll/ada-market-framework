# SPDX-License-Identifier: Apache-2.0
"""Tests of name resolution at a place (``ada_names.py``, MARKET-DOC-CAMPAIGN-006-R1).

Each case is a small Ada program. ``GnatTests`` compiles the same cases and
takes the pairs of declaration and body from GNAT's cross references, so the
expected lines are the compiler's and not this repository's reading of Ada.
"""
from __future__ import annotations

import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import ada_names  # noqa: E402
import ada_specs  # noqa: E402
import source_check  # noqa: E402

TYPES = {f"types_{x}": f"package Types_{x.upper()} is\n   type T is new Integer;\nend Types_{x.upper()};\n"
         for x in "abc"}
R1_R2 = ("with Types_A, Types_B;\npackage Parent is\n   package R1 renames Types_A;\n"
         "   package R2 renames Types_B;\nend Parent;\n")


def unit(name: str, lines: str, context: str = "", body: bool = False, private: bool = False) -> str:
    """A library package whose declarations start on line 3."""
    head = f"{'private ' * private}package {'body ' * body}{name} is"
    return f"{context}\n{head}\n{indented(lines)}end {name};\n"


def indented(lines: str) -> str:
    return "".join(f"   {line.strip()}\n" for line in lines.strip().split("\n"))


def null(profile: str) -> str:
    return f"procedure F ({profile}) is begin null; end F;"


class Case:
    """A child package and the packages it needs. ``bodies`` maps the line of
    each ``F`` in its specification to the line of its body; ``unknown`` lists
    the packages whose text the checker does not get; ``refused`` holds the
    lines of declarations that it must leave undecided although GNAT pairs
    them."""

    def __init__(self, spec: str, body: str, bodies: dict[int, int], parent: str = R1_R2,
                 context: str = "", body_context: str = "with Types_A, Types_B, Types_C;",
                 name: str = "Parent.Child", more: dict[str, str] | None = None,
                 unknown: tuple[str, ...] = (), refused: tuple[int, ...] = ()):
        self.name, self.bodies, self.unknown, self.refused = name, bodies, unknown, refused
        self.specs = TYPES | {"parent": parent} | (more or {})
        self.specs[name.lower()] = unit(name, spec, context)
        self.body = unit(name, body, body_context, body=True)

    def found(self) -> dict[int, list[int]]:
        """The body lines that the checker finds for each declaration of F."""
        sources = {n: ada_names.Source(t) for n, t in self.specs.items() if n not in self.unknown}
        scope = ada_names.Scope(self.name, sources, ada_names.Source(self.body))
        spec = ada_specs.scan_text(self.specs[self.name.lower()], "spec.ads")
        return {d.line: source_check.body_lines(scope, d) for d in spec.visible if d.name == "F"}

    def files(self) -> dict[str, str]:
        return {f"{n.replace('.', '-')}.ads": t for n, t in self.specs.items()} | {
            f"{self.name.lower().replace('.', '-')}.adb": self.body}


CASES = {
    # The fixture of the independent review: R1 and R2 of the body come later.
    "late package renamings": Case(
        "procedure F (X : R1.T);",
        f"{null('X : R1.T')}\n{null('X : R2.T')}\npackage R1 renames Types_C;\npackage R2 renames Types_A;",
        {3: 3}),
    "a renaming before one overload and after the other": Case(
        "procedure F (X : R1.T);",
        f"{null('X : R1.T')}\npackage R1 renames Types_C;\n{null('X : R1.T')}\n{null('X : R2.T')}",
        {3: 3}),
    "an earlier renaming counts": Case(
        "procedure F (X : R1.T);",
        f"package R1 renames Types_B;\n{null('X : R1.T')}\n{null('X : Parent.R1.T')}",
        {3: 5}),
    "a renaming of a name that is renamed later": Case(
        "procedure F (X : R1.T);",
        f"package M renames R1;\n{null('X : M.T')}\npackage R1 renames Types_C;\n"
        f"package N renames R1;\n{null('X : N.T')}",
        {3: 4}),
    # T comes from the parent's use clause until Child uses or declares another.
    "late use clause": Case(
        "procedure F (X : Types_B.T);",
        f"{null('X : R.T')}\n{null('X : T')}\npackage R renames Types_C;\nuse Types_B;",
        {3: 3}, parent="with Types_A, Types_B; use Types_A;\npackage Parent is\n"
                       "   package R renames Types_B;\nend Parent;\n"),
    "a use clause between two overloads": Case(
        "procedure F (X : Types_B.T);\nprocedure F (X : Types_A.T);",
        f"{null('X : Types_A.T')}\nuse Types_B;\n{null('X : T')}", {3: 5, 4: 3},
        context="with Types_A, Types_B;"),
    "a use clause of a renaming that changes later": Case(
        "procedure F (X : Types_A.T);",
        f"use R1;\n{null('X : T')}\npackage R1 renames Types_B;\n{null('X : R1.T')}", {3: 4}),
    "a use clause in the private part": Case(
        "procedure F (X : Types_A.T);\nprivate\nuse Types_A;", null("X : T"), {3: 3}),
    # Names of the specification have their places too.
    "a type declared after the first of two overloads": Case(
        "procedure F (X : T);\ntype T is new Integer;\nprocedure F (X : T);",
        f"{null('X : T')}\n{null('X : Types_A.T')}", {3: 4, 5: 3}, context="with Types_A; use Types_A;"),
    "a package declared after the first of two overloads": Case(
        "procedure F (X : R1.T);\npackage R1 is type T is new Integer; end R1;\nprocedure F (X : R1.T);",
        f"{null('X : R1.T')}\n{null('X : Types_A.T')}", {3: 4, 5: 3}),
    # A public child sees the private part of its parent only in its own
    # private part and body.
    "private part of an ancestor": Case(
        "procedure F (X : R1.T);", f"{null('X : R1.T')}\n{null('X : Parent.R1.T')}", {3: 4},
        name="Parent.Mid.Child", more={"parent.mid": unit(
            "Parent.Mid", "procedure Q is null;\nprivate\npackage R1 renames Types_B;", "with Types_B;")}),
    "private part of the parent of a private unit": Case(
        "procedure F (X : R1.T);", f"{null('X : R1.T')}\n{null('X : Parent.R1.T')}", {3: 3},
        name="Parent.Mid.Inner.Child", more={
            "parent.mid": unit("Parent.Mid", "procedure Q is null;\nprivate\npackage R1 renames Types_B;",
                               "with Types_B;"),
            "parent.mid.inner": unit("Parent.Mid.Inner", "procedure Q is null;", private=True)}),
    "a declaration of the nearer ancestor": Case(
        "procedure F (X : R1.T);", f"{null('X : Parent.R1.T')}\n{null('X : R1.T')}", {3: 4},
        name="Parent.Mid.Child", more={"parent.mid": unit(
            "Parent.Mid", "package R1 renames Types_B;", "with Types_B;")}),
    # Nested packages, where identical tokens can also mean another type.
    "a late renaming around a nested package": Case(
        "package Inner is\nprocedure F (X : R1.T);\nend Inner;",
        f"package body Inner is\n{null('X : Parent.R1.T')}\npackage R1 renames Types_C;\n{null('X : R1.T')}\n"
        "end Inner;", {4: 4}),
    "a renaming before a nested package": Case(
        "package Inner is\nprocedure F (X : R1.T);\nend Inner;",
        f"package R1 renames Types_B;\npackage body Inner is\n{null('X : R1.T')}\n"
        f"{null('X : Parent.R1.T')}\nend Inner;", {4: 6}),
    # Overloads that differ only in the package of one type.
    "overloads through crossed renamings": Case(
        "procedure F (X : R1.T);\nprocedure F (X : R2.T);",
        f"package Q1 renames R2;\npackage Q2 renames R1;\n{null('X : Q1.T')}\n{null('X : Q2.T')}",
        {3: 6, 4: 5}),
    "a type like the parameter": Case(
        "procedure F (T : R1.T; X : R2.T);", f"type X is (T, U);\n{null('T : R1.T; X : R2.T')}", {3: 4}),
    "an access-to-subprogram parameter": Case(
        "procedure F (X : access procedure (A, B : R1.T; C : in out R2.T));",
        f"{null('X : access procedure (A, B : Types_A.T; C : in out R2.T)')}\npackage R2 renames Types_C;\n"
        f"{null('X : access procedure (A, B : Types_A.T; C : in out R2.T)')}", {3: 3}),
    "a default expression": Case(
        "procedure F (X : R1.T := R1.T'First; Y : Integer := (if True then 1 else 2));",
        null("X : Types_A.T := Types_A.T'First; Y : Integer := (if True then 1 else 2)"), {3: 3}),
    "private part of a package in use": Case(
        "procedure F (X : Types_A.T);", f"use Types_A, Hidden;\n{null('X : T')}", {3: 4},
        body_context="with Types_A, Hidden;",
        more={"hidden": "package Hidden is\nprivate\n   type T is new Integer;\nend Hidden;\n"}),
    # Two packages in use whose texts are not at hand: either may declare T.
    "an ambiguous name is not guessed": Case(
        "procedure F (X : T);", f"{null('X : Types_A.T')}", {3: 3},
        context="with Types_A, Empty; use Types_A, Empty;",
        more={"empty": "package Empty is\nend Empty;\n"}, unknown=("types_a", "empty"), refused=(3,)),
    "an ambiguous name is resolved when the texts are at hand": Case(
        "procedure F (X : T);", f"{null('X : Types_A.T')}", {3: 3},
        context="with Types_A, Empty; use Types_A, Empty;", more={"empty": "package Empty is\nend Empty;\n"}),
    "an unclear name keeps its meaning while its use clauses apply": Case(
        "procedure F (X : T);", f"use Types_C;\n{null('X : Types_C.T')}\n{null('X : R2.T')}\n{null('X : Types_A.T')}",
        {3: 6}, context="with Types_A; use Types_A;", unknown=("types_a", "types_b", "types_c")),
    "one unknown package in use": Case(
        "procedure F (X : T);", null("X : T"), {3: 3}, context="with Types_A; use Types_A;",
        unknown=("types_a",)),
    # A subtype denotes the type, but this check does not follow it.
    "a subtype of the same type is left undecided": Case(
        "procedure F (X : R1.T);", f"subtype S is R1.T;\n{null('X : S')}", {3: 4}, refused=(3,)),
}

#: Profiles that Ada rejects at their place: no meaning may be found for them.
ILLEGAL = {
    "two packages in use declare T": Case(
        "procedure F (X : R1.T);", f"use Types_A, Types_B;\n{null('X : T')}", {}),
    "two packages in use declare T, either of which has a match": Case(
        "procedure F (X : R1.T);\nprocedure F (X : R2.T);", f"use Types_A, Types_B;\n{null('X : T')}", {}),
    "a renaming of itself": Case(
        "procedure F (X : R1.T);", f"package R1 renames R1;\n{null('X : R1.T')}", {}),
    "an operation hides the package": Case(
        "procedure F (X : R1.T);", f"function R1 return Integer is (1);\n{null('X : R1.T')}", {}),
    "a literal hides the package": Case(
        "procedure F (X : R1.T);", f"type E is (R1, R2);\n{null('X : R1.T')}", {}),
    "an object is no subtype": Case(
        "T : Integer;\nprocedure F (X : T);", null("X : T"), {}),
    "another parameter name that denotes the same package": Case(
        "procedure F (R1 : Integer);", f"package M renames R1;\n{null('M : Integer')}", {}),
    "a child unit and a declaration of one name": Case(
        "procedure F (X : R1.T);", f"package Sub renames Types_A;\n{null('X : Sub.T')}", {},
        body_context="with Types_A, Parent.Child.Sub;",
        more={"parent.child.sub": "package Parent.Child.Sub is\n   type T is new Integer;\nend Parent.Child.Sub;\n"}),
    "a use clause after the profile": Case(
        "procedure F (X : R1.T);", f"{null('X : T')}\nuse Types_A;", {}),
    "a renaming after the profile": Case(
        "procedure F (X : R1.T);", f"{null('X : M.T')}\npackage M renames R1;", {}),
    "a private with clause in the visible part": Case(
        "procedure F (X : Types_A.T);", null("X : Types_A.T"), {}, context="private with Types_A;",
        parent="package Parent is\nend Parent;\n"),
    "a private renaming of the parent in the visible part": Case(
        "procedure F (X : M.T);", null("X : M.T"), {},
        parent="with Types_A;\npackage Parent is\nprivate\n   package M renames Types_A;\nend Parent;\n"),
    "a use clause of a nested body": Case(
        "procedure F (X : R1.T);", f"procedure Q is use Types_A; begin null; end Q;\n{null('X : T')}", {}),
    "an object hides the package in use": Case(
        "procedure F (X : R1.T);", f"use Types_A;\nT : Integer := 0;\n{null('X : T')}", {}),
}


class NameTests(unittest.TestCase):
    def test_bodies_are_found_where_the_names_mean_the_same(self):
        for name, case in CASES.items():
            with self.subTest(name):
                self.assertEqual(case.found(), {line: [] if line in case.refused else [body]
                                                for line, body in case.bodies.items()})

    def test_names_that_ada_rejects_match_nothing(self):
        for name, case in ILLEGAL.items():
            with self.subTest(name):
                self.assertEqual(set(map(tuple, case.found().values())), {()})

    def test_identities_name_every_subtype_in_full(self):
        spec = unit("Parent.Child", """procedure F (X : R1.T);
            procedure F (X : R2.T);
            package Inner is
            procedure F (X : in out T; Y, Z : access constant Types_A.T := null);
            end Inner;
            function F (X : T := (others => <>); N : Integer := Max (1, 2)) return T'Class;
            procedure F;
            Mark : constant T := 1;""", "with Types_A; use Types_A;")
        scan = ada_specs.scan_text(spec, "spec.ads")

        def names(sources: dict[str, str]) -> list[str]:
            scope = ada_names.Scope("Parent.Child", {n: ada_names.Source(t) for n, t in sources.items()})
            return [source_check.identity(scope, d) for d in scan.visible if d.name in ("F", "Mark")]
        sources = TYPES | {"parent": R1_R2, "parent.child": spec}
        expected = [
            "procedure parent.child.f (x : types_a.t)", "procedure parent.child.f (x : types_b.t)",
            "procedure parent.child.inner.f (x : in out types_a.t; y, z : access constant types_a.t)",
            "function parent.child.f (x : types_a.t; n : standard.integer) return types_a.t'class",
            "procedure parent.child.f", "constant parent.child.mark"]
        self.assertEqual(names(sources), expected)
        # One package in use supplies T although its text is not at hand.
        self.assertEqual(names({n: t for n, t in sources.items() if n != "types_a"}), expected)
        # The same words after a change of what R1 renames are another profile.
        self.assertEqual(names(sources | {"parent": R1_R2.replace("R1 renames Types_A", "R1 renames Types_B")})[0],
                         expected[1])
        with self.assertRaisesRegex(ValueError, "cannot tell what t denotes"):
            names(sources | {"parent.child": spec.replace("with Types_A; use Types_A;", "with Types_A;")})

        # Not a subtype, or in use only through a package that is not resolved.
        for text in ("T : Integer;\nprocedure F (X : T);", "use Types_A; use Inner;\nprocedure F (X : T);"):
            texts = {"parent": R1_R2, "parent.child": unit("Parent.Child", text, "with Types_A;")}
            scan = ada_specs.scan_text(texts["parent.child"], "spec.ads")
            with self.subTest(text), self.assertRaisesRegex(ValueError, "cannot tell what t denotes"):
                names(texts)

    def test_a_used_name_keeps_its_meaning_only_with_its_packages(self):
        a, b, both = (ada_names.Used(("t",), frozenset(p)) for p in ({("a",)}, {("b",)}, {("a",), ("b",)}))
        self.assertTrue(ada_names._same(a, both, True))
        self.assertFalse(ada_names._same(both, a, True))
        self.assertFalse(ada_names._same(a, b, True))

    def test_unreadable_text_is_an_error(self):
        for text, message in (
                ("package P is\n   X;\nend P;", "unsupported declaration x ;"),
                ("package P is\n   package M renames A (1);\nend P;", "unsupported name"),
                ("separate (P)\npackage body Q is\nend Q;", "unsupported context item separate"),
                ("package P is\n   procedure F;\nend Q;", "end q closes p")):
            with self.subTest(text), self.assertRaisesRegex(ValueError, message):
                ada_names.Source(text)
        child = ada_names.Source("package P.Q is\nend P.Q;")
        with self.assertRaisesRegex(ValueError, "the specification of p is not at hand"):
            ada_names.Scope("P.Q", {"p.q": child})
        with self.assertRaisesRegex(ValueError, "the specification of p.r is not at hand"):
            ada_names.Scope("P.R", {"p.q": child})


def compiler_bodies(directory: Path, case: Case) -> dict[int, set[int]] | None:
    """GNAT's body lines for each ``F`` of the specification, from the cross
    references of the body's ``.ali`` file; None if GNAT rejects the case."""
    for name, text in case.files().items():
        (directory / name).write_text(text)
    body = next(n for n in case.files() if n.endswith(".adb"))
    done = subprocess.run(["gcc", "-c", "-gnat2022", "-gnatc", body], cwd=directory, capture_output=True,
                          text=True, stdin=subprocess.DEVNULL, timeout=60)
    if done.returncode:
        if ".ad" not in done.stderr:
            raise AssertionError(done.stderr)
        return None
    lines = (directory / body).with_suffix(".ali").read_text().splitlines()
    files = [line.split()[1] for line in lines if line.startswith("D ")]
    spec, section, found, last = body[:-1] + "s", "", {}, None
    for line in lines:
        if line.startswith("X "):
            section = line.split()[2]
        elif section == spec and line.startswith("."):
            if last is not None:
                found[last] += line[1:]
        elif section == spec and (match := re.match(r"(\d+)U\d+[* ]F(\s.*)?$", line)):
            last = int(match[1])
            found[last] = match[2] or ""
        else:
            last = None
    result = {}
    for line, references in found.items():
        file, result[line] = spec, set()
        for number, at, kind in re.findall(r"(?:(\d+)\|)?(\d+)([a-z>=])", references):
            file = files[int(number) - 1] if number else file
            if kind == "b" and file == body:
                result[line].add(int(at))
    return result


@unittest.skipUnless(shutil.which("gnatmake") and shutil.which("gcc"), "GNAT is not installed")
class GnatTests(unittest.TestCase):
    """GNAT accepts the cases and pairs the same declarations and bodies."""

    def test_gnat_pairs_the_same_bodies(self):
        for name, case in CASES.items():
            with self.subTest(name), tempfile.TemporaryDirectory() as tmp:
                self.assertEqual(compiler_bodies(Path(tmp), case),
                                 {line: {body} for line, body in case.bodies.items()})

    def test_gnat_rejects_the_illegal_cases(self):
        for name, case in ILLEGAL.items():
            with self.subTest(name), tempfile.TemporaryDirectory() as tmp:
                self.assertIsNone(compiler_bodies(Path(tmp), case))


if __name__ == "__main__":
    unittest.main()
