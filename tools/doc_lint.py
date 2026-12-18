#!/usr/bin/env python3
"""Check socket-fortran's documentation and coding rules (plan.md section 5.3).

Usage: python tools/doc_lint.py PATH [PATH ...]

PATH may be a file or a directory (searched recursively for .f90, .F90 and
.inc files). Reports `file:line: message` for every violation and exits
with status 1 if there are any.

Rules checked:
  D1  every module, submodule, program, derived type, subroutine and function
      (including interface bodies) is followed directly by a `!!` docstring
  D2  every dummy argument and function result declaration has an inline
      `!!` docstring
  D3  a declaration that declares a dummy argument declares only that one
      entity (so each argument has its own docstring)
  D4  every derived-type component and type-bound procedure binding has an
      inline `!!` docstring
  S1  no logical expression mixes .and./.or. with present(), allocated(),
      associated() or c_associated(): Fortran does not short-circuit, so the
      guard does not protect the other operand
  L1  no line is longer than 132 characters
"""

from __future__ import annotations

import dataclasses
import pathlib
import re
import sys

EXTENSIONS = {".f90", ".F90", ".inc"}
MAX_LINE_LENGTH = 132

TYPE_SPEC = r"(?:integer|real|logical|complex|character|double\s+precision)(?:\s*\*\s*\d+|\s*\([^)]*\))?"
PREFIX = rf"(?:(?:pure|impure|elemental|recursive|non_recursive|module)\s+|{TYPE_SPEC}\s+|(?:type|class)\s*\([^)]*\)\s+)*"
PROC_RE = re.compile(rf"^{PREFIX}(subroutine|function)\s+(\w+)\s*(?:\(([^)]*)\))?(.*)$", re.IGNORECASE)
PREFIX_HAS_TYPE_RE = re.compile(rf"^(?:.*\s)?(?:{TYPE_SPEC}|(?:type|class)\s*\([^)]*\))\s+function\b", re.IGNORECASE)
RESULT_RE = re.compile(r"\bresult\s*\(\s*(\w+)\s*\)", re.IGNORECASE)
END_PROC_RE = re.compile(r"^end\s*(subroutine|function)\b", re.IGNORECASE)
CONTAINS_RE = re.compile(r"^contains\s*$", re.IGNORECASE)
INTERFACE_RE = re.compile(r"^(?:abstract\s+)?interface\b", re.IGNORECASE)
END_INTERFACE_RE = re.compile(r"^end\s*interface\b", re.IGNORECASE)
UNIT_RE = re.compile(r"^(module|submodule\s*\([^)]*\)|program)\s+(\w+)\s*$", re.IGNORECASE)
TYPE_DEF_RE = re.compile(r"^type\s*(?:,[^:]*)?::\s*(\w+)|^type\s+(?!is\b)(\w+)\s*$", re.IGNORECASE)
END_TYPE_RE = re.compile(r"^end\s*type\b", re.IGNORECASE)
DECL_RE = re.compile(rf"^(?:{TYPE_SPEC}|(?:type|class|procedure)\s*\()", re.IGNORECASE)
BINDING_RE = re.compile(r"^(?:procedure\b(?!\s*\()|generic\b|final\b)", re.IGNORECASE)
LOGICAL_OP_RE = re.compile(r"\.(?:and|or)\.", re.IGNORECASE)
GUARD_RE = re.compile(r"\b(?:present|allocated|associated|c_associated)\s*\(", re.IGNORECASE)
STRING_RE = re.compile(r"'(?:[^']|'')*'|\"(?:[^\"]|\"\")*\"")


@dataclasses.dataclass
class Statement:
    """One Fortran statement, joined across `&` continuation lines."""

    line: int  # 1-based number of the first physical line
    code: str  # code without comments, continuations joined, stripped
    comments: list[str]  # comment parts of every physical line ("" if none)

    @property
    def has_docstring_comment(self) -> bool:
        """True if any physical line of the statement has a `!!` comment."""
        return any(c.startswith("!!") for c in self.comments)

    @property
    def is_docstring_line(self) -> bool:
        """True if the statement is only a `!!` comment."""
        return self.code == "" and self.comments[0].lstrip().startswith("!!")


def split_code_comment(line: str) -> tuple[str, str]:
    """Split a physical line into its code part and its comment part."""
    quote = None
    for i, ch in enumerate(line):
        if quote:
            if ch == quote:
                quote = None
        elif ch in "'\"":
            quote = ch
        elif ch == "!":
            return line[:i], line[i:]
    return line, ""


def read_statements(text: str) -> list[Statement]:
    """Turn source text into statements. Preprocessor lines are dropped."""
    statements: list[Statement] = []
    pending: Statement | None = None
    for number, raw in enumerate(text.splitlines(), start=1):
        if raw.lstrip().startswith("#"):
            continue
        code, comment = split_code_comment(raw)
        code = code.strip()
        comment = comment.strip()
        if pending is not None:
            pending.comments.append(comment)
            if not code:
                continue  # a comment-only line inside a continued statement
            if code.startswith("&"):
                code = code[1:].lstrip()
            if code.endswith("&"):
                pending.code += " " + code[:-1].strip()
                continue
            pending.code = (pending.code + " " + code).strip()
            statements.append(pending)
            pending = None
            continue
        if code.endswith("&"):
            pending = Statement(number, code[:-1].strip(), [comment])
            continue
        statements.append(Statement(number, code, [comment]))
    if pending is not None:
        statements.append(pending)
    return statements


def entity_names(declaration: str) -> list[str]:
    """Names declared by a declaration statement (the part after `::`)."""
    entities = declaration.split("::", 1)[1]
    names, depth, current = [], 0, ""
    for ch in entities:
        if ch in "([":
            depth += 1
        elif ch in ")]":
            depth -= 1
        if ch == "," and depth == 0:
            names.append(current)
            current = ""
        else:
            current += ch
    names.append(current)
    result = []
    for entity in names:
        match = re.match(r"\s*(\w+)", entity)
        if match:
            result.append(match.group(1).lower())
    return result


class Linter:
    """Collects rule violations for a set of files."""

    def __init__(self) -> None:
        self.problems: list[str] = []

    def report(self, path: pathlib.Path, line: int, message: str) -> None:
        """Record one violation."""
        self.problems.append(f"{path}:{line}: {message}")

    def check_file(self, path: pathlib.Path) -> None:
        """Apply every rule to one file."""
        text = path.read_text(encoding="utf-8")
        for number, raw in enumerate(text.splitlines(), start=1):
            if len(raw) > MAX_LINE_LENGTH:
                self.report(path, number, f"[L1] line is {len(raw)} characters (max {MAX_LINE_LENGTH})")
        statements = read_statements(text)
        for index, statement in enumerate(statements):
            self.check_statement(path, statements, index, statement)

    def require_docstring(self, path: pathlib.Path, statements: list[Statement], index: int, what: str) -> None:
        """D1: the statement after `index` must be a `!!` docstring line."""
        following = statements[index + 1] if index + 1 < len(statements) else None
        if following is None or not following.is_docstring_line:
            self.report(path, statements[index].line, f"[D1] {what} has no `!!` docstring on the next line")

    def check_statement(self, path: pathlib.Path, statements: list[Statement], index: int, s: Statement) -> None:
        """Apply the statement-level rules."""
        code = STRING_RE.sub('""', s.code)
        if not code:
            return

        if LOGICAL_OP_RE.search(code):
            if GUARD_RE.search(code):
                self.report(path, s.line, "[S1] .and./.or. combined with present/allocated/associated: "
                            "Fortran does not short-circuit; use nested ifs")

        unit = UNIT_RE.match(code)
        if unit:
            if not re.match(r"^module\s+procedure\b", code, re.IGNORECASE):
                self.require_docstring(path, statements, index, f"{unit.group(1).split('(')[0].lower()} {unit.group(2)}")
            return

        type_def = TYPE_DEF_RE.match(code)
        if type_def:
            name = type_def.group(1) or type_def.group(2)
            self.require_docstring(path, statements, index, f"type {name}")
            self.check_components(path, statements, index)
            return

        if END_PROC_RE.match(code) or code.lower().startswith("end"):
            return
        proc = PROC_RE.match(code)
        if proc:
            kind, name, args, tail = proc.groups()
            self.require_docstring(path, statements, index, f"{kind.lower()} {name}")
            self.check_dummies(path, statements, index, kind.lower(), name.lower(), args or "", tail or "", code)

    def check_dummies(self, path: pathlib.Path, statements: list[Statement], index: int, kind: str, name: str,
                      args: str, tail: str, header: str) -> None:
        """D2/D3: documented, one-per-line dummy argument declarations."""
        dummies = {a.strip().lower() for a in args.split(",") if a.strip() and a.strip() != "*"}
        if kind == "function":
            result = RESULT_RE.search(tail)
            if result:
                dummies.add(result.group(1).lower())
            elif not PREFIX_HAS_TYPE_RE.match(header):
                dummies.add(name)
        if not dummies:
            return
        depth = 0
        for s in statements[index + 1:]:
            code = STRING_RE.sub('""', s.code)
            if not code:
                continue
            if INTERFACE_RE.match(code):
                depth += 1
                continue
            if END_INTERFACE_RE.match(code):
                depth -= 1
                continue
            if depth > 0:
                continue
            if CONTAINS_RE.match(code) or END_PROC_RE.match(code) or PROC_RE.match(code):
                break
            if not (DECL_RE.match(code) and "::" in code):
                continue
            names = entity_names(code)
            declared = [n for n in names if n in dummies]
            if not declared:
                continue
            if len(names) > 1:
                self.report(path, s.line, f"[D3] declare dummy argument(s) {', '.join(declared)} on a line of their own")
            if not s.has_docstring_comment:
                self.report(path, s.line, f"[D2] argument/result {', '.join(declared)} has no inline `!!` docstring")

    def check_components(self, path: pathlib.Path, statements: list[Statement], index: int) -> None:
        """D4: every component and type-bound procedure of a derived type has an inline `!!` docstring."""
        in_bindings = False
        for s in statements[index + 1:]:
            code = s.code
            if not code:
                continue
            if END_TYPE_RE.match(code):
                return
            if CONTAINS_RE.match(code):
                in_bindings = True
                continue
            if in_bindings or BINDING_RE.match(code):
                if not s.has_docstring_comment:
                    self.report(path, s.line, f"[D4] type-bound procedure `{code}` has no inline `!!` docstring")
                continue
            if "::" not in code:
                continue
            if not s.has_docstring_comment:
                self.report(path, s.line, f"[D4] component {', '.join(entity_names(code))} has no inline `!!` docstring")


def source_files(paths: list[str]) -> list[pathlib.Path]:
    """Expand directories into the Fortran files they contain."""
    files: list[pathlib.Path] = []
    for p in map(pathlib.Path, paths):
        if p.is_dir():
            files.extend(sorted(f for f in p.rglob("*") if f.suffix in EXTENSIONS))
        elif p.exists():
            files.append(p)
    return files


def main(argv: list[str]) -> int:
    """Lint the given paths and report the result."""
    if not argv:
        print(__doc__)
        return 2
    linter = Linter()
    files = source_files(argv)
    for path in files:
        linter.check_file(path)
    for problem in linter.problems:
        print(problem)
    if linter.problems:
        print(f"doc-lint: {len(linter.problems)} problem(s) in {len(files)} file(s)", file=sys.stderr)
        return 1
    print(f"doc-lint: {len(files)} file(s) OK")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
