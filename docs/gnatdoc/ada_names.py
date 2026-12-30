# SPDX-License-Identifier: Apache-2.0
"""What the names in a subprogram profile denote at the place where it stands.

``source_check.py`` confirms that a "View body" link opens the body of the
declaration it stands beside. The two profiles may name one type differently
(``Lib.Money.Amount``, ``Money.Amount``, ``Amount``), and one spelling may mean
different types at different places, so names are compared by what they denote.

Ada makes a declaration, a renaming or a use clause visible only from its own
place on (RM 8.2, 8.4). ``Source`` therefore keeps every declared name of a
library package and of the packages nested in it with its position, and
``Scope`` resolves a name at one position: first the enclosing packages, inner
to outer, then the library units that context clauses name and package
Standard, and only then the packages that a use clause in effect there names.
Private parts and ``private with`` clauses count only where Ada lets them.

This is not a compiler. It assumes that the sources compile, which the
functional builds check, and leaves a name unresolved when it cannot decide:
if the innermost declaration is not a type or a package, if two packages in
use declare the name, or if the name could come from more than one package
whose text is not at hand. An unresolved name never matches. Text that it
cannot read raises ``ValueError``.
"""
from __future__ import annotations

import re
from dataclasses import dataclass, field

import ada_specs

Path = tuple[str, ...]           # a lower-case expanded name

#: What follows ``is`` when a subprogram or package has no nested region here.
_NO_REGION = ("new", "separate", "abstract", "null", "(", "[", "<>")


def nesting(words: list[str]) -> list[tuple[str | None, ...]]:
    """The constructs that are open around each token of a library unit,
    outermost first: a package by its name, anything else as None.

    Context clauses and the unit's own header have none, and the unit's
    declarations have one; a nested unit, record, block or statement adds one.
    Every ``end`` must close the construct it names; anything else raises
    ``ValueError``, so no conclusion rests on a misread file."""
    around: list[tuple[str | None, ...]] = []
    stack: list[list] = []           # [kind, name, whether its ``begin`` was seen, package name]
    header: list | None = None       # a unit header whose ``is`` or ``;`` is pending
    parens = skip = 0
    for i, word in enumerate(words):
        around.append(tuple(entry[3] for entry in stack))
        before = words[i - 1] if i else ";"
        after = words[i + 1] if i + 1 < len(words) else ""
        if skip:
            skip -= 1
        elif word in ("(", "["):
            parens += 1
        elif word in (")", "]"):
            parens -= 1
            if parens < 0:
                raise ValueError(f"unmatched {word}")
        elif parens:
            continue
        elif word == "end":
            if not stack:
                raise ValueError("an end closes nothing")
            kind, name, *_ = stack.pop()
            if after in ("if", "case", "loop", "record", "select"):
                if kind != after:
                    raise ValueError(f"end {after} closes a {kind}")
                skip = 1
            elif after in ("return", "do"):
                if kind != "do":
                    raise ValueError(f"end {after} closes a {kind}")
                skip = 1
            else:
                if kind not in ("unit", "block", "do"):
                    raise ValueError(f"end {after} closes a {kind}")
                closing = ""
                while i + 1 + skip < len(words) and words[i + 1 + skip] != ";":
                    closing += words[i + 1 + skip]
                    skip += 1
                if name and closing and closing != name:
                    raise ValueError(f"end {closing} closes {name}")
        elif header is not None:
            if word in (";", "renames"):
                header = None
            elif word == "is":
                if after not in _NO_REGION or (header[0] == "task" and after == "new"):
                    stack.append(["unit", header[1], False, header[1] if header[0] == "package" else None])
                header = None
        elif word in ("package", "procedure", "function", "task", "protected", "entry"):
            if before in ("access", "with", "use") or after in ("interface", "procedure", "function") \
                    or (before == "protected" and word in ("procedure", "function")):
                continue
            j = i + 1 + (after in ("body", "type"))
            name = ""
            while j < len(words) and (re.fullmatch(r"\w+", words[j]) or words[j] == "."
                                      or words[j].startswith('"')) \
                    and words[j] not in ("is", "renames", "return", "with", "when"):
                name += words[j]
                j += 1
            header = ["task" if word in ("task", "protected") else word, name]
        elif word in ("if", "case", "loop", "select"):
            stack.append([word, "", False, None])
        elif word == "record" and before != "null":
            stack.append(["record", "", False, None])
        elif word == "do":
            stack.append(["do", "", False, None])
        elif word == "declare":
            stack.append(["block", "", False, None])
        elif word == "begin":
            if stack and stack[-1][0] in ("unit", "block") and not stack[-1][2]:
                stack[-1][2] = True
            else:
                stack.append(["block", "", True, None])
    if stack or parens or header:
        raise ValueError("the unit does not end")
    return around


@dataclass(frozen=True)
class Declared:
    """One declared name, which counts from the token position ``start`` on."""
    name: str
    kind: str                    # type, package, renaming, other
    start: int
    private: bool = False
    target: Path = ()            # what a package renaming names


@dataclass(frozen=True)
class Use:
    """A use clause, in effect from ``end`` on."""
    package: Path
    start: int
    end: int
    private: bool = False


@dataclass
class Region:
    """The declarative items directly in one package specification or body."""
    path: Path                   # nested package path; () for the library package
    body: bool
    names: list[Declared] = field(default_factory=list)
    uses: list[Use] = field(default_factory=list)


class Source:
    """The declared names of one library package specification or body."""

    def __init__(self, text: str):
        self.tokens = ada_specs.code_tokens(text)
        self.words = [t.low for t in self.tokens]
        self.around = nesting(self.words)
        self.withs: list[tuple[Path, bool]] = []       # (library unit, private with)
        self.uses: list[Path] = []                     # use clauses of the context clause
        self.private_unit = False
        self.regions: list[Region] = []
        self.private_from = len(self.words)
        self._context()
        self._regions()

    def nested(self, index: int) -> Path | None:
        """The nested packages around a token, or None if it is not directly
        in the library package or in a package nested in it."""
        around = self.around[index]
        return around[1:] if around and None not in around else None

    def _context(self) -> None:
        start = 0
        for i, (word, around) in enumerate(zip(self.words, self.around)):
            if around or word in ("generic", "package"):
                before = self.words[start:i]
                if before not in ([], ["private"]):
                    raise ValueError(f"unsupported context item {' '.join(before[:3])}")
                self.private_unit = bool(before)
                return
            if word != ";":
                continue
            item, start = self.words[start:i], i + 1
            private = item[0] == "private"
            while item[0] in ("limited", "private"):
                item = item[1:]
            if item[0] == "with":
                self.withs += [(name, private) for name in _names(item[1:])]
            elif item[0] == "use" and item[1] not in ("type", "all"):
                self.uses += _names(item[1:])
            elif item[0] not in ("use", "pragma"):
                raise ValueError(f"unsupported context item {' '.join(item[:3])}")

    def _regions(self) -> None:
        positions: dict[int, list[int]] = {}           # region number -> its token positions
        open_: list[int] = []
        for i, around in enumerate(self.around):
            if not around or None in around:
                continue
            opened = self.words[i - 1] == "is" and len(self.around[i - 1]) == len(around) - 1
            del open_[len(around) - opened:]
            if opened:
                head = i - 1
                while self.words[head] != "package" or self.around[head] != around[:-1]:
                    head -= 1
                open_.append(len(self.regions))
                self.regions.append(Region(around[1:], self.words[head + 1] == "body"))
            positions.setdefault(open_[-1], []).append(i)
        for number, region in enumerate(self.regions):
            self._read(region, positions[number])

    def _read(self, region: Region, positions: list[int]) -> None:
        item: list[int] = []
        parens = 0
        private = generic = False
        for i in positions:
            word = self.words[i]
            if not item:
                if word in ("begin", "end"):           # no declarations follow
                    return
                if word == "private":
                    private = True
                    if not region.path and not region.body:
                        self.private_from = i
                    continue
                if word == "generic":
                    generic = True
                    continue
            item.append(i)
            parens += (word in ("(", "[")) - (word in (")", "]"))
            if word == ";" and not parens:
                if not generic:
                    self._item(region, item, private)
                elif self.words[item[0]] in ("package", "procedure", "function"):
                    region.names.append(Declared(self.words[item[1]], "other", item[0], private))
                    generic = False
                item = []

    def _item(self, region: Region, item: list[int], private: bool) -> None:
        words = [self.words[i] for i in item]
        start, end = item[0], item[-1]

        def add(name: str, kind: str, first: int = start, target: Path = ()) -> None:
            region.names.append(Declared(name, kind, first, private, target))
        while words[0] in ("not", "overriding"):
            del words[0], item[0]
        head = words[0]
        if head in ("pragma", "for"):
            return
        if head == "use":
            if words[1] not in ("type", "all"):
                region.uses += [Use(name, start, end, private) for name in _names(words[1:-1])]
        elif head == "package":
            if words[1] == "body":
                return
            if words[2] == "renames":
                stop = words.index("with") if "with" in words else -1
                add(words[1], "renaming", target=_names(words[3:stop])[0])
            else:
                add(words[1], "package")
        elif head in ("type", "subtype"):
            add(words[1], "type")
            if words[2:4] == ["is", "("]:
                for literal in words[4:words.index(")")]:
                    if literal != ",":
                        add(literal, "other", end)
        elif head in ("procedure", "function"):
            # An operation hides nothing inside its own profile (RM 8.2).
            add(words[1], "other", item[2 + len(_profile_words(words[2:]))])
        elif head in ("task", "protected"):
            if words[1] != "body":
                add(words[1 + (words[1] == "type")], "type" if words[1] == "type" else "other")
        elif re.fullmatch(r"[a-z]\w*", head) and head not in ada_specs.RESERVED and ":" in words:
            for name in words[:words.index(":")]:
                if name != ",":
                    add(name, "other")
        else:
            raise ValueError(f"unsupported declaration {' '.join(words[:4])}")


def _names(words: list[str]) -> list[Path]:
    """The comma-separated expanded names that ``words`` spell."""
    names = [tuple(name.split(".")) for name in "".join(words).split(",")]
    if not all(re.fullmatch(r"\w+", part) for name in names for part in name):
        raise ValueError(f"unsupported name {' '.join(words)}")
    return names


def _profile_words(words: list[str]) -> list[str]:
    """``words`` up to what ends the profile at their start."""
    depth = 0
    for i, word in enumerate(words):
        depth += (word == "(") - (word == ")")
        if depth == 0 and word in (";", "is", "renames", "with"):
            return words[:i]
    raise ValueError("a profile does not end")


@dataclass(frozen=True)
class Entity:
    """A declared entity by its full name, through any package renaming. The
    kind is ``type``, ``package`` or ``other``, or ``unknown`` for a name in a
    package whose text is not at hand."""
    path: Path
    kind: str


@dataclass(frozen=True)
class Used:
    """A name that nothing at hand declares, so that a use clause must supply
    it: exactly one of ``packages``, none of whose texts is at hand."""
    name: Path
    packages: frozenset[Path]


PACKAGE = ("package", "unknown")
TYPE = ("type", "unknown")

#: The types of package Standard, GNAT's own included. They are directly
#: visible, so no use clause gives these names another meaning.
STANDARD = frozenset("""boolean integer natural positive float character string duration
    wide_character wide_wide_character wide_string wide_wide_string short_short_integer
    short_integer long_integer long_long_integer long_long_long_integer short_float
    long_float long_long_float""".split())

NOT_NAMES = ada_specs.RESERVED | {"all"}

#: One region as seen from a place: its source, the position after which its
#: declarations do not count (None: all count), and whether private ones do.
View = tuple[Source, Region, "int | None", bool]


class Scope:
    """Resolves the names of one library package, in its specification and
    its body.

    ``sources`` maps lower-case package names to library specifications. It
    must hold the package and its ancestors. The declarations of the others
    are known too; those of any package outside it are not."""

    def __init__(self, package: str, sources: dict[str, Source], body: Source | None = None):
        self.sources = {tuple(name.split(".")): source for name, source in sources.items()}
        self.unit = tuple(package.lower().split("."))
        self.spec, self.body = self._source(self.unit), body
        self.owner = {id(source): name for name, source in self.sources.items()}
        if body is not None:
            self.owner[id(body)] = self.unit
        self._ancestors(self.spec, 0)
        self._clauses: dict[tuple[int, int, Path], Path | None] = {}

    def _source(self, name: Path) -> Source:
        if name not in self.sources:
            raise ValueError(f"the specification of {'.'.join(name)} is not at hand")
        return self.sources[name]

    # -- what is visible at a place ------------------------------------------
    def _inner(self, source: Source, index: int) -> bool:
        """Whether a place is in the private part or the body of its unit."""
        return source is self.body or index > source.private_from

    def _ancestors(self, source: Source, index: int) -> list[tuple[Path, bool]]:
        """The ancestors of the unit, nearest first, and whether the place
        sees their private parts: from the unit's own private part or body, or
        if a private unit lies between them."""
        unit, sees, result = self.owner[id(source)], self._inner(source, index), []
        for n in range(len(unit) - 1, 0, -1):
            sees = sees or self._source(unit[:n + 1]).private_unit
            self._source(unit[:n])
            result.append((unit[:n], sees))
        return result

    def _units(self, source: Source, index: int) -> set[Path]:
        """The library units that the context clauses in effect name, with
        their ancestors, and the unit itself."""
        unit = self.owner[id(source)]
        contexts = [(self.sources[unit], self._inner(source, index))] + [
            (self.sources[name], sees) for name, sees in self._ancestors(source, index)]
        if source is self.body:
            contexts.append((source, True))
        named = {unit} | {name for context, sees in contexts for name, private in context.withs
                          if sees or not private}
        return {name[:n] for name in named for n in range(1, len(name) + 1)}

    def _enclosing(self, source: Source, index: int) -> dict[Path, list[View]]:
        """The packages around the place, innermost first."""
        unit, nested = self.owner[id(source)], source.nested(index)
        if nested is None:
            raise ValueError("a name inside a subprogram is not resolved")
        result = {}
        for n in range(len(nested), -1, -1):
            views = [(source, r, index, True) for r in source.regions if r.path == nested[:n]]
            if source is self.body:
                views += [(self.spec, r, None, True) for r in self.spec.regions if r.path == nested[:n]]
            result[unit + nested[:n]] = views
        for name, sees in self._ancestors(source, index):
            above = self.sources[name]
            result[name] = [(above, r, None, sees) for r in above.regions if not r.path]
        return result

    def _outside(self, package: Path) -> list[View] | None:
        """The visible part of a package that is not around the place; None if
        its text is not at hand (or it is an instance)."""
        for n in range(len(package), 0, -1):
            source = self.sources.get(package[:n])
            if source is not None:
                texts = [source] + ([self.body] if self.body and package[:n] == self.unit else [])
                return [(text, r, None, False) for text in texts for r in text.regions
                        if not r.body and r.path == package[n:]] or None
        return None

    def _used(self, source: Source, index: int, hops: int) -> set[Path | None]:
        """The packages that the use clauses in effect name; None stands for
        any that is not resolved."""
        unit = self.owner[id(source)]
        contexts = [self.sources[unit[:n]] for n in range(1, len(unit) + 1)]
        if source is self.body:
            contexts.append(source)
        found: set[Path | None] = {name for context in contexts for name in context.uses}
        for views in self._enclosing(source, index).values():
            for text, region, limit, private in views:
                for use in region.uses:
                    if (private or not use.private) and (limit is None or use.end <= limit):
                        key = (id(text), use.start, use.package)
                        if key not in self._clauses:
                            target = self.resolve(use.package, text, use.start, hops + 1)
                            self._clauses[key] = target.path if isinstance(target, Entity) \
                                and target.kind in PACKAGE else None
                        found.add(self._clauses[key])
        return found

    # -- what a name denotes ---------------------------------------------------
    def _declared(self, package: Path, name: str, views: list[View], units: set[Path], hops: int
                  ) -> list[Entity | None]:
        """What ``name`` denotes as a declaration or a child unit of
        ``package``: nothing, one entity, or [None] if undecided."""
        found: list[tuple[Source, Declared]] = []
        for source, region, limit, private in views:
            found += [(source, d) for d in region.names if d.name == name
                      and (private or not d.private) and (limit is None or d.start <= limit)]
        path = (*package, name)
        if not found:
            return [Entity(path, "package")] if path in units else []
        kinds = {d.kind for _, d in found}
        if path in units or len(kinds) > 1:
            return [None]
        kind = kinds.pop()
        if kind in ("type", "other"):                  # partial views, overloads
            return [Entity(path, kind)]
        if len(found) > 1:
            return [None]
        source, declared = found[0]
        if kind == "package":
            return [Entity(path, "package")]
        target = self.resolve(declared.target, source, declared.start, hops + 1)
        return [target if isinstance(target, Entity) and target.kind in PACKAGE else None]

    def _select(self, found: Entity | None, rest: Path, around: dict[Path, list[View]],
                units: set[Path], hops: int) -> Entity | None:
        """What ``found`` followed by the names ``rest`` denotes."""
        for part in rest:
            if found is None:
                return None
            path = (*found.path, part)
            if found.kind not in PACKAGE:
                found = Entity(path, "other")          # a component, not a type
                continue
            views = around.get(found.path) or self._outside(found.path)
            if views is None:
                found = Entity(path, "package" if path in units else "unknown")
            else:
                hits = self._declared(found.path, part, views, units, hops)
                found = hits[0] if hits else None
        return found

    def resolve(self, name: Path, source: Source, index: int, hops: int = 0) -> Entity | Used | None:
        """What an expanded name denotes at a place; None if undecided."""
        if hops > 20:                                  # a renaming of itself, for example
            return None
        units, around = self._units(source, index), self._enclosing(source, index)
        first, rest = name[0], name[1:]
        for package, views in around.items():
            hits = self._declared(package, first, views, units, hops)
            if hits:
                return self._select(hits[0], rest, around, units, hops)
        if (first,) in units:
            return self._select(Entity((first,), "package"), rest, around, units, hops)
        if first == "standard" and len(rest) == 1 and rest[0] in STANDARD:
            return Entity(name, "type")
        if first in STANDARD:
            return Entity(("standard", first), "type") if not rest else None
        packages = self._used(source, index, hops) - around.keys()
        if None in packages:
            return None
        known: set[Entity | None] = set()
        unknown = set()
        for package in packages:
            views = self._outside(package)
            hits = self._declared(package, first, views or [], units, hops)
            known.update(hits)
            if views is None and not hits:
                unknown.add(package)
        if len(known) == 1:
            return self._select(known.pop(), rest, around, units, hops)
        return Used(name, frozenset(unknown)) if unknown and not known else None

    # -- profiles --------------------------------------------------------------
    def profile(self, source: Source, index: int) -> list[tuple[str, str, Entity | Used | None]]:
        """The profile of the subprogram whose defining name is at ``index``:
        ``(role, text, meaning)`` per name or symbol. The roles are ``type``
        for a subtype name, ``value`` for a name in a default expression and
        ``token`` for the rest, which has no meaning of its own."""
        words = _profile_words(source.words[index + 1:])
        items: list[tuple[str, str, Entity | Used | None]] = []
        state = ["type"]                               # per open parenthesis
        i = 0
        while i < len(words):
            word, before = words[i], words[i - 1] if i else ""
            if word == "(":
                formal = state[-1] == "type" and (not i or before in ("procedure", "function"))
                state.append("name" if formal else "value" if state[-1] == "value" else "")
            elif word == ")":
                state.pop()
            elif word == ":" and state[-1] == "name":
                state[-1] = "type"
            elif word == ":=" and state[-1] == "type":
                state[-1] = "value"
            elif word == ";":
                state[-1] = "name"
            if "" in state or not state:
                raise ValueError("unsupported profile " + " ".join(words[:i + 1]))
            if not re.match(r"[a-z]", word) or word in NOT_NAMES or before == "'" \
                    or state[-1] == "name" or words[i + 1:i + 2] == ["=>"]:
                items.append(("token", word, None))
                i += 1
                continue
            name = [word]
            while words[i + 1:i + 2] == ["."] and re.match(r"[a-z]\w*$", words[i + 2]) \
                    and words[i + 2] not in NOT_NAMES:
                i += 2
                name.append(words[i])
            i += 1
            items.append((state[-1], ".".join(name), self.resolve(tuple(name), source, index)))
        return items

    def same_profile(self, declared: int, found: int) -> bool:
        """Whether the subprogram whose name is at ``found`` in the body has
        the profile of the one at ``declared`` in the specification: the same
        parameter names and modes, and names that denote the same subtypes. In
        a default expression, which never tells two overloads apart, equal
        spelling is enough."""
        left, right = self.profile(self.spec, declared), self.profile(self.body, found)
        return len(left) == len(right) and all(
            a[0] == b[0] and (a[0] != "type" and a[1] == b[1]
                              or a[0] != "token" and _same(a[2], b[2], a[0] == "type"))
            for a, b in zip(left, right))

    def text(self, index: int) -> str:
        """The profile at ``index`` of the specification with every subtype by
        its full name and without default expressions. Raises ValueError if a
        subtype is not resolved."""
        words: list[str] = []
        default = 0
        for role, word, meaning in self.profile(self.spec, index):
            if default:                                # skip to the end of the expression
                default += (word == "(") - (word == ")")
                if default and not (default == 1 and word == ";"):
                    continue
                default = 0
            elif word == ":=":
                default = 1
                continue
            if role == "type":
                if isinstance(meaning, Used) and len(meaning.packages) == 1:
                    meaning = Entity((*next(iter(meaning.packages)), *meaning.name), "unknown")
                if not isinstance(meaning, Entity) or meaning.kind not in TYPE:
                    raise ValueError(f"cannot tell what {word} denotes")
                word = ".".join(meaning.path)
            words.append(word)
        text = " ".join(words)
        for old, new in (("( ", "("), (" )", ")"), (" ;", ";"), (" ,", ","), (" ' ", "'")):
            text = text.replace(old, new)
        return text


def _same(declared: Entity | Used | None, found: Entity | Used | None, subtype: bool) -> bool:
    """Whether a name of the specification and one of the body denote one
    entity. The use clauses of the specification still apply in the body, so
    a name that they must supply keeps its meaning while they do."""
    if declared is None or found is None:
        return False
    if isinstance(declared, Used) and isinstance(found, Used):
        return declared.name == found.name and declared.packages <= found.packages
    if isinstance(declared, Used) or isinstance(found, Used):
        used, entity = (declared, found) if isinstance(declared, Used) else (found, declared)
        return entity.kind == "unknown" and {(*p, *used.name) for p in used.packages} == {entity.path}
    return declared.path == found.path and (not subtype or {declared.kind, found.kind} <= set(TYPE))
