# Contributing to socket-fortran

The design and roadmap are in [plan.md](plan.md). Read §3 (the C budget),
§4 (how platform differences are handled) and §5.3 (coding standards) before
changing library code.

## Setup

Install [pixi](https://pixi.sh). Every tool (compilers, fpm, fprettify, FORD,
Python) comes from it, so there is nothing else to install.

```sh
pixi run ci          # format check, doc lint, build (with examples), strict tests, ABI check
```

Other tasks: `build` (library and examples), `test`, `test-dev` (strict flags), `fmt`,
`fmt-check`, `doc-lint`, `abi-check`, `docs`. Choose a compiler with an
environment: `pixi run -e ifx test`, `pixi run -e flang test`.

## Rules (enforced in CI)

1. **Docstrings everywhere.** Every module, type, procedure (including private,
   internal and `bind(c)` interface bodies, tests and examples) has a `!!`
   docstring on the line after its first statement.
2. **Every argument is documented inline**, with `!!` on its declaration line,
   and declared on a line of its own. The same goes for function results,
   derived-type components and type-bound procedure bindings.
3. **No reliance on short-circuit evaluation.** Fortran may evaluate both
   operands of `.and.`/`.or.`, in either order. Never write
   `if (present(x) .and. x > 0)`. Use nested `if` blocks instead.
4. **Formatting** follows `.fprettify.rc` (`pixi run fmt`); lines are at most
   132 characters.
5. **Fortran 2018 only**: no compiler extensions. The preprocessor is used only
   in `src/sf_platform.F90` and `src/sf_c_api.F90`.
6. **C only where Fortran cannot do it at all.** That is `src/sf_shim.c`
   (variadic `fcntl` and `errno`). Do not add to it without a very good reason.

`pixi run doc-lint` checks rules 1–3 and the line length; `pixi run fmt-check`
checks rule 4; `pixi run test-dev` builds with `-std=f2018 -Werror`.

## Changing platform constants

Constants live in `src/platform/<os>.inc`, one file per OS, all defining the
same names. When you add one:

1. add it to all four `.inc` files (use `SF_UNSUPPORTED` where an OS lacks it);
2. add it to `tools/abi_check/abi_dump.c` and `example/abi_dump.f90`;
3. run `pixi run abi-check`, which compares the Fortran values with the system
   C headers. CI runs it on Linux, macOS, Windows and FreeBSD.
