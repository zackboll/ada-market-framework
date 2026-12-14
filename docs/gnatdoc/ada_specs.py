# SPDX-License-Identifier: Apache-2.0
"""Conservative lexical inventory of Ada library unit specifications.

This is not an Ada compiler front end. It recognizes the declaration shapes
used by this repository's specifications well enough to inventory library
units, classify visible and private declarations, and locate the comments
that GNATdoc's leading style could attach. Unrecognized declarations are
reported as ``unclassified`` instead of being guessed. GNATdoc remains the
authority for what is rendered and documented; see ``coverage.py``.
"""
from __future__ import annotations

import re
from collections import Counter
from dataclasses import dataclass, field
from pathlib import Path

TOKEN = re.compile(
    r"(?P<comment>--[^\n]*)"
    r"|(?P<string>\"(?:[^\"\n]|\"\")*\")"
    r"|(?P<ident>[A-Za-z][A-Za-z0-9_]*)"
    r"|(?P<number>[0-9][0-9_]*(?:\#[0-9A-Fa-f_.]+\#)?(?:\.[0-9][0-9_]*)?(?:[Ee][+-]?[0-9_]+)?)"
    r"|(?P<symbol>=>|:=|\.\.|<>|\*\*|/=|<=|>=|[&'()*+,\-./:;<=>|\[\]@])"
    r"|(?P<space>\s+)")

SPDX = re.compile(r"^\s*SPDX-License-Identifier:", re.I)

#: Ada 2022 reserved words. A tick after one of them starts a character
#: literal (``Ch in '!' .. '~'``, ``when '"' =>``), not an attribute. ``all``
#: is left out because ``X.all'Access`` is an attribute of a dereference.
RESERVED = frozenset("""
    abort abs abstract accept access aliased and array at begin body case
    constant declare delay delta digits do else elsif end entry exception exit
    for function generic goto if in interface is limited loop mod new not null
    of or others out overriding package parallel pragma private procedure
    protected raise range record rem renames requeue return reverse select
    separate some subtype synchronized tagged task terminate then type until
    use when while with xor""".split())


class SpecError(ValueError):
    """The specification uses a shape this scanner does not support."""


@dataclass(frozen=True)
class Token:
    kind: str
    text: str
    line: int

    @property
    def low(self) -> str:
        return self.text.lower() if self.kind == "ident" else self.text


@dataclass
class Declaration:
    """One declared entity (multi-name declarations yield one per name)."""
    category: str            # type, subtype, constant, exception, object,
                             # subprogram, instantiation, renaming, package,
                             # generic, unclassified
    name: str
    line: int                # line of the defining name
    column: int
    visible: bool
    kind: str = ""           # e.g. enumeration, record, function, abstract
    parameters: list[str] = field(default_factory=list)
    returns: bool = False
    components: list[str] = field(default_factory=list)
    discriminants: list[str] = field(default_factory=list)
    literals: list[str] = field(default_factory=list)
    modifiers: list[str] = field(default_factory=list)
    leading_comment: str = ""
    trailing_comment: str = ""
    #: Code tokens of the declaration (identifiers in lower case; comments and
    #: layout ignored). For a nested package, only its header up to ``is``.
    code: tuple[str, ...] = ()
    #: Enclosing lexical package path, distinguishing nested declarations.
    scope: tuple[str, ...] = ()
    #: Lower-case parameter, discriminant, component or literal name -> whether
    #: a comment of its own is attached (on the line above it or beside it).
    element_comments: dict[str, bool] = field(default_factory=dict)


@dataclass
class Unit:
    path: str
    name: str
    kind: str                # package, generic package, instantiation,
                             # renaming, procedure, function
    private_unit: bool
    private_line: int | None = None
    declarations: list[Declaration] = field(default_factory=list)
    withs: list[str] = field(default_factory=list)
    description_after_is: str = ""
    description_before: str = ""
    license_header: bool = False
    generic_formals: list[str] = field(default_factory=list)

    @property
    def visible(self) -> list[Declaration]:
        return [d for d in self.declarations if d.visible]


def _lex(text: str):
    tokens: list[Token] = []
    comments: dict[int, str] = {}
    code_lines: set[int] = set()
    columns: dict[int, int] = {}
    pos = 0
    line = 1
    line_start = 0
    while pos < len(text):
        if text[pos] == "'" and pos + 2 < len(text) and text[pos + 2] == "'":
            previous = tokens[-1] if tokens else None
            # A tick after a name or ')' starts an attribute, not a literal.
            name = previous is not None and (
                previous.kind == "string"
                or (previous.kind == "ident" and previous.low not in RESERVED))
            if previous is None or not (name or previous.text == ")"):
                tokens.append(Token("char", text[pos:pos + 3], line))
                columns[len(tokens) - 1] = pos - line_start + 1
                code_lines.add(line)
                pos += 3
                continue
        match = TOKEN.match(text, pos)
        if match is None:
            raise SpecError(f"unsupported character at line {line}: {text[pos]!r}")
        kind = match.lastgroup
        value = match[0]
        if kind == "comment":
            comments[line] = value[2:].strip()
        elif kind != "space":
            tokens.append(Token(kind, value, line))
            columns[len(tokens) - 1] = pos - line_start + 1
            code_lines.add(line)
        for offset, char in enumerate(value):
            if char == "\n":
                line += 1
                line_start = pos + offset + 1
        pos = match.end()
    return tokens, comments, code_lines, columns


def code_tokens(text: str) -> list[Token]:
    """Ada lexical tokens of ``text`` without comments and whitespace.

    String literals (including doubled quotes) and character literals are
    single tokens, so ``--`` inside them is code, not a comment. Comparing
    the ``(kind, text)`` pairs of two versions shows whether anything other
    than comments and layout changed. Identifier case counts as a change.
    """
    return _lex(text)[0]


class _Parser:
    def __init__(self, path: str, text: str):
        self.path = path
        self.tokens, self.comments, self.code_lines, self.columns = _lex(text)
        self.lines = text.split("\n")
        self.at = 0
        self.scope: list[str] = []

    # -- token helpers -------------------------------------------------
    def peek(self, offset: int = 0) -> Token | None:
        index = self.at + offset
        return self.tokens[index] if index < len(self.tokens) else None

    def low(self, offset: int = 0) -> str:
        token = self.peek(offset)
        return token.low if token else ""

    def next(self) -> Token:
        token = self.peek()
        if token is None:
            raise SpecError(f"{self.path}: unexpected end of file")
        self.at += 1
        return token

    def expect(self, text: str) -> Token:
        token = self.next()
        if token.low != text:
            raise SpecError(f"{self.path}:{token.line}: expected {text!r}, found {token.text!r}")
        return token

    def column(self, token_index: int) -> int:
        return self.columns[token_index]

    def name(self) -> str:
        parts = [self.next().text]
        while self.low() == "." and self.peek(1) and self.peek(1).kind == "ident":
            self.next()
            parts.append(self.next().text)
        return ".".join(parts)

    def skip_statement(self) -> Token:
        """Consume to the semicolon that ends the statement at depth zero."""
        depth = 0
        records = 0
        while True:
            token = self.next()
            if token.text in ("(", "["):
                depth += 1
            elif token.text in (")", "]"):
                depth -= 1
                if depth < 0:
                    raise SpecError(f"{self.path}:{token.line}: unbalanced parentheses")
            elif depth == 0 and token.low == "record":
                previous = self.tokens[self.at - 2].low
                if previous == "end":
                    records -= 1
                elif previous != "null":
                    records += 1
            elif depth == 0 and records == 0 and token.text == ";":
                return token

    # -- comments ------------------------------------------------------
    def comment_block_above(self, line: int) -> str:
        """Comment-only lines immediately above ``line``, without a gap."""
        block = []
        current = line - 1
        while current >= 1 and current in self.comments and current not in self.code_lines:
            block.append(self.comments[current])
            current -= 1
        return " ".join(reversed(block)).strip()

    def comment_block_below(self, line: int) -> str:
        block = []
        current = line + 1
        while current in self.comments and current not in self.code_lines:
            block.append(self.comments[current])
            current += 1
        return " ".join(block).strip()

    def trailing_comment(self, line: int) -> str:
        return self.comments.get(line, "") if line in self.code_lines else ""

    # -- units ---------------------------------------------------------
    def unit(self) -> Unit:
        withs: list[str] = []
        while True:
            word = self.low()
            if word == "private" and self.low(1) == "with":
                self.next()
                continue
            if word == "limited" and self.low(1) in ("with", "private"):
                self.next()
                continue
            if word == "with":
                self.next()
                while True:
                    withs.append(self.name())
                    if self.next().text == ";":
                        break
                continue
            if word in ("use", "pragma"):
                self.skip_statement()
                continue
            break
        private_unit = False
        if self.low() == "private":
            private_unit = True
            self.next()
        generic = False
        formals = []
        if self.low() == "generic":
            generic = True
            self.next()
            while self.low() not in ("package", "procedure", "function"):
                if self.low() == "type":
                    self.next()
                    formals.append(self.next().text)
                elif self.low() == "with":
                    self.next()
                    self.next()  # package, procedure or function
                    formals.append(self.next().text)
                elif self.low() != "pragma":
                    formals.append(self.next().text)  # formal object
                    while self.low() == ",":
                        self.next()
                        formals.append(self.next().text)
                self.skip_statement()
        start = self.next()
        if start.low not in ("package", "procedure", "function"):
            raise SpecError(f"{self.path}:{start.line}: unsupported library unit {start.text!r}")
        name = self.name()
        unit = Unit(self.path, name, start.low, private_unit, withs=withs, generic_formals=formals)
        unit.license_header = any(SPDX.match(self.comments.get(n, "")) for n in self.comments
                                  if n < start.line)
        before = self.comment_block_above(start.line)
        unit.description_before = "" if SPDX.match(before) else before
        if start.low != "package":
            unit.kind = ("generic " if generic else "") + start.low
            self.skip_statement()
            return unit
        if self.low() == "renames":
            unit.kind = "renaming"
            self.skip_statement()
            return unit
        if self.low() == "is" and self.low(1) == "new":
            unit.kind = "instantiation"
            self.skip_statement()
            return unit
        while self.low() != "is":
            self.next()                      # aspect specification
        is_token = self.next()
        unit.kind = "generic package" if generic else "package"
        unit.description_after_is = self.comment_block_below(is_token.line)
        self.region(unit, name, visible=True, level=1)
        return unit

    def region(self, unit: Unit, name: str, visible: bool, level: int) -> None:
        self.scope.append(name.lower())
        while True:
            word = self.low()
            if word == "":
                raise SpecError(f"{self.path}: missing end of package {name}")
            if word == "end":
                self.skip_statement()
                self.scope.pop()
                return
            if word == "private":
                token = self.next()
                visible = False
                if level == 1 and unit.private_line is None:
                    unit.private_line = token.line
                continue
            if word in ("pragma", "use", "for"):
                self.skip_statement()
                continue
            self.declaration(unit, visible, level)

    def _signature(self, start: int, end: int) -> tuple[str, ...]:
        return tuple(t.low for t in self.tokens[start:end])

    def _element_comments(self, items: list[tuple[str, int, int]]) -> dict[str, bool]:
        """Whether each element ``(name, token index, group)`` has its own comment.

        A comment block on the lines above counts when the element starts its
        line; a comment beside it counts when no other element group starts on
        that line. Names declared together share their group's comment.
        """
        groups_on_line = Counter()
        for line, group in {(self.tokens[i].line, g) for _, i, g in items}:
            groups_on_line[line] += 1
        result: dict[str, bool] = {}
        for name, index, group in items:
            first = self.tokens[group]
            starts = group == 0 or self.tokens[group - 1].line != first.line
            above = starts and bool(self.comment_block_above(first.line))
            line = self.tokens[index].line
            beside = groups_on_line[line] == 1 and bool(self.trailing_comment(line))
            result[name.lower()] = result.get(name.lower(), False) or above or beside
        return result

    def _add(self, unit: Unit, declaration: Declaration, first_line: int, last_line: int) -> None:
        declaration.scope = tuple(self.scope)
        declaration.leading_comment = self.comment_block_above(first_line)
        declaration.trailing_comment = self.trailing_comment(last_line)
        unit.declarations.append(declaration)

    def _defining(self) -> tuple[Token, int]:
        index = self.at
        return self.next(), self.column(index)

    def declaration(self, unit: Unit, visible: bool, level: int) -> None:
        start, count = self.at, len(unit.declarations)
        self._declaration(unit, visible, level)
        code = self._signature(start, self.at)
        for declaration in unit.declarations[count:]:
            if not declaration.code:
                declaration.code = code

    def _declaration(self, unit: Unit, visible: bool, level: int) -> None:
        first = self.peek()
        start = self.at
        modifiers = []
        if self.low() == "overriding":
            modifiers.append("overriding")
            self.next()
        elif self.low() == "not" and self.low(1) == "overriding":
            modifiers.append("not overriding")
            self.next()
            self.next()
        word = self.low()
        if word == "generic":
            self.next()
            while self.low() not in ("package", "procedure", "function"):
                self.skip_statement()
            kind = self.next().low
            token, column = self._defining()
            end = self.skip_statement() if kind != "package" else self._skip_package(token.text)
            self._add(unit, Declaration("generic", token.text, token.line, column, visible,
                                        kind=f"generic {kind}"), first.line, end.line)
            return
        if word in ("procedure", "function"):
            self.subprogram(unit, visible, first, modifiers)
            return
        if word == "package":
            self.next()
            token, column = self._defining()
            if self.low() == "renames":
                end = self.skip_statement()
                self._add(unit, Declaration("renaming", token.text, token.line, column, visible,
                                            kind="package renaming"), first.line, end.line)
                return
            if self.low() == "is" and self.low(1) == "new":
                end = self.skip_statement()
                self._add(unit, Declaration("instantiation", token.text, token.line, column,
                                            visible, kind="package"), first.line, end.line)
                return
            while self.low() != "is":
                self.next()
            self.next()
            nested = Declaration("package", token.text, token.line, column, visible,
                                 kind="nested package", code=self._signature(start, self.at))
            self._add(unit, nested, first.line, token.line)
            self.region(unit, token.text, visible, level + 1)
            return
        if word in ("task", "protected"):
            self.next()
            if self.low() == "type":
                self.next()
            token, column = self._defining()
            end = self.skip_statement() if self._ends_here() else self._skip_package(token.text)
            self._add(unit, Declaration("type", token.text, token.line, column, visible,
                                        kind=word), first.line, end.line)
            return
        if word == "type":
            self.type_declaration(unit, visible, first)
            return
        if word == "subtype":
            self.next()
            token, column = self._defining()
            end = self.skip_statement()
            self._add(unit, Declaration("subtype", token.text, token.line, column, visible,
                                        kind="subtype"), first.line, end.line)
            return
        if self.peek() is not None and self.peek().kind == "ident":
            names = [self._defining()]
            while self.low() == ",":
                self.next()
                names.append(self._defining())
            if self.low() == ":":
                self.next()
                if self.low() == "exception":
                    category, kind = "exception", "exception"
                else:
                    while self.low() in ("aliased",):
                        self.next()
                    if self.low() == "constant":
                        category = "constant"
                        kind = "named number" if self.low(1) == ":=" else "constant"
                    else:
                        category, kind = "object", "object"
                end = self.skip_statement()
                for token, column in names:
                    self._add(unit, Declaration(category, token.text, token.line, column,
                                                visible, kind=kind), first.line, end.line)
                return
        end = self.skip_statement()
        self._add(unit, Declaration("unclassified", first.text, first.line,
                                    self.column(self.tokens.index(first)), visible),
                  first.line, end.line)

    def _ends_here(self) -> bool:
        """True for ``task type T;`` style declarations without a body."""
        offset = 0
        depth = 0
        while True:
            token = self.peek(offset)
            if token is None:
                return True
            if token.text == "(":
                depth += 1
            elif token.text == ")":
                depth -= 1
            elif depth == 0 and token.low == "is":
                return False
            elif depth == 0 and token.text == ";":
                return True
            offset += 1

    def _skip_package(self, name: str) -> Token:
        """Skip a nested scope up to ``end Name;``."""
        target = name.lower().split(".")[-1]
        while True:
            token = self.next()
            if token.low == "end" and self.low() == target and self.low(1) == ";":
                self.next()
                return self.next()

    def _parameters(self) -> list[str]:
        return [name for name, _, _ in self._parameter_items()]

    def _parameter_items(self) -> list[tuple[str, int, int]]:
        """Names in a formal part or discriminant part, with token indices."""
        items: list[tuple[str, int, int]] = []
        self.expect("(")
        depth = 1
        expect_name = True
        group = None
        while depth:
            index = self.at
            token = self.next()
            if token.text == "(":
                depth += 1
            elif token.text == ")":
                depth -= 1
            elif depth == 1 and token.text == ";":
                expect_name = True
                group = None
            elif depth == 1 and token.text == ":":
                expect_name = False
            elif depth == 1 and expect_name and token.kind == "ident":
                group = index if group is None else group
                items.append((token.text, index, group))
        return items

    def subprogram(self, unit: Unit, visible: bool, first: Token, modifiers: list[str]) -> None:
        kind = self.next().low
        token, column = self._defining()
        items = self._parameter_items() if self.low() == "(" else []
        parameters = [name for name, _, _ in items]
        start = self.at
        end = self.skip_statement()
        tail = [t.low for t in self.tokens[start:self.at]]
        shape = kind
        for marker, label in ((("is", "abstract"), "abstract"), (("is", "null"), "null"),
                              (("is", "new"), "instance"), (("is", "("), "expression")):
            if any(tail[i:i + 2] == list(marker) for i in range(len(tail) - 1)):
                shape = label
                break
        if "renames" in tail:
            shape = "renaming"
        category = {"instance": "instantiation", "renaming": "renaming"}.get(shape, "subprogram")
        declaration = Declaration(category, token.text, token.line, column, visible, kind=kind,
                                  parameters=parameters, returns=(kind == "function"),
                                  modifiers=modifiers + ([shape] if shape != kind else []),
                                  element_comments=self._element_comments(items))
        self._add(unit, declaration, first.line, end.line)

    def type_declaration(self, unit: Unit, visible: bool, first: Token) -> None:
        self.next()
        token, column = self._defining()
        items = self._parameter_items() if self.low() == "(" else []
        declaration = Declaration("type", token.text, token.line, column, visible,
                                  discriminants=[name for name, _, _ in items],
                                  element_comments=self._element_comments(items))
        if self.low() == ";":
            end = self.next()
            declaration.kind = "incomplete"
            self._add(unit, declaration, first.line, end.line)
            return
        self.expect("is")
        if self.low() == "(":
            declaration.kind = "enumeration"
            self.next()
            literals = []
            while True:
                index = self.at
                literal = self.next()
                declaration.literals.append(literal.text)
                literals.append((literal.text, index, index))
                separator = self.next()
                if separator.text == ")":
                    break
            declaration.element_comments.update(self._element_comments(literals))
            end = self.skip_statement()
            self._add(unit, declaration, first.line, end.line)
            return
        start = self.at
        words = []
        depth = 0
        offset = 0
        while True:
            look = self.peek(offset)
            if look is None:
                raise SpecError(f"{self.path}: unterminated type {token.text}")
            if look.text == "(":
                depth += 1
            elif look.text == ")":
                depth -= 1
            elif depth == 0 and look.text == ";":
                break
            elif depth == 0:
                words.append(look.low)
                if look.low == "record" and (len(words) < 2 or words[-2] != "null"):
                    break
            offset += 1
        if words and words[-1] == "record" and (len(words) < 2 or words[-2] != "null"):
            declaration.kind = "record"
            while self.low() != "record":
                self.next()
            self.next()
            components = self._components()
            declaration.components = [name for name, _, _ in components]
            declaration.element_comments.update(self._element_comments(components))
            end = self.skip_statement() if self.low() != ";" else self.next()
        else:
            for marker in ("interface", "private", "access", "array", "new", "delta",
                           "digits", "range", "mod", "record"):
                if marker in words:
                    declaration.kind = {"new": "derived", "delta": "fixed point",
                                        "digits": "floating point", "range": "integer",
                                        "mod": "modular", "record": "null record"}.get(marker, marker)
                    break
            self.at = start
            end = self.skip_statement()
        self._add(unit, declaration, first.line, end.line)

    def _components(self) -> list[tuple[str, int, int]]:
        """Component names with the token index of each name and of its group."""
        names: list[tuple[str, int, int]] = []
        while True:
            word = self.low()
            if word == "end" and self.low(1) == "record":
                self.next()
                self.next()
                return names
            if word == "end" and self.low(1) == "case":
                self.skip_statement()
                continue
            if word == "case":
                while self.next().low != "is":
                    pass
                continue
            if word == "when":
                while self.next().text != "=>":
                    pass
                continue
            if word in ("null", "pragma", "for"):
                self.skip_statement()
                continue
            first = self.at
            group = [(self.next().text, first, first)]
            while self.low() == ",":
                self.next()
                group.append((self.next().text, self.at - 1, first))
            if self.low() != ":":
                raise SpecError(f"{self.path}: unsupported record component syntax near {group[-1][0]}")
            depth = 0
            while True:
                token = self.next()
                if token.text == "(":
                    depth += 1
                elif token.text == ")":
                    depth -= 1
                elif depth == 0 and token.text == ";":
                    break
            names.extend(group)


@dataclass
class Body:
    """The compilation unit of a body file: enough to account for it."""
    kind: str                # package body, subprogram body, subunit
    name: str
    code_lines: int          # lines holding code
    comment_lines: int       # lines holding a comment (a line can hold both)


def scan_body(text: str, path: str) -> Body:
    """Name and kind of the unit in body ``text``, reported as ``path``.

    Only the context clause and the unit header are read. Raises SpecError
    for any other shape."""
    tokens, comments, code_lines, _ = _lex(text)

    def low(i: int) -> str:
        return tokens[i].low if i < len(tokens) else ""

    def name_at(i: int) -> tuple[str, int]:
        parts = []
        while i < len(tokens) and tokens[i].kind == "ident":
            parts.append(tokens[i].text)
            if low(i + 1) != ".":
                return ".".join(parts), i + 1
            i += 2
        raise SpecError(f"{path}: expected a unit name")

    i = 0
    while low(i) in ("with", "use", "pragma") or (low(i) in ("limited", "private")
                                                  and low(i + 1) == "with"):
        while i < len(tokens) and tokens[i].text != ";":
            i += 1
        i += 1
    parent = ""
    if low(i) == "separate":
        if low(i + 1) != "(":
            raise SpecError(f"{path}: expected `separate (parent)`")
        parent, i = name_at(i + 2)
        if low(i) != ")":
            raise SpecError(f"{path}: expected `)` after the parent of a subunit")
        i += 1
    if (low(i) == "package" or (parent and low(i) in ("task", "protected"))) \
            and low(i + 1) == "body":
        kind, (name, _) = "package body", name_at(i + 2)
    elif low(i) in ("procedure", "function"):
        kind, (name, _) = "subprogram body", name_at(i + 1)
    else:
        raise SpecError(f"{path}: not a library unit body or subunit")
    if parent:
        kind, name = "subunit", f"{parent}.{name}"
    return Body(kind, name, len(code_lines), len(comments))


def scan(path: Path, root: Path) -> Unit:
    """Inventory one ``.ads`` file. Raises SpecError for unsupported shapes."""
    return scan_text(path.read_text(encoding="utf-8"), path.relative_to(root).as_posix())


def scan_text(text: str, path: str) -> Unit:
    """Inventory specification ``text`` reported as ``path``."""
    parser = _Parser(path, text)
    unit = parser.unit()
    if parser.peek() is not None:
        token = parser.peek()
        raise SpecError(f"{unit.path}:{token.line}: unexpected text after library unit")
    return unit
