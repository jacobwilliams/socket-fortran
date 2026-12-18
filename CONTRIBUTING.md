# Contributing to socket-fortran

The design and roadmap are in [plan.md](plan.md). Read §3 (the C budget),
§4 (how platform differences are handled) and §5.3 (coding standards) before
changing library code.

## Setup

Install [pixi](https://pixi.sh). Every tool (compilers, fpm, fprettify, FORD,
Python) comes from it, so there is nothing else to install.

```sh
pixi run ci          # format check, doc lint, build (with examples), strict tests, ABI check, interop
```

Other tasks: `build` (library and examples), `test`, `test-dev` (strict flags), `fmt`,
`fmt-check`, `doc-lint`, `abi-check`, `interop`, `docs`. Choose a compiler with an
environment: `pixi run -e ifx test` (Linux, Windows). Line coverage of `src/`:
`pixi run -e coverage coverage` (instrumented debug tests, then `build/coverage.xml`
and a summary).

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
7. **No name reuse across letter case.** Fortran names are case-insensitive:
   a dummy argument or local called `os_codes` hides a module constant
   `OS_CODES`, and no compiler warns (plan.md F16). Pick a different name.

`pixi run doc-lint` checks rules 1–3 and the line length; `pixi run fmt-check`
checks rule 4; `pixi run test-dev` builds with `-std=f2018 -Werror`.

## Changing platform constants

Constants live in `src/platform/<os>.inc`, one file per OS, all defining the
same names. When you add one:

1. add it to all four `.inc` files (use `SF_UNSUPPORTED` where an OS lacks it);
2. add it to `tools/abi_check/abi_dump.c` and `example/abi_dump.f90`;
3. run `pixi run abi-check`, which compares the Fortran values with the system
   C headers. CI runs it on Linux, macOS and Windows.

The same applies to the `sockaddr` layout constants in `src/sf_sockaddr.f90`
and to the `c_addrinfo_type`, `c_pollfd_type` and `c_linger_type` structures
in the `.inc` files (sizes and field offsets), which the ABI check also
compares, as it does the `ip_mreq`, `ipv6_mreq` and `sockaddr_un` layouts.
A new socket option also needs a row in [docs/options.md](docs/options.md). On
Windows it also checks the `fd_set` header size that `select` relies on.

A Fortran value of `SF_UNSUPPORTED` (-1) is skipped only if the C headers do
not define the name, so a constant whose real value is -1 (`EAI_BADFLAGS` on
Linux) is still checked.

## Tests

- `test/test_*.f90`: test-drive suites, run by `test/tester.f90`. Network
  tests use loopback only, in one process, on ports chosen by the OS (bind to
  port 0). IPv6 tests skip themselves when `::1` is unavailable. Resolver
  tests look up only `localhost` and numeric addresses; real DNS lookups run
  only with `SF_NETWORK_TESTS=1` (e.g. `SF_NETWORK_TESTS=1 pixi run test`).
  Multicast tests use the loopback interface only. Unix socket tests create
  their files in the temporary directory and remove them.
  Tests that change the process-wide default timeout always reset it to
  `SF_BLOCKING`, even when they fail. Keep concurrent connections in one test
  well below 256 descriptors (the macOS default limit). Allocate large
  buffers and then fill them; don't build them with `repeat` or other
  array-valued expressions, which ifx evaluates on the 1 MiB Windows stack.
  Don't assume one large `send` blocks: Windows may accept all of it.
  Stream tests use small buffers (2 to 16 bytes) so data arrives in pieces.
  The HTTP tests (`test_http`) drive a server and raw TCP clients from one
  thread: the helpers alternate `serve` calls with short client reads, so
  neither side waits on the other.
- `test/check_error_stop.f90`: a second test program, for the default error
  path. It runs itself with the argument `child`, where a call without `err`
  must stop the program, and checks the exit status and message.
- `test/interop/run_interop.py` (`pixi run interop`): runs the echo examples
  against Python's `socket` module, in both directions, over TCP and UDP;
  `http_get` against Python's `http.server`; `resolve localhost` against
  `socket.getaddrinfo`; `selector_chat_server` with 200 Python clients;
  `unix_socket_ipc` both ways (where Python has `AF_UNIX`); the multicast
  examples over loopback; `binary_protocol` against records packed with
  `struct`; `http_get` against chunked and close-delimited bodies;
  `udp_broadcast_discovery` both ways; `http_job_server` (the HTTP server
  module) with `http.client` over one keep-alive connection; and the
  `sim_dashboard` demo read with `http.client` while stalled connections
  stay open. The demo is a
  separate fpm package in `demo/sim_dashboard/`, because it needs fplotlib,
  and the runner builds it too. `pixi run fmt`, `fmt-check` and `doc-lint`
  cover its source as well.
