# socket-fortran: implementation plan

A modern Fortran (F2018) library for BSD sockets and Winsock2. It runs on Linux, macOS, Windows and FreeBSD and builds with gfortran, ifx and LLVM flang. The API is modeled on Python's [`socket`](https://docs.python.org/3/library/socket.html) and [`selectors`](https://docs.python.org/3/library/selectors.html) modules, adapted to Fortran conventions.

---

## 1. Goals and non-goals

### Goals

1. **Useful.** A Fortran programmer can write a TCP client, a TCP server or a UDP exchange in about 10 lines, with no C knowledge and no platform `#ifdef`s in their own code.
2. **Comprehensive.** Covers the parts of Python's `socket` module that matter in practice:
   - IPv4, IPv6 and Unix-domain sockets
   - TCP and UDP
   - name resolution
   - blocking, non-blocking and timeout modes
   - socket options
   - multicast and broadcast
   - `socketpair`
   - readiness multiplexing (`selectors`)
   - buffered line and record I/O
3. **Cross-platform.** One public API with the same behavior on every supported OS: Linux, macOS, FreeBSD and Windows 10 1803 or later. Platform differences (constants, struct layouts, handle types, error codes) are handled inside the library and never reach the user.
4. **Standard Fortran.** Fortran 2018 plus `ISO_C_BINDING`. It builds clean with `-std=f2018` (gfortran) and `-stand f18` (ifx). The library ships no compiler-specific extensions.
5. **Minimal C** (see §3). C is used only for things standard Fortran cannot do at all.
6. **Good tooling.** pixi provides every dev tool. fpm is the build system. CI covers the full OS × compiler matrix. Tests run over loopback and need no network.
7. **Fully documented.** Every procedure has a docstring, and every argument has an inline `!!` docstring. This is enforced in CI (§5.3).

### Non-goals (for 1.0)

- TLS/SSL. It cannot be done in pure Fortran; a separate `socket-fortran-tls` package could bind OpenSSL later.
- HTTP clients, WebSocket and other protocol libraries. Small examples only. The exception, decided on 2026-12-18 (§12, decision 9), is a small HTTP/1.1 *server*, in its own module (§6.7). It lets a running program serve a browser or scripts on the same machine.
- Async runtime or coroutines. `selector_type` is the supported concurrency primitive.
- `epoll`, `kqueue` and IOCP backends. `poll` (`select` on Windows) is enough at the scale Fortran codes need. These backends may come after 1.0 (§11).
- `sendmsg`/`recvmsg` with ancillary data, fd passing, raw sockets and packet capture.
- 32-bit targets. Win32 uses `stdcall` for Winsock, and the struct layouts differ.
- Windows versions older than 10 1803.
- Build systems other than fpm. There is no CMake build and no C-free build mode.

---

## 2. Findings from prototypes (2026-12-16, osx-arm64, gfortran 16.2, fpm 0.14)

These came from short experiments run before writing this plan. They drive several of the decisions below.

| # | Finding | Consequence |
|---|---------|-------------|
| F1 | Calling the variadic `fcntl(fd, F_SETFL, flags)` through a normal `bind(c)` interface **silently sets the wrong flags** on Apple arm64. The flags became `0xC2` where `0x6` was expected, because variadic arguments go on the stack in that ABI. | Variadic C functions cannot be called reliably from standard Fortran (F2018 §18.3.7 excludes them). This is the main reason for the C shim (§3). |
| F2 | A "dual-placement" call works on Apple arm64: the value is passed as the 3rd argument and again as the 9th argument, which is the first stack slot. In theory it also works on SysV x86-64, AAPCS64 and Win64. | **Not used.** It relies on ABI behavior, not on the standard, and the C shim (§3) is simpler and safer. |
| F3 | `gfortran -cpp` on this toolchain predefines **no** OS or CPU macros (`__APPLE__`, `__linux__`, `_WIN32`, `__aarch64__` are all absent). | The Fortran source cannot rely on compiler-predefined macros. Platform macros come from fpm instead (F4). |
| F4 | fpm ≥ 0.13 lets features be keyed by OS, e.g. `platform.macos.preprocess.cpp.macros = ["SF_MACOS"]`. A feature listed in the `default` profile is applied automatically to both debug and release builds. | The `SF_LINUX`, `SF_MACOS`, `SF_WINDOWS` and `SF_FREEBSD` macros and the Windows `ws2_32` link come from fpm with no user action. Caveat: passing `--features X` explicitly replaces the default profile, so this must be documented. |
| F5 | conda-forge (via pixi) provides gfortran 16.2 on linux-64, osx-arm64 and win-64; `ifx_linux-64` and `ifx_win-64` 2026.2; `flang` 23.1 on linux-64 and win-64 (not osx-arm64); `lfortran` 0.71 everywhere; plus `test-drive`, `ford`, `fprettify` and `c-compiler`. | The whole compiler matrix can come from pixi, and so can CI. |
| F6 | The pixi env's `gfortran` needs the env's `bin/` on `PATH` to find `clang`/`ld` on macOS. | Always invoke tools through `pixi run`. |

### Found during Phase 0 (2026-12-16)

| # | Finding | Consequence |
|---|---------|-------------|
| F7 | fpm does **not** track cpp `#include` dependencies. Editing `platform/macos.inc` left a stale build, and `abi-check` passed with a wrong value. fpm does track the Fortran `include` statement. | `sf_platform.F90` selects the table with `#if` but includes it with Fortran `include "<os>.inc"`. Re-tested: an edit now triggers a rebuild, and `abi-check` reports the mismatch. |
| F8 | fpm exits with status 0 on an unknown option (`fpm build --example` printed usage and "succeeded"). | Review new pixi tasks by hand; a typo in a task does not fail CI. (`fpm build` already builds the examples, so there is no `examples` task.) |
| F9 | fprettify turns `call f(x, .not. y)` into `call f(x,.not. y)` with every whitespace setting tried. | `.fprettify.rc` disables whitespace formatting; fprettify enforces indentation and line length only. |
| F10 | FORD's warnings are mostly noise: every re-exported name is "unknown entity", and every local variable is "undocumented". The conda Graphviz also needs `dot -c` before FORD can even start. | `doc-lint` is the documentation gate; FORD warnings are informational. The `docs` task runs `graphviz-setup` (`dot -c`) first. |
| F11 | gfortran `-Wmaybe-uninitialized` gives a false positive inside test-drive, and the `strict` flags apply to dependencies too. | `-Wno-maybe-uninitialized` in `strict`; everything else stays `-Werror`. |
| F12 | LFortran 0.71 passes every Phase 0 test on macOS, given `--realloc-lhs-arrays` (standard reallocation on assignment) and `LFORTRAN_LINKER=gcc` (its bundled lld cannot read the macOS SDK). | Both are set (fpm `platform` feature, pixi `lfortran` env). LFortran is not tested in CI. |
| F13 | A downstream fpm project that depends on socket-fortran by path gets `SF_<OS>` from socket-fortran's `default` profile. | Phase 0 prototype 2 passes: users need no flags. |
| F14 | fpm 0.14 cannot combine a top-level `[build]` table with a feature variant that sets `build` (here `platform.windows.build.link`): it fails with "build configuration can only be specified in one feature variant". Found by the first Windows CI run; reproduced on macOS with a dummy `platform.macos.build.link`. | `fpm.toml` has no top-level `[build]` table. fpm's defaults (auto-discovered tests and examples) are what we want. Any future `build` setting must go in a feature, not at the top level. |
| F15 | The first Windows ifx CI run found two problems. (a) fpm formats the package's macros for the Fortran compiler and also passes them to the C compiler, so with ifx on Windows conda's `clang` got `/DSF_WINDOWS` and read it as a file name. (b) ifx could not find its intrinsic modules (`iso_c_binding`): the conda ifx activation adds their folder to `FFLAGS`, but fpm reads only `FPM_FFLAGS`. | In the `ifx` win-64 environment: `FPM_CC = "clang-cl"` (MSVC-compatible; it accepts `/D`, `-c`, `-I` and `-o`). MSVC `cl` was tried first and does not work with fpm (F20). Also `FPM_FFLAGS` adds `-I%CONDA_PREFIX%\opt\compiler\include\intel64` (first written with quotes, which broke fpm: see F19). |

### Found during Phase 1 (2026-12-17)

| # | Finding | Consequence |
|---|---------|-------------|
| F16 | Fortran names are case-insensitive, so a dummy argument `os_codes` silently hides a module constant `OS_CODES`. `os_codes = OS_CODES` then copied an unallocated array onto itself and crashed (SIGBUS). gfortran gave no warning, even with `-Wall -Wextra`. | Dummy arguments and locals must not reuse the name of a module entity in any letter case (CONTRIBUTING.md). |
| F17 | macOS headers do define `MSG_NOSIGNAL` (0x80000), but `SO_NOSIGPIPE` is the documented way to suppress `SIGPIPE` there. | macOS uses `SO_NOSIGPIPE` on every new socket; Linux and FreeBSD add `MSG_NOSIGNAL` to every send (`SF_SEND_FLAGS` in the platform tables). FreeBSD sets both. |
| F18 | `SOMAXCONN` differs between glibc versions (128 in the conda sysroot's glibc 2.28, 4096 in newer ones), so a fixed table value would fail `abi-check` on some machines. | `SOMAXCONN` is not exported. `listen()` without a backlog uses 128, like Python's `min(SOMAXCONN, 128)`. |
| F19 | fpm 0.14 cannot parse `FPM_FFLAGS` that contains a double quote: it prints `*get_anyarray_l* unknown keyword list`, builds and tests **nothing**, and exits 0. Our `FPM_FFLAGS` for Windows ifx had quotes, so every Windows ifx CI job from the F15 fix up to Phase 1 passed without compiling anything (F8 again). The Phase 1 interop step caught it, because it needs the example programs to exist. | The quotes are gone, so the pixi environment path must not contain spaces. Windows ifx was therefore first really built and tested in Phase 1. Any CI step that only checks fpm's exit status can pass vacuously; the interop and ABI steps are the ones that notice a missing build. |
| F20 | fpm 0.14 compiles every C file as `<cc> -c <src> <flags> -o <obj>`, with no MSVC branch (`tool_command` in `src/fpm_compiler.F90`). MSVC `cl` names objects with `/Fo`; it reads `-o` as the deprecated executable-name option, which does nothing under `/c`. So `cl` wrote `sf_shim.obj` to its default location, fpm reported the file done, and archiving failed: `src_sf_shim.c.o: No such file or directory`. | Windows ifx uses `clang-cl` (conda-forge `clang`), which honours `-o` for objects and reads `/D` as a define. A bug report for fpm was drafted. |
| F21 | ifx takes Unix-style options on Linux and MSVC-style options on Windows. With the single `strict.ifx.flags`, Windows ifx read `-stand f18` and `-check all` as a switch plus a file name (`f18`, `all`) and rejected `-g` as ambiguous, so `test-dev` failed. It had never really run before, because of F19. | The `strict` feature has `strict.linux.ifx` and `strict.windows.ifx` variants and no base `strict.ifx`: fpm concatenates the flags of every variant that matches. Windows uses `/stand:f18 /warn:all /check:all /traceback /Z7 /Od`, the same spellings fpm uses for its own Windows debug profile. `nouninit` is left out on Windows, where ifx has no uninitialized-variable checking. |

### Found during Phase 2 (2026-12-17)

| # | Finding | Consequence |
|---|---------|-------------|
| F22 | glibc's `EAI_BADFLAGS` is -1, the same value as `SF_UNSUPPORTED`. The errno lookup skips -1 entries and `compare.py` skipped every Fortran -1, so this real code would have been ignored twice. | The resolver error lookup never skips entries: a platform never returns a code it lacks, so an `SF_UNSUPPORTED` entry cannot match by mistake. `compare.py` now skips a -1 only when the C headers do not define the name, so `EAI_BADFLAGS` on Linux is checked. |
| F23 | Windows' `EAI_NODATA` is an alias of `EAI_NONAME` (11001), yet `getaddrinfo` reports "name exists but has no address" as `WSANO_DATA` (11004). glibc defines `EAI_NODATA` and `EAI_ADDRFAMILY` only with `_GNU_SOURCE`. | The Windows table maps `WSANO_DATA` to `SF_EAI_NODATA`, and the ABI dump takes it from `WSANO_DATA`. `abi_dump.c` defines `_GNU_SOURCE`. Any other code `getaddrinfo` returns on Windows (a plain Winsock error) falls back to the errno table. |

---

## 3. "Pure Fortran" and the C budget

### 3.1 The rule

All library logic is written in Fortran:
- constants
- struct encoding and decoding
- address parsing and formatting
- error mapping
- timeout loops
- buffering
- the selector

Fortran calls the OS socket API (libc on POSIX, `ws2_32.dll` on Windows) directly through `bind(c)` interfaces.

C is allowed **only** where standard Fortran has no means at all. Two such places exist:

| Need | Why Fortran cannot do it | C shim function |
|------|--------------------------|-----------------|
| `fcntl(fd, cmd, int)`: set or clear `O_NONBLOCK` and `FD_CLOEXEC` | `fcntl` is variadic (F1) | `int sf_fcntl_int(int fd, int cmd, int arg)` |
| Reading and writing `errno` | `errno` is a macro that expands to thread-local storage. The real symbol differs by libc (`__errno_location`, `__error`, `__errno`) and is not a public API. | `int sf_errno(void)`, `void sf_set_errno(int)` |

That is all: one file, `src/sf_shim.c`, about 25 lines. It is wrapped in `#ifndef _WIN32`, which C compilers do define reliably, so it compiles to nothing on Windows. On Windows every needed function is non-variadic and exported (`ioctlsocket`, `WSAGetLastError`), so no C is needed there. fpm compiles `.c` files in `src/` automatically.

Things that are **deliberately not** done in C, even though C would be easier:
- constants
- `sizeof`/`offsetof`
- `getaddrinfo` struct walking
- `gai_strerror`
- `inet_pton`

All of these can be done in Fortran with per-platform tables (§4). A dev-only C tool checks the tables against the real headers (§8.3).

A C compiler is therefore a build requirement on POSIX. pixi provides it, and every system with gfortran, ifx or flang already has one. There is no C-free build mode.

### Found during Phase 3 (2026-12-17)

| # | Finding | Consequence |
|---|---------|-------------|
| F24 | Before Windows 10 2004, `WSAPoll` does not report a failed non-blocking `connect`: the wait just times out. Windows 10 1803 is the minimum (§12), so `WSAPoll` cannot be used for `connect`. CPython uses `select` on Windows for the same reason. | Windows waits with `select`. Its `fd_set` is a count followed by an array of `SOCKET`s whose size is fixed only by the `FD_SETSIZE` macro, so the library builds a set as large as needed (an `intptr_t` array: the count, then the sockets; `FD_SET_HEADER_BYTES`=8 is checked by the ABI tool), with no 64-socket limit. A failed connect shows up in the *except* set, which counts as writable. `select` with every set empty fails (`WSAEINVAL`), so a wait with no sockets calls `Sleep`. POSIX uses `poll`. |
| F25 | On macOS and FreeBSD a socket returned by `accept` inherits `O_NONBLOCK` from the listener; on Linux it does not. A listener with a timeout is non-blocking at the OS level, so on BSD the accepted socket would be non-blocking while its `timeout` said blocking. | `accept` always sets the OS mode of the new socket from its timeout (the default timeout, as in Python), on every OS. |
| F26 | Windows accepted a 64 MiB `send` to a loopback peer that never reads, all at once (about 70 ms in CI), where Linux and macOS block once the socket buffers are full. Windows appears to take a whole `send` while its send buffer is not yet full and block only the next one. Separately, ifx on Windows overflowed the 1 MiB stack on `payload = repeat("z", 64*1024*1024)`, which it evaluates in a stack temporary. | Tests do not assume a single large `send` blocks: the `sendall` timeout test repeats the call until it times out (at most 8 times). Large buffers in tests are allocated and then filled, never built with `repeat` or other array-valued expressions. |

### Found during Phase 4 (2026-12-17)

| # | Finding | Consequence |
|---|---------|-------------|
| F27 | macOS defines `SO_ACCEPTCONN` but `getsockopt` refuses it with `ENOPROTOOPT`. Linux, FreeBSD and Windows can read it. | The constant keeps its header value, which the ABI check verifies, and `docs/options.md` lists it as not readable on macOS. The test expects `SF_ENOPROTOOPT` there. |
| F28 | Multicast works over the loopback interface on macOS, for both IPv4 (group joined on `127.0.0.1`, sent through `IP_MULTICAST_IF` 127.0.0.1) and IPv6 (interface-local `ff01::` group on `lo0`). So the multicast tests need no external network. | `test_multicast` and the multicast interop cases use loopback only. Where the OS refuses to join or send on loopback, a test skips itself with the OS error. A datagram that does not arrive is still a failure. |

### Found during Phase 5 (2026-12-18)

| # | Finding | Consequence |
|---|---------|-------------|
| F29 | The macOS CI runner has no route for 255.255.255.255: `sendto` fails with `EHOSTUNREACH` even without `SO_BROADCAST`, because the route check comes before the permission check. On a Mac with a network, the send without `SO_BROADCAST` gives `EACCES` and with it succeeds. | The broadcast test skips itself when either send reports no route (`SF_ENETUNREACH`, `SF_EHOSTUNREACH`, `SF_ENETDOWN`, `SF_EADDRNOTAVAIL`). The discovery interop cases send to 127.0.0.1, not to the broadcast address. |

---

## 4. Cross-platform problems and how each is solved

Every item here lives in `sf_platform` or the `platform/*.inc` tables. Nothing above that layer sees platform differences.

| Problem | Linux | macOS / FreeBSD | Windows | Solution |
|---|---|---|---|---|
| Constant values | `AF_INET6=10`, `SOL_SOCKET=1`, `SO_REUSEADDR=2`, `EWOULDBLOCK=11` | `AF_INET6=30`/`28`, `SOL_SOCKET=0xffff`, `SO_REUSEADDR=4`, `EWOULDBLOCK=35` | `AF_INET6=23`, `SOL_SOCKET=0xffff`, `WSAEWOULDBLOCK=10035` | Per-OS include file of `integer(c_int), parameter`s, checked by the ABI tool |
| `sockaddr_in` / `in6` / `un` header | `uint16 family` | `uint8 len; uint8 family` | `uint16 family` | **Addresses are byte arrays** (`int8(128)`, sized like `sockaddr_storage`) encoded and decoded field by field in Fortran. Ports and IPv4 addresses are written byte by byte in network order, so no `htons` or endianness check is needed. |
| `sockaddr_un` path size | 108 | 104 | 108 | `SUN_PATH_SIZE` in each table, checked by the ABI tool; a path must leave room for its NUL, and a longer one is rejected with `SF_EINVAL` before calling the OS. Linux abstract names (leading NUL) end at the address length instead. |
| `addrinfo` field order | `addrlen, addr, canonname` | `addrlen, canonname, addr` | `size_t addrlen, canonname, addr` | One `bind(c)` type, `c_addrinfo_type`, in each platform table; the ABI check compares its size and offsets with the headers |
| Socket handle | `int` | `int` | `SOCKET` = `uintptr_t` | `integer(sock_handle_kind)` (`c_int` or `c_intptr_t`). `fileno()` returns `int64` publicly. |
| Error source | `errno` | `errno` | `WSAGetLastError()` | `sf_last_error()` maps it to a **portable error enum** (§6.3) and keeps the raw code |
| Error text | `strerror` | `strerror` | `FormatMessageA` | Not used: the library has its own text for each portable code, the same on every OS (Phase 1). It also carries its own EAI message table, since `gai_strerror` is an inline header function on Windows. |
| Non-blocking toggle | `fcntl` (shim) | `fcntl` (shim) | `ioctlsocket(FIONBIO)` | `set_os_blocking(handle, flag)` |
| Close-on-exec / inheritance | `fcntl FD_CLOEXEC` | `fcntl FD_CLOEXEC` | `SetHandleInformation(…INHERIT, 0)` | Set right after `socket` and `accept`, so sockets are non-inheritable by default, matching Python (PEP 446) |
| `SIGPIPE` on writes to a closed peer | `MSG_NOSIGNAL` on every send | `SO_NOSIGPIPE` at creation (macOS); `MSG_NOSIGNAL` (FreeBSD) | n/a | Applied internally; a closed peer is reported as `SF_EPIPE`, never kills the process |
| Waiting for readiness | `poll`: `pollfd{int,short,short}`, `nfds_t=ulong`, `POLLIN=1` | `poll`: `nfds_t=uint`, `POLLIN=1` | `select` (`WSAPoll` misses failed connects before 10 2004, F24); `fd_set` is a count and an array of 64-bit `SOCKET`s | Per-OS `c_pollfd_type`, `nfds_kind` and `POLL*` constants; on Windows a variable-size `fd_set`. One internal wait, `sf_os_wait`, maps portable `EVENT_READ`/`EVENT_WRITE` to them; an error or hang-up counts as both, as in Python's `selectors`. |
| `struct linger` | `int, int` | `int, int` | `u_short, u_short` | Per-OS `c_linger_type`; the public `linger_type` (`enabled`, `seconds`) is converted to it, so Windows' unsigned 16-bit seconds are handled |
| Deleting a Unix socket file | `unlink` | `unlink` | `DeleteFileA` (Win32 error codes) | `remove_socket_file`; a missing file (`ENOENT` / `ERROR_FILE_NOT_FOUND`, both 2) is not an error |
| Receive/send timeouts | `timeval` (`long`, `long`) | `timeval` (`long`, `int`+pad) | `DWORD` ms | **Not used.** Timeouts are done with `poll`, like CPython. |
| Pending connect | `EINPROGRESS` | `EINPROGRESS` | `WSAEWOULDBLOCK` | Both are reported as `SF_EINPROGRESS` on a non-blocking socket; with a timeout, `connect` waits for writability, then reads `SO_ERROR` |
| `accept` and `O_NONBLOCK` | not inherited | inherited from the listener (F25) | not inherited | `accept` always sets the new socket's mode from the default timeout |
| `EINTR` | yes | yes | n/a | Retried automatically, recomputing the time left on the timeout (PEP 475 semantics) |
| Library init | none | none | `WSAStartup` required | Lazy one-time init on first use, plus explicit `socket_init()`/`socket_cleanup()` |
| Close | `close` | `close` | `closesocket` | `sf_close_handle` |
| I/O length types | `size_t`/`ssize_t` | same | `int` | Interface kinds per OS; large buffers are chunked on Windows |
| `socketpair` | native | native | none | Emulated with a loopback listener, as Python does on Windows |
| `AF_UNIX` | yes | yes | stream only, Windows 10 1803+ | Supported; Unix datagram sockets are reported unavailable on Windows |
| Fortran has no unsigned integers | — | — | — | Ports and lengths are held in default `integer`, range-checked, and encoded by hand. The non-standard `-funsigned` is not used. |
| Linking | libc | libc | `ws2_32` (`iphlpapi` for `if_nametoindex`) | fpm `platform.windows.build.link` (F4) |

The preprocessor is used in exactly **two** Fortran files, `sf_platform.F90` and `sf_c_api.F90`. Both key only on `SF_LINUX`, `SF_MACOS`, `SF_FREEBSD` and `SF_WINDOWS`. Every other source file is plain `.f90`. fpm is the only supported build system. If none of the macros is defined (for example, a hand-written makefile that forgot one), the build fails with `#error`.

---

## 5. Architecture

### 5.1 Source layout

```
src/
  socket_fortran.f90       umbrella module: `use socket_fortran` re-exports the public API
  sf_kinds.f90             dp, int8/16/32/64, sock_handle_kind (re-exported from platform)
  sf_platform.F90          [cpp] picks one platform/*.inc: constants, kinds, bind(c) struct types
  platform/
    linux.inc
    macos.inc
    freebsd.inc
    windows.inc
  sf_c_api.F90             [cpp] raw bind(c) interfaces: socket, bind, … (POSIX vs Winsock)
  sf_shim.c                the C budget (§3); empty on Windows
  sf_cstrings.f90          Fortran <-> NUL-terminated C string helpers (Phase 2)
  sf_errors.f90            socket_error_type, portable error codes, errno/WSA mapping, messages
  sf_sockaddr.f90          sockaddr_type: IPv4/IPv6/Unix encode/decode, parse, format, compare
  sf_resolver.f90          getaddrinfo/getnameinfo/gethostname/getfqdn, addrinfo_type
  sf_socket.f90            socket_type and its type-bound procedures (core)
  sf_options.f90           linger_type, ip_mreq/ipv6_mreq builders, if_nametoindex/if_indextoname
  sf_selector.f90          selector_type (poll; select on Windows)
  sf_stream.f90            socket_stream_type: buffered read_line / read_until / read_exact / write
  sf_bytes.f90             network byte-order pack/unpack for int16/32/64, real32/64
  sf_helpers.f90           create_connection, create_server, socketpair, has_ipv6, ...
  sf_http.f90              http_server_type, http_request_type: the HTTP/1.1 server subset (§6.7)
  socket_fortran_http.f90  `use socket_fortran_http`: the HTTP server's public API (not in the umbrella)
test/                      test-drive suites (§8)
example/                   runnable examples (§9)
tools/abi_check/           dev-only C dumper + compare script (§8.3); not part of the library
docs/                      FORD project file and pages
.github/workflows/ci.yml
```

Dependencies only point downward: `kinds → platform → c_api → errors/cstrings → sockaddr → resolver/options → socket → selector/stream/helpers → umbrella`. `sf_http` sits on top of `socket`, `selector`, `stream` and `helpers`; only `socket_fortran_http` uses it. (`socket` uses the resolver for `bind`, `connect` and `sendto` with host names.)

### 5.2 Main public types

All public types use the `_type` suffix. Components are documented with `!!` like arguments (§5.3).

```fortran
type, public :: sockaddr_type
  !! A socket address (IPv4, IPv6 or Unix), stored as the encoded OS
  !! `sockaddr` bytes. A plain value type: safe to copy.
  integer(int8) :: raw(128) = 0_int8   !! encoded OS sockaddr (sized like `sockaddr_storage`)
  integer(c_int) :: len = 0            !! number of meaningful bytes in `raw`
contains
  procedure :: family, host, port, flowinfo, scope_id, path, to_string, is_loopback  ! ...
end type sockaddr_type

type, public :: socket_type
  !! An OS socket handle. Copying a `socket_type` aliases the same OS socket;
  !! call `close` exactly once (it is idempotent).
  integer(sock_handle_kind) :: fd = INVALID_HANDLE   !! OS handle (`int` on POSIX, `SOCKET` on Windows)
  integer :: family = 0                              !! address family, e.g. `AF_INET6`
  integer :: socktype = 0                            !! socket type, e.g. `SOCK_STREAM`
  integer :: proto = 0                               !! protocol number, usually 0
  real(dp) :: timeout = -1.0_dp                      !! <0 blocking (Python `None`), 0 non-blocking, >0 seconds
contains
  procedure :: bind, listen, accept, connect, connect_ex
  procedure :: send, sendall, sendto, recv, recv_into, recvfrom, recvfrom_into
  procedure :: shutdown, close, detach, fileno, is_open
  procedure :: getsockname, getpeername
  procedure :: settimeout, gettimeout, setblocking, getblocking
  generic   :: setsockopt => ..., getsockopt => ...  ! logical / integer / linger_type / raw bytes
end type socket_type

type, public :: addrinfo_type
  !! One `getaddrinfo` result. A Fortran-owned copy; the C list is freed immediately.
  integer :: family = 0                      !! address family
  integer :: socktype = 0                    !! socket type
  integer :: proto = 0                       !! protocol number
  character(:), allocatable :: canonname     !! canonical name (only with `AI_CANONNAME`)
  type(sockaddr_type) :: addr                !! the resolved address
end type addrinfo_type

type, public :: socket_error_type
  !! Status of a socket-fortran call (see §6.3).
  integer :: code = SF_OK                    !! portable error code, e.g. `SF_ECONNREFUSED`
  integer :: sys_code = 0                    !! raw errno / WSA / EAI value from the OS
  integer :: kind = SF_KIND_NONE             !! category: os, gai, timeout, closed, invalid_arg or eof
  character(:), allocatable :: message       !! e.g. "connect to 127.0.0.1:9: Connection refused"
contains
  procedure :: ok, is_timeout, is_would_block, is_closed, is_eof
end type socket_error_type

type, public :: selector_type
  !! Readiness multiplexer over `poll` (`select` on Windows) (Python `selectors.DefaultSelector`).
contains
  procedure :: register, unregister, modify, select, get_key, get_keys, count, close
end type selector_type

type, public :: socket_stream_type
  !! Buffered I/O over a `socket_type` (Python `socket.makefile`).
  type(socket_type) :: sock   !! the socket, moved in by `socket_stream` (options, timeouts)
contains
  procedure :: read_line, read_until, read_exact, read_available, write, flush, close, is_open, buffered
end type socket_stream_type
```

**Resource management.** `socket_type` has **no finalizer**. A Fortran intrinsic assignment copies the handle, and a final procedure would close the socket under the other copy's feet. Finalization behavior also still differs between compilers. Users call `close()`. `close()` is idempotent and resets `fd` to invalid, so a double close is harmless. This choice is documented prominently, and could be revisited after 1.0 with a move-only wrapper.

**Data arguments.** Every I/O procedure has generic specifics for `character(len=*)` and `integer(int8), dimension(:)`. `sf_bytes` turns numeric data into network-order bytes (`pack_network`, `unpack_network`), which covers binary protocols portably. For zero-copy sending of any other contiguous array in host byte order, `c_f_pointer(c_loc(x), bytes, [nbytes])` views it as an `int8` array; no separate pointer API is needed.

### 5.3 Coding and documentation standards

These are requirements, not guidelines. CI enforces them where it can.

**Documentation (FORD style)**

1. **Every procedure has a docstring.** This covers subroutines, functions, module procedures, type-bound implementations, internal procedures, `bind(c)` interface bodies, and test and example procedures. The docstring is one or more `!!` lines directly after the `subroutine`/`function` statement. It says what the procedure does and, where relevant, the Python equivalent, platform notes and error behavior.
2. **Every dummy argument has an inline `!!` docstring** on its declaration line. Function results do too. To make this possible, each dummy argument is declared on **its own line**; `integer, intent(in) :: a, b` is not allowed for dummy arguments.
3. Every module, derived type, type component, type-bound procedure binding, public constant and program also has a `!!` docstring.
4. The two C shim functions in `sf_shim.c` get Doxygen-style `/** ... */` comments.

Example of the required style:

```fortran
subroutine connect_host(me, host, port, err)
    !! Connect to `host`:`port` (Python `socket.connect((host, port))`).
    !! The host is resolved with `getaddrinfo` and each returned address is
    !! tried in order until one succeeds. Honors the socket's timeout.
    class(socket_type), intent(inout) :: me                  !! the socket to connect
    character(len=*), intent(in) :: host                     !! host name or numeric IPv4/IPv6 address
    integer, intent(in) :: port                              !! port number, 0-65535
    type(socket_error_type), intent(out), optional :: err    !! error status; if absent, an error calls `error stop`
    ...
end subroutine connect_host
```

Enforcement:
- `tools/doc_lint.py`, run as `pixi run doc-lint` in CI, fails the build when:
  - a procedure statement is not followed by a `!!` line
  - a dummy argument or function result declaration has no trailing `!!`
  - a dummy argument declaration lists more than one entity
  - a derived-type component or type-bound binding has no inline `!!`
  - a line is longer than 132 characters
- FORD is not a gate: its warnings are mostly noise (F10).

**No reliance on short-circuit evaluation**

Fortran does **not** guarantee short-circuit evaluation of `.and.`/`.or.`. A compiler may evaluate both operands, in either order. Code must never depend on the left operand to guard the right one. This applies to `if`, `do while`, `merge` and any logical expression. Forbidden patterns include:

```fortran
if (present(err) .and. err%code /= SF_OK) ...    ! err may be referenced while absent
if (allocated(buf) .and. len(buf) > 0) ...       ! may reference unallocated buf
if (i <= n .and. a(i) == x) ...                  ! may index out of bounds
if (c_associated(p) .and. ...) ...               ! may dereference a null pointer
```

Use nested `if` blocks or an intermediate logical instead:

```fortran
if (present(err)) then
    if (err%code /= SF_OK) return
end if
```

The `present(err)` checks are centralized in a few helpers in `sf_errors`, such as `raise(err, code, msg)`, which fills `err` or calls `error stop`. That keeps this pattern out of most library code. `doc_lint.py` also flags any line that combines `.and.`/`.or.` with `present(`, `allocated(`, `associated(` or `c_associated(`.

**Other rules**
- `implicit none` everywhere (also forced by fpm), and an explicit `intent` on every dummy argument.
- Modules are `private` by default; public entities are listed explicitly.
- Fortran 2018 only; no compiler extensions (no `-funsigned`, no `!DEC$`/`!GCC$` attributes).
- Every `c_f_pointer` and every C buffer length is checked or bounded where it is used.

---

## 6. Public API: mapping from Python

The names match Python where possible, so Python's documentation and the large body of socket tutorials carry over. Fortran differences:
- Results come back through `intent(out)` arguments.
- Errors come back through an optional `err` (§6.3).
- Python's `(host, port)` tuples become `host, port` argument pairs or a `sockaddr_type`.

### 6.1 Socket object

| Python | socket-fortran | Notes |
|---|---|---|
| `socket.socket(family, type, proto)` | `call socket(s, family, socktype [, proto, err])` | |
| `s.bind(addr)` | `call s%bind(host, port)` / `call s%bind(addr)` | `host=""` means any address |
| `s.listen(backlog)` | `call s%listen([backlog])` | default `SOMAXCONN` |
| `s.accept()` | `call s%accept(conn [, peer, err])` | the new socket gets the default timeout, not the listener's, as in Python |
| `s.connect(addr)` | `call s%connect(host, port)` / `call s%connect(addr)` | a host name is resolved in the socket's family and the first address is used, as in Python; `create_connection` tries every address |
| `s.connect_ex(addr)` | `rc = s%connect_ex(addr)` | returns the portable code instead of raising an error |
| `s.send(data)` | `call s%send(data, nsent)` | |
| `s.sendall(data)` | `call s%sendall(data)` | loops; the timeout covers the whole call. Also takes a contiguous `int32`, `int64`, `real32` or `real64` array of any rank, sent as its bytes in memory without a copy |
| `s.sendto(data, addr)` | `call s%sendto(data, addr)` / `(data, host, port)` | |
| `s.recv(bufsize)` | `call s%recv(data, bufsize)` | `data` is `character(:), allocatable` or `int8(:)`; length 0 means EOF |
| `s.recv_into(buf)` | `call s%recv_into(buf, nbytes)` | no allocation |
| `s.recvfrom(bufsize)` | `call s%recvfrom(data, bufsize, addr)` | |
| `s.recvfrom_into(buf)` | `call s%recvfrom_into(buf, nbytes, addr)` | |
| `s.shutdown(how)` | `call s%shutdown(SHUT_RD/SHUT_WR/SHUT_RDWR)` | |
| `s.close()` / `s.detach()` / `s.fileno()` | `call s%close()` / `fd = s%detach()` / `fd = s%fileno()` | |
| `s.getsockname()` / `getpeername()` | `call s%getsockname(addr)` / `call s%getpeername(addr)` | subroutines, so they can take `err` |
| `s.settimeout(t)` / `gettimeout()` | `call s%settimeout(5.0_dp)` / `t = s%gettimeout()` | `SF_BLOCKING` (−1) means None |
| `s.setblocking(flag)` / `getblocking()` | same names | |
| `s.setsockopt(level, opt, value)` | `call s%setsockopt(SOL_SOCKET, SO_REUSEADDR, .true.)` | generic over logical, integer, `linger_type` and bytes |
| `s.getsockopt(level, opt[, buflen])` | `call s%getsockopt(level, opt, value)` / `(level, opt, bytes, buflen)` | `value` is an integer, logical or `linger_type`; support per OS in `docs/options.md` |
| (no Python equivalent) | `call s%join_group(group [, interface])`, `s%leave_group`, `s%set_multicast_interface(interface)` | multicast shortcuts; Python's `setsockopt` with packed `ip_mreq` bytes also works (`make_ip_mreq`, `make_ipv6_mreq`) |
| `s.family/type/proto` | components `s%family`, `s%socktype`, `s%proto` | `type` is avoided as a name: it is a Fortran keyword |
| `s.makefile()` | `call socket_stream(stream, s [, bufsize])` | moves `s` into `stream%sock`; §6.5 |

### 6.2 Module-level procedures

| Python | socket-fortran |
|---|---|
| `create_connection((host, port), timeout, source_address)` | `call create_connection(s, host, port [, timeout, source_addr, err])` |
| `create_server(addr, family, backlog, reuse_port, dualstack_ipv6)` | `call create_server(s, host, port [, family, backlog, reuse_port, dualstack_ipv6, err])` |
| `socketpair()` | `call socketpair(a, b [, family, socktype, proto, err])` (emulated on Windows) |
| `getaddrinfo(host, port, family, type, proto, flags)` | `call getaddrinfo(results, host, service [, family, type, proto, flags, err])` returning `addrinfo_type(:)` |
| `getnameinfo(sockaddr, flags)` | `call getnameinfo(addr, host, service [, flags, err])` |
| `gethostname()` / `getfqdn()` / `gethostbyname()` | `gethostname()` / `getfqdn([name])` / `gethostbyname(name)` (IPv4 convenience) |
| `inet_pton` / `inet_ntop` / `inet_aton` / `inet_ntoa` | same names; byte arrays ⇄ strings |
| `htons/ntohs/htonl/ntohl` | same names (pure Fortran, for users building their own protocols) |
| `struct.pack("!…")` / `struct.unpack("!…")` | `bytes = pack_network(x)` / `call unpack_network(bytes, x)` for `int16`, `int32`, `int64`, `real32`, `real64` scalars and arrays |
| `has_ipv6` / `has_dualstack_ipv6()` | `has_ipv6()` / `has_dualstack_ipv6()`: functions, checked at run time |
| `getdefaulttimeout()` / `setdefaulttimeout()` | same names |
| `if_nametoindex` / `if_indextoname` | same names |
| `os.unlink(path)` for a Unix socket | `call remove_socket_file(path)` (a missing file is not an error) |
| `getservbyname` / `getservbyport` | same names (later phase; documented as not thread-safe) |
| `selectors.DefaultSelector` | `selector_type` with `register(sock, events [, data])`, `modify`, `unregister`, `select(ready [, timeout])`, `get_key`, `get_keys`, `count`, `close`; `EVENT_READ`, `EVENT_WRITE`. `data` is an integer (e.g. an index into the caller's table). |
| exceptions `OSError`/`timeout`/`gaierror` | `socket_error_type%kind`: `SF_KIND_OS`, `SF_KIND_TIMEOUT`, `SF_KIND_GAI` |

Constants keep their familiar names (`AF_INET`, `AF_INET6`, `AF_UNIX`, `SOCK_STREAM`, `SOCK_DGRAM`, `IPPROTO_TCP`, `SOL_SOCKET`, `SO_REUSEADDR`, `SO_REUSEPORT`, `SO_KEEPALIVE`, `SO_BROADCAST`, `SO_RCVBUF`, `SO_SNDBUF`, `SO_LINGER`, `TCP_NODELAY`, `IP_TTL`, `IP_MULTICAST_*`, `IPV6_V6ONLY`, `AI_*`, `NI_*`, `MSG_PEEK`, `MSG_WAITALL`, …). Each is a `parameter` with the value for the current platform. A constant the platform lacks (e.g. `SO_REUSEPORT` on Windows) is set to `SF_UNSUPPORTED` (−1), and passing it returns `SF_ENOTSUP` rather than undefined behavior.

### 6.3 Error handling

Every procedure that can fail takes `type(socket_error_type), intent(out), optional :: err`:

- **`err` present:** the call never stops the program. The caller checks `err%ok()`, `err%is_timeout()` and so on.
- **`err` absent:** an error calls `error stop` with a full message such as `"socket-fortran: connect to [::1]:8080: Connection refused (ECONNREFUSED)"`. The Python-style "raises unless handled" default fits scripts and examples.

`err%code` is a **portable** enum, so the same check works on every OS (`err%code == SF_ECONNREFUSED`). The `errno`/`WSA*`/`EAI_*` → enum tables live in `sf_errors`. `err%sys_code` keeps the raw value.

### 6.4 Timeouts and blocking (Python semantics)

- `timeout < 0` (default; `SF_BLOCKING`): blocking OS calls.
- `timeout == 0`: the OS socket is non-blocking, and operations that would block return `SF_EWOULDBLOCK`.
- `timeout > 0`: the OS socket is non-blocking internally. Each operation tries, and on would-block waits with `poll` (`select` on Windows) for the time left, then retries. Expiry gives `SF_KIND_TIMEOUT`. `connect` checks `SO_ERROR` after the wait.
- `setdefaulttimeout` applies to sockets created afterwards.

### 6.5 Buffered stream (`socket_stream_type`)

`call socket_stream(stream, s [, bufsize, err])` moves the socket into the stream (`s` is left closed), so only one variable holds the OS handle. Options and timeouts go through `stream%sock`. It has read and write buffers:
- `read_line(line [, eof, max_len, err])` returns a line without its `LF` or `CRLF`
- `read_until(data, delim [, eof, max_len, err])` returns the data before `delim`
- `read_exact(data, n [, eof, err])`, into a string or an `int8` array; `read_exact(array [, eof, err])` fills a contiguous `int32`, `int64`, `real32` or `real64` array of any rank (or a scalar) with its size in bytes, in native byte order, receiving straight into it (a timeout puts the bytes received back into the buffer)
- `read_available(data [, max_bytes, err])`: the buffered data, or one `recv` (Python `read1`)
- `write(data)` plus `flush()`; `close()` flushes, then closes the socket
- `buffered()`: received bytes not yet read (a selector does not see them)

End of stream: with the optional `eof` argument, a stream that ends before an item starts sets `eof`; without it, that is an error with the portable code `SF_EOF` (kind `SF_KIND_EOF`, `err%is_eof()`). A stream that ends inside `read_exact` is always `SF_EOF`, and `data` holds the partial bytes. `max_len` bounds a line or record (`SF_EMSGSIZE`), so a peer cannot make the buffer grow without limit. The socket's timeout applies to each `recv`/`send`; after a timeout the data received so far stays buffered.

This makes text protocols (SMTP-, Redis- or HTTP-style) and length-prefixed binary framing easy to write.

### 6.7 HTTP server (`socket_fortran_http`)

Added on 2026-12-18 (§12, decision 9). This is an HTTP/1.1 server subset for a program (typically a simulation) that serves a browser or scripts on the same machine, for dashboards, controls and job APIs. It is a separate module: programs `use socket_fortran_http`, and the umbrella `socket_fortran` does not export it. It is pure Fortran on top of `socket_type`, `selector_type` and `socket_stream_type`, with no new C.

**A polling API.** The server never calls back into the program. The program calls `serve` from its own loop. Complete requests wait in a queue; the program takes them with `next_request` and answers each one, at once or later. Handlers are ordinary code in the program, so they can use its variables directly:

```fortran
use socket_fortran, only: dp
use socket_fortran_http
type(http_server_type) :: http
type(http_request_type) :: req

call http%listen("127.0.0.1", 8080)
do
    call advance()                          ! one step of the simulation
    call http%serve(0.0_dp)                 ! network I/O; never waits
    do while (http%next_request(req))
        select case (req%path)
        case ("/status")
            call http%reply(req, status_json(), content_type="application/json")
        case ("/run")
            call req%get_param("steps", steps)   ! unchanged if absent
            call start_run(steps)
            call http%reply(req, '{"started":true}', status=202, content_type="application/json")
        case ("/events")
            call http%start_events(req)
        case default
            call http%reply(req, "not found", status=404)
        end select
    end do
    call http%send_event(progress_json())   ! to every /events subscriber
end do
```

**`http_server_type`:**
- `listen(host, port [, backlog, err])`, `port()`, `close()`
- `serve(timeout [, err])`
- `next_request(req)`, a logical function
- `reply(req, body [, status, content_type, headers, err])`
- `start_events(req [, retry, err])`
- `send_event(data [, event, id, path, to])`
- `subscribers([path])`

Its limits are public components with defaults:
- `max_body`: 1 MiB
- `max_line`: 8 KiB
- `max_headers`: 100
- `max_connections`: 256
- `max_backlog`: 4 MiB, the queued output allowed for one event subscriber

**`http_request_type`:**
- fields: `method`, `target`, `path` (percent-decoded), `query`, `version`, `body`, `peer`, and `headers(:)`, each an `http_header_type` with a `name` and a `value`
- `header(name)`, case-insensitive
- `param(name [, default])`
- `get_param(name, value [, found, err])`, generic for `character`, `integer`, `real(dp)` and `logical`. It reads the query string and an `application/x-www-form-urlencoded` body. An absent parameter leaves `value` unchanged. A value that does not convert is an `SF_EINVAL` error, so a program should pass `err` and answer 400.

**How it behaves:**
- **`serve(timeout)`** accepts connections, reads and parses requests, and sends replies for up to `timeout` seconds. It returns early once a request is waiting. `serve(0.0_dp)` does what can be done now and returns; this is the call to put between simulation steps.
- **Late replies.** A request can be answered later. This is the job pattern: reply 202 with a job id, then report progress through events. While a request waits for its reply, its connection is not read.
- **Clients that have gone.** A reply to a client that has disconnected is dropped silently, because a browser closing a tab must never stop the program. Replying twice to one request is an error (`SF_EINVAL`).
- **Send queues.** Replies go into a queue for each connection and are sent as the socket takes them, so a large reply or a slow client never blocks the program. An event subscriber whose queue grows past `max_backlog` is dropped; browsers reconnect on their own.
- **Server-Sent Events.** `start_events` answers a request with a `text/event-stream` that stays open. `send_event` sends to every subscriber, to the subscribers of one `path`, or to one subscriber (`to=req`). Data with several lines is split into several `data:` lines.

**HTTP that the module handles:**
- the request line and headers, within `max_line` and `max_headers`
- request bodies with `Content-Length`, within `max_body`
- keep-alive for HTTP/1.1, with pipelined requests answered in order
- `Connection: close`, and HTTP/1.0, which is closed after the reply
- `Expect: 100-continue`
- `HEAD` (the headers only)
- no body for 204 and 304
- a `Date` header in UTC

Bad requests get an automatic error reply and are closed, and the program never sees them:
- 400 for a malformed request
- 413 for a body over `max_body`
- 431 for headers over `max_line` or `max_headers`
- 501 for a request with `Transfer-Encoding`
- 505 for a version that is not HTTP/1.x

**Not in scope:**
- TLS: put a reverse proxy in front, or use the TLS companion package when it exists
- chunked request bodies
- JSON parsing: the program parses `req%body` itself, for example with json-fortran
- HTTP/2 and WebSocket
- idle timeouts for keep-alive connections
- sharing a selector that the program owns

Listen on 127.0.0.1 unless the program authenticates requests, because anyone who can reach the port can drive the program.

### 6.6 Example of the target API

```fortran
program echo_client
  use socket_fortran
  implicit none
  type(socket_type) :: s
  type(socket_error_type) :: err
  character(:), allocatable :: reply

  call create_connection(s, "localhost", 7000, timeout=5.0_dp, err=err)
  if (.not. err%ok()) error stop err%message
  call s%sendall("hello"//char(10))
  call s%recv(reply, 1024)
  print '(a)', reply
  call s%close()
end program
```

```fortran
program echo_server
  use socket_fortran
  implicit none
  type(socket_type) :: srv, conn
  type(sockaddr_type) :: peer
  character(4096) :: buf
  integer :: n

  call create_server(srv, "", 7000, dualstack_ipv6=has_dualstack_ipv6())
  do
    call srv%accept(conn, peer)
    print '(a)', "connection from "//peer%to_string()
    do
      call conn%recv_into(buf, n)
      if (n == 0) exit
      call conn%sendall(buf(1:n))
    end do
    call conn%close()
  end do
end program
```

---

## 7. Tooling

### 7.1 pixi (`pixi.toml`)

The file itself is the reference; this is a summary.

- **Platforms:** osx-arm64, linux-64, win-64. All environments are locked for all of them in `pixi.lock`.
- **Common dependencies:** fpm 0.14 and Python (for the scripts in `tools/`).
- **Environments**, one per compiler. Each sets `FPM_FC`, plus `FPM_CC` for the C shim.

  | Environment | Fortran | C | Platforms |
  |---|---|---|---|
  | `default` | gfortran 16.2 | gcc | all |
  | `ifx` | ifx 2026.2 | gcc (Linux), clang-cl (Windows) | linux-64, win-64 |

  `default` also contains the dev tools (fprettify, FORD). The `flang` and `lfortran` environments and the linux-aarch64 platform were removed on 2026-12-17 (§12, decision 8). The fpm flags for flang and LFortran stay in `fpm.toml`.
- **Tasks:**

  | Task | Does |
  |---|---|
  | `build` | library and all examples (`fpm build` builds examples too) |
  | `test` | tests with default flags |
  | `test-dev` | tests with the strict `dev` profile |
  | `doc-lint` | §5.3 rules |
  | `fmt`, `fmt-check` | formatting |
  | `abi-check` | §8.3 |
  | `docs` | FORD output into `build/docs` (runs `graphviz-setup` first) |
  | `ci` | `fmt-check`, `doc-lint`, `build`, `test-dev`, `abi-check` |

  `interop` is added in Phase 1.

Usage: `pixi run test` (gfortran), `pixi run -e ifx test`.

### 7.2 fpm (`fpm.toml`)

- **Implicit typing and implicit externals are off.** The library lives in `src/`, the platform tables in `src/platform/` (an `include-dir`), tests in `test/` and examples in `example/`. There are no app executables.
- **The `platform` feature** defines `SF_LINUX`, `SF_MACOS`, `SF_FREEBSD` or `SF_WINDOWS`, links `ws2_32` on Windows, and adds `--realloc-lhs-arrays` for LFortran (needed for standard reallocation on assignment). It is in the `default` profile, so it applies with no flags, including when socket-fortran is a **dependency** of another fpm project (verified in Phase 0).
- **The `strict` feature** holds per-compiler warning and checking flags:
  - gfortran: `-std=f2018 -Wall -Wextra -Werror -fcheck=all …`, with `-Wno-maybe-uninitialized` (false positives in test-drive)
  - ifx: `-stand f18 -warn all -check all,nouninit` on Linux; `/stand:f18 /warn:all /check:all` on Windows (F21)
  - flang: `-pedantic`
- **The `dev` profile** is `platform` + `strict`.
- **Caveat:** an explicit `--features X` replaces the default profile, so it must include `platform`.
- **test-drive** `v0.6.1` is a git dev-dependency.

### 7.3 CI (`.github/workflows/ci.yml`, `prefix-dev/setup-pixi`)

CI covers 64-bit macOS, Linux and Windows only (decided 2026-12-17):

| Runner | gfortran | ifx |
|---|---|---|
| ubuntu-latest (x86-64) | ✅ | — |
| macos-latest (arm64) | ✅ | — |
| windows-latest (x64) | ✅ | ✅ |

Every cell builds the library and examples and runs the tests twice, with `test-dev` and with `test`. The gfortran cells also run `abi-check`. Not in CI: Linux aarch64, FreeBSD, ifx on Linux, flang and LFortran. The FreeBSD table, the Linux `ifx` environment and the fpm flags for flang and LFortran stay, but nothing checks them automatically. `fmt-check`, `doc-lint` and `docs` run once, in a separate `lint` job on Linux. A push to master also publishes the FORD output (`build/docs`) to the `gh-pages` branch, for GitHub Pages. The Linux gfortran cell also runs the tests in the `coverage` environment (a debug build with `--coverage`, Fortran and C) and uploads gcovr's report of `src/` to Codecov (`CODECOV_TOKEN` secret; an upload failure does not fail CI).

---

## 8. Testing strategy

Uses [test-drive](https://github.com/fortran-lang/test-drive). All tests run in a **single process over loopback** on ephemeral ports (bind to port 0, then `getsockname`). They are deterministic and need no network, threads or child processes. Client and server ends are driven from one thread using non-blocking sockets, `socketpair` or the selector.

### 8.1 Unit and integration suites

| Suite | Covers |
|---|---|
| `test_sockaddr` | IPv4/IPv6/Unix encode→decode round trips; `to_string` (`1.2.3.4:80`, `[::1]:80`, `[fe80::1%3]:80`); invalid input; equality; port range checks |
| `test_inet` | `inet_pton`/`ntop` round trips against RFC 5952 vectors; `htons` and the other byte-order helpers; `pack_network` against `struct` vectors, `unpack_network` round trips for every kind and too-short input |
| `test_resolver` | `localhost`, numeric hosts, `AI_PASSIVE`, `NI_NUMERICHOST`, an unknown host gives `SF_KIND_GAI`. External names run only if `SF_NETWORK_TESTS=1`. |
| `test_tcp` | listen/connect/accept; echo; `sendall` of a payload larger than the socket buffer (8 MiB, interleaved through the selector); EOF; `shutdown(SHUT_WR)` half-close; `getpeername` |
| `test_udp` | `sendto`/`recvfrom` on IPv4 and IPv6; `recv` with a buffer smaller than the datagram; connected UDP; `SO_BROADCAST` (refused with `SF_EACCES` without it) |
| `test_ipv6` | IPv6 loopback; `IPV6_V6ONLY` on and off; dual-stack server reached by an IPv4 client. Skipped if `.not. has_ipv6`. |
| `test_unix` | Unix addresses; stream echo with `getsockname`/`getpeername` paths; datagram sockets with the sender's path (Windows: `socket` fails); the Linux abstract namespace; empty, too-long and wrong-family paths; `SF_EADDRINUSE` until `remove_socket_file`; connecting to a missing path |
| `test_timeouts` | `settimeout`/`setblocking` round trips; `recv` on an idle socket times out within the tolerance; `accept` timeout; `settimeout(0)` gives would-block; non-blocking `connect` finished through the selector; `connect_ex` to a refused port with a timeout; `sendall` timeout over the whole call; default timeout for `socket`, `accept` and `create_connection` |
| `test_options` | set/get round trips of logical, integer, `linger_type` and byte options (socket, TCP keep-alive, buffer sizes, IPv4, IPv6, multicast); read-only `SO_TYPE`/`SO_ACCEPTCONN`; an unsupported option returns `SF_ENOTSUP`; `make_ip_mreq`/`make_ipv6_mreq` layouts; `if_nametoindex`/`if_indextoname` on loopback |
| `test_multicast` | IPv4 and IPv6 multicast over loopback: join, send with loop-back, receive, leave; membership errors |
| `test_selector` | register/modify/unregister and their errors; read and write readiness; a listener is readable when a client waits; EOF is readable; timeout; empty selector; 100 concurrent loopback connections (the macOS default limit is 256 descriptors; the 200-client case is in the interop suite); an 8 MiB non-blocking transfer |
| `test_stream` | moving the socket in, and creation errors; `read_line` across packet boundaries and across a timeout; `CRLF` handling; `read_exact` with short reads; EOF mid-line and mid-record (`eof`, `SF_EOF`); `read_until` with a delimiter split between reads; `max_len`; `read_available`; write buffering; binary records with `pack_network`; `close`; typed arrays (rank 0 to 2, a column, an empty array) through `sendall` and `read_exact`; non-contiguous sections refused; `SF_EOF` partway through an array; a timeout partway keeps the received bytes |
| `test_errors` | each portable code maps from the platform code; messages are non-empty. The `error stop` path is `test/check_error_stop.f90`, a separate test program that runs itself with the argument `child`, where `socket` fails without `err`, and expects a non-zero exit status and the library's message |
| `test_socketpair` | native (`AF_UNIX`, stream and datagram) and emulated (`AF_INET`, `AF_INET6`) pairs; default timeout; invalid arguments |
| `test_http` | requests over loopback from raw sockets in the same thread. Covers: request line, headers, query and form parameters and percent-decoding; typed `get_param`; bodies split across reads; keep-alive and pipelining; HTTP/1.0; `HEAD`; 204; `Expect: 100-continue`; the automatic 400, 413, 431, 501 and 505 replies; late replies, a reply after the client has gone, and a second reply; a reply larger than the socket buffers; Server-Sent Events to all, by path and to one subscriber; dropping a departed subscriber; `close`; `listen` errors; `HEAD` of an event stream; absolute-form and `*` targets; parameters without a value; `Connection` token lists; more connections than the first table holds; every reason phrase; a body cut short |
| `test_edges` | argument checks and error paths the other suites do not reach, and the less used overloads: `create_connection` with a source address; the `int8` forms of `send`, `recv`, `sendto` and `recvfrom`; empty sends, datagrams and receive buffers; `bufsize`, `buflen`, `how`, port, scope id, flow information and interface checks; `<broadcast>` on IPv6; an unnamed Unix address; `select` without a timeout |

### 8.2 Python interop (`pixi run interop`)

`test/interop/run_interop.py` uses Python's own `socket` module as the reference implementation. It runs:
- a Python echo server against the Fortran example client, and the reverse
- a UDP round trip
- an IPv6 round trip
- `http_get` against Python's `http.server` (Phase 2)
- `resolve localhost` against `socket.getaddrinfo` (Phase 2)
- `selector_chat_server` with 200 Python clients connected at once (Phase 3)
- a Unix socket round trip, both ways (Phase 4; where Python has `AF_UNIX`, so not on Windows)
- multicast over loopback, both ways (Phase 4)
- `binary_protocol`: framed big-endian `real64` records packed with Python's `struct`, both ways, over IPv4 and IPv6, to check byte order and framing (Phase 5)
- `http_get` against a raw Python server that sends a chunked body, and a body that ends at close, in 7-byte pieces (Phase 5)
- `udp_broadcast_discovery`, both ways, sent to 127.0.0.1 (Phase 5)
- the `sim_dashboard` demo (§9): its page, `/plot.svg`, `/status`, a 404 and the controls (pause stops the frames, resume, a bad preset gets 400, `GET /pause` gets 405) with `http.client`, then its event stream to the final event, while three connections stay open: a stalled request, an event subscriber that never reads, and a reader of the plot that waits before reading in small pieces (Phase 5)

- `http_job_server` (§6.7) through `http.client` and `urllib`. Covers: the page; jobs started with a form `POST` and a query string; polling a job to its result; progress events; 400, 404 and 405; several requests on one keep-alive connection; `HEAD`; and the `Date` header compared with the clock (Phase 5b)

This checks real wire compatibility with an independent implementation.

### 8.3 ABI verification (`pixi run abi-check`)

This is the safety net for the "Fortran tables" approach.

1. `tools/abi_check/abi_dump.c` is compiled with the pixi C compiler. It prints `NAME=value` for every constant the library defines, plus `sizeof` and `offsetof` for `sockaddr_in`, `sockaddr_in6`, `sockaddr_un`, `addrinfo`, `pollfd` (and `nfds_t`; on Windows the `fd_set` header and `timeval`), `linger`, `ip_mreq` and `ipv6_mreq`.
2. `example/abi_dump.f90` prints the same names from `sf_platform`. It uses `c_sizeof` and `c_loc` differences for offsets.
3. `compare.py` diffs the two outputs, and CI fails on any mismatch.

This catches a wrong constant on any OS the moment that OS's CI runs. The tool can also generate the first draft of a new `platform/*.inc` when porting to another OS.

### 8.4 Additional quality checks

- gfortran `-fsanitize=address,undefined` job on Linux.
- `valgrind` run of the test suite on Linux, weekly.
- Compiler warnings treated as errors in the `dev` profile.

---

## 9. Examples (`example/`)

All examples are built in CI.

1. `tcp_echo_server` and `tcp_echo_client` (Phase 1)
2. `udp_echo_server` and `udp_echo_client` (Phase 1), `udp_broadcast_discovery` (Phase 5)
3. `multicast_sender` and `multicast_receiver` (Phase 4)
4. `selector_chat_server` (Phase 3): many clients on one thread
5. `http_get` (Phase 2): plain HTTP/1.1 with `create_connection`; Phase 5 moved it to `socket_stream_type` (`read_line`, `Content-Length`, chunked bodies)
6. `unix_socket_ipc` (Phase 4): echo server and client over a Unix socket
7. `timeout_demo` (Phase 3): timeout, non-blocking and selector waits side by side
8. `resolve` (Phase 2): a `getaddrinfo` CLI, similar to `getent ahosts`
9. `binary_protocol` (Phase 5): length-prefixed records of `real64` arrays (scientific-data use case)
10. `port_check` (Phase 3): `create_connection` with a timeout over a list of ports; open, closed or timed out
11. `sim_dashboard` (Phase 5), in `demo/sim_dashboard/`: a running simulation that serves a live dashboard to a browser on the same machine. The model is Gray-Scott reaction-diffusion. The server provides:
    - an HTML page
    - the plot, drawn as SVG by fplotlib, at `/plot.svg`
    - `/status` as JSON
    - Server-Sent Events

    Everything is non-blocking through the selector, and replies go out through a queue for each connection.

    The demo is a separate fpm package (`pixi run dashboard`), with dependencies on socket-fortran by path and on [fplotlib](https://github.com/fortran-lang/fplotlib). It is separate because fpm also compiles dev-dependencies under `fpm test --profile dev`, and fplotlib fails the strict flags (`-std=f2018 -Werror`: more than 255 continuation lines, unused variables). The interop runner builds it, so CI builds fplotlib on every cell, including Windows with ifx, which fplotlib's own CI does not cover.
12. `http_job_server` (Phase 5b): a browser interface to a computation, built on `socket_fortran_http`. Pressing a button starts a job (a Monte Carlo estimate of pi, in chunks between `serve` calls), progress arrives as events, and the result comes back as JSON. It shows the polling API, late replies and the job pattern.

---

## 10. Phased roadmap

Each phase ends with a green CI matrix, including `doc-lint`, and a tagged pre-release. Code is documented as it is written, not afterwards.

### Phase 0: foundations and prototypes

**Status (2026-12-17): done.** CI passes on Linux and macOS with gfortran and on Windows with gfortran. The Windows ifx job also passed, but it built nothing (F19), so ifx on Windows is first really tested in Phase 1. LFortran also passed locally on macOS.

- [x] Repo housekeeping:
  - `LICENSE` heading fixed
  - `fpm.toml` metadata and license set to BSD-3-Clause
  - real `README`
  - `.editorconfig` and `CONTRIBUTING.md` added
- [x] pixi: all platforms and environments (§7.1). fpm: features and profiles (§7.2).
- [x] Platform layer:
  - `sf_platform.F90` with `#error` fallbacks (no macro, or more than one)
  - all four `platform/*.inc` tables (31 constants, verified against the headers on macOS)
  - `sf_c_api.F90`
  - `sf_shim.c`
  - a minimal `sf_errors`, `sf_socket` (`socket`, `close`, `is_open`, `fileno`) and the `socket_fortran` umbrella module
- [x] Tests: 9 smoke tests. They cover TCP, UDP and IPv6 open/close, idempotent close, non-blocking toggle through the shim, `errno` through the shim, invalid-argument errors, and OS error mapping.
- [x] Tools:
  - `tools/doc_lint.py` (§5.3), checked against a file of deliberate violations
  - `tools/fmt_check.py`
  - `tools/abi_check/` (C dump, Fortran dump in `example/abi_dump.f90`, compare script), checked by planting a wrong value
  - FORD config `docs/ford.md`
  - `.github/workflows/ci.yml`
- **Prototypes:**
  1. [x] fpm `include-dir` with `.inc` files: works with gfortran (all three OSes), ifx (Windows) and LFortran (macOS).
  2. [x] A dependency's `default` profile applies downstream (F13).
  3. [x] `FPM_CC` per compiler: gcc with gfortran; clang-cl with ifx on Windows (F15, F20; really built only from Phase 1 on, F19).
  4. [x] `ws2_32` linking with gfortran (MinGW) and ifx (MSVC).
- **Done when:** `pixi run ci` passes on every CI cell with one test that opens and closes a TCP socket.

### Phase 1: core sockets, addresses and errors

**Status (2026-12-17): done.** CI passes on Linux and macOS with gfortran and on Windows with gfortran and ifx. Each job runs the tests with strict and default flags and the 8 Python interop cases (TCP and UDP, IPv4 and IPv6, Fortran on each end). The gfortran jobs also run the ABI check against each OS's headers (77 constants). Getting Windows ifx to build for real took three fixes: F19 (quoted `FPM_FFLAGS`), F20 (clang-cl instead of `cl`) and F21 (MSVC-style strict flags).

- [x] `sf_errors`: 37 portable codes, each with a name and a description; table-driven mapping from 35 OS codes (`OS_E*` in every platform table); messages like `connect to 127.0.0.1:9: Connection refused (ECONNREFUSED)`; predicates `is_timeout`, `is_would_block`, `is_closed`.
- [x] `sf_sockaddr`: `sockaddr_type` (IPv4/IPv6 encode, decode, `to_string`, `==`), `make_sockaddr` (numeric hosts, `%scope`, flowinfo), `inet_pton`/`inet_ntop` (RFC 5952 output), `htons`/`ntohs`/`htonl`/`ntohl`.
- [x] `sf_socket` in blocking mode: `bind`, `listen`, `accept`, `connect`, `connect_ex`, `send`, `sendall`, `sendto`, `recv`, `recv_into`, `recvfrom`, `recvfrom_into`, `shutdown`, `getsockname`, `getpeername`, `detach`, `get_inheritable`/`set_inheritable`, integer `getsockopt`/`setsockopt`, `socket_init`/`socket_cleanup`. Every data operation has `character` and `int8` specifics; `bind`, `connect` and `sendto` also take a numeric host and a port.
- [x] Policies in `sf_c_api`: `EINTR` retry, non-inheritable sockets (`FD_CLOEXEC` / `HANDLE_FLAG_INHERIT`, set right after `socket` and `accept`), `SIGPIPE` suppression (F17), lazy `WSAStartup`.
- [x] Tests: `errors`, `sockaddr`, `inet`, `tcp`, `udp` suites (39 new tests; IPv6 tests skip when `::1` is unavailable).
- [x] ABI check: every constant used, plus `sockaddr_in`/`sockaddr_in6`/`sockaddr_storage` sizes and field offsets and the BSD length byte. Checked by planting a wrong offset.
- [x] Examples `tcp_echo_server`, `tcp_echo_client`, `udp_echo_server`, `udp_echo_client`; Python interop (`pixi run interop`, also in CI).
- **Changes from the original plan:**
  - Error text comes from the library's own table, not `strerror`/`FormatMessageA`. The messages are the same on every OS, need no C-string handling, and are testable.
  - `sf_cstrings` moves to Phase 2, where `getaddrinfo` first needs it.
  - Close-on-exec is set with `fcntl` right after `socket`/`accept` on every POSIX OS, not with `SOCK_CLOEXEC`. That is one code path instead of three; the only cost is a race with a concurrent `fork`+`exec` in another thread.
  - Host names are not resolved yet: `make_sockaddr`, `bind`, `connect` and `sendto` accept numeric addresses only (Phase 2).
  - `getsockname`/`getpeername` are subroutines (`call s%getsockname(addr [, err])`), so they can take `err`.
  - A blocking `connect` interrupted by a signal retries until the OS reports the result; Phase 3 replaces the retry with `poll`.
- **Done when:** the TCP and UDP echo examples run on all platforms, and Python interop passes for TCP and UDP.

### Phase 2: name resolution and convenience functions

**Status (2026-12-17): done.** CI passes on Linux and macOS with gfortran and on Windows with gfortran and ifx: 72 tests with strict and default flags (one more, a real DNS lookup, runs with `SF_NETWORK_TESTS=1`), the ABI check (115 constants on macOS, including the `addrinfo` layout), and 11 Python interop cases.

- [x] `sf_cstrings`: Fortran ⇄ NUL-terminated C strings; C strings are read only up to a bound.
- [x] `sf_resolver`: `getaddrinfo` (service name or integer port; results copied into `addrinfo_type` and the C list freed at once), `getnameinfo`, `gethostname`, `getfqdn`, `gethostbyname`. `c_addrinfo_type` is defined in each platform table (three layouts).
- [x] Resolver errors: 12 portable `SF_EAI_*` codes with their own text (the same on every OS), kind `SF_KIND_GAI`; `EAI_SYSTEM` is reported as the OS error behind it, as in Python (F22, F23).
- [x] `bind`, `connect`, `connect_ex` and `sendto` take host names (CPython's `setipaddr` rules: `""` is the wildcard, `"<broadcast>"` is 255.255.255.255, numeric addresses need no lookup, a name uses its first address).
- [x] `sf_helpers`: `create_connection` (every address, each with a new socket; optional source address), `create_server` (Python's option choices; `reuse_port`, `dualstack_ipv6`), `has_ipv6`, `has_dualstack_ipv6`.
- [x] New constants: `AI_*`, `NI_*`, `NI_MAXHOST`, `NI_MAXSERV`, `SO_REUSEPORT`, `IPV6_V6ONLY`, and the `EAI_*` codes, all in the ABI check with the `addrinfo` size and offsets.
- [x] Tests: `resolver` (17) and `ipv6` (5) suites, plus 2 for the resolver error table.
- [x] Examples `http_get` and `resolve`; the TCP echo examples now use `create_server` and `create_connection`. Interop: `http_get` against `http.server` (IPv4, IPv6) and `resolve localhost` against `socket.getaddrinfo`.
- **Changes from the original plan:**
  - `s%connect(host, port)` uses the first resolved address, as Python does, instead of trying every address. After a failed `connect` the state of a socket is unspecified on POSIX, so trying the next address on the same socket is not portable; `create_connection` tries each address with a new socket.
  - `has_ipv6` is a function checked at run time, not a constant.
  - `create_server` picks `AF_INET6` by itself for `dualstack_ipv6` or a numeric IPv6 host (Python requires `family=AF_INET6`). It does not use `SO_EXCLUSIVEADDRUSE` on Windows; like Python, it just leaves `SO_REUSEADDR` off there.
  - `create_connection` has no `timeout` argument yet: it arrives with timeouts in Phase 3.
  - `http_get` uses plain `recv` until `socket_stream_type` exists (Phase 5).
- **Done when:** `test_resolver` and `test_ipv6` pass, and `http_get` works against a local Python `http.server`.

### Phase 3: timeouts, non-blocking mode and the selector

**Status (2026-12-17): done.** CI passes on Linux and macOS with gfortran and on Windows with gfortran and ifx: 98 tests with strict and default flags (1 skipped without `SF_NETWORK_TESTS=1`), the ABI check (125 constants on macOS, including the `pollfd` layout) and 12 Python interop cases, one of them 200 chat clients. The first CI run failed only the `sendall` timeout test on Windows (F26).

- [x] `settimeout`, `gettimeout`, `setblocking`, `getblocking`, `getdefaulttimeout`, `setdefaulttimeout`. As in CPython, a socket with a timeout is non-blocking at the OS level: each operation is tried, and on would-block the socket is waited on for the time left (monotonic clock, `EINTR` retried) and the operation tried again. Expiry gives `SF_ETIMEDOUT` with `SF_KIND_TIMEOUT`. `sendall` has one deadline for the whole call.
- [x] Non-blocking `connect`: `SF_EINPROGRESS` with timeout 0 (on Windows too); with a timeout, wait for writability and read `SO_ERROR`. The Phase 1 retry loop is gone.
- [x] `sf_os_wait`: `poll` on POSIX, `select` with a variable-size `fd_set` on Windows (F24). `POLL*`, `nfds_kind` and `c_pollfd_type` in each platform table, all in the ABI check.
- [x] `selector_type` and `selector_key_type` (`sf_selector`): `register`, `modify`, `unregister`, `select`, `get_key`, `get_keys`, `count`, `close`; `EVENT_READ`, `EVENT_WRITE`. No limit on the number of sockets.
- [x] `socketpair`: native `AF_UNIX` on POSIX (the default there); `AF_INET`/`AF_INET6` emulated with a loopback listener and Python's peer check (the default on Windows).
- [x] `create_connection` takes `timeout` (4th argument, as in Python).
- [x] Tests: `timeouts` (11), `selector` (9) and `socketpair` (6) suites.
- [x] Examples `selector_chat_server`, `timeout_demo` and `port_check`. Interop: the chat server with 200 Python clients.
- **Changes from the original plan:**
  - Windows waits with `select`, not `WSAPoll` (F24).
  - `accept` gives the new socket the default timeout. The plan said it inherits the listener's; Python actually uses the default (F25 makes the OS mode explicit).
  - The selector's `clear` is called `close`, as in Python; `get_key` and `get_keys` were added. `modify` without `data` keeps the old value. `data` is an integer, not any Python object.
  - `select` with no sockets registered and no timeout is an error (`SF_EINVAL`) instead of waiting forever.
  - The in-process selector test uses 100 connections, since macOS allows only 256 open descriptors by default; the 200-client requirement is checked by the interop chat case.
- **Done when:** `test_timeouts`, `test_selector` and `test_socketpair` pass, and the chat server example handles 200 clients.

### Phase 4: options, multicast and Unix sockets

**Status (2026-12-17): done.** CI passes on every target. Locally on macOS: 120 tests with strict and default flags (2 skipped: the DNS test without `SF_NETWORK_TESTS=1`, and abstract Unix names, which are Linux only), the ABI check (162 constants, including the `linger`, `ip_mreq`, `ipv6_mreq` and `sockaddr_un` layouts) and 16 Python interop cases.

- [x] `setsockopt`/`getsockopt` generics over integer, logical, `linger_type` and bytes (`getsockopt(level, opt, bytes, buflen)`). An option the OS lacks (`SF_UNSUPPORTED`) gives `SF_ENOTSUP` without calling the OS. A one-byte answer (BSD multicast options) is read correctly.
- [x] 26 new option constants (`SO_BROADCAST`, `SO_LINGER`, `SO_SNDBUF`/`SO_RCVBUF`, `TCP_NODELAY`, TCP keep-alive timing, `IP_TTL`, `IP_MULTICAST_*`, `IPV6_*`, …), all in the ABI check. `docs/options.md` gives each one's value type and support on each OS.
- [x] `sf_options`: `linger_type`, `make_ip_mreq`, `make_ipv6_mreq`, `if_nametoindex`, `if_indextoname` (`iphlpapi` on Windows).
- [x] Multicast: `s%join_group`, `s%leave_group`, `s%set_multicast_interface`, for IPv4 and IPv6. Broadcast: `SO_BROADCAST` and the `"<broadcast>"` host (Phase 2).
- [x] `AF_UNIX`: `make_unix_sockaddr`, `addr%path()`, `bind`/`connect`/`connect_ex` with a path, `sendto`/`recvfrom` with Unix addresses, Linux abstract names, `remove_socket_file`. New portable code `SF_ENOENT`.
- [x] Tests: `options` (12), `unix` (7) and `multicast` (3) suites.
- [x] Examples `multicast_sender`, `multicast_receiver` and `unix_socket_ipc`. Interop: Unix sockets and multicast, both ways.
- **Changes from the original plan:**
  - `sf_options` sits below `sf_socket` and holds the option structures and interface names; the type-bound `setsockopt`/`getsockopt` specifics are in `sf_socket`.
  - Multicast shortcuts (`join_group`, `leave_group`, `set_multicast_interface`) were added; Python has none.
  - `remove_socket_file` was added, because Fortran cannot delete a socket file: `open` fails on one.
  - The multicast tests run over loopback only (F28), so they need no runner networking.
- Typed `setsockopt`/`getsockopt` generics; `linger_type`; documented support status for every exported option on each OS.
- Broadcast; IPv4 and IPv6 multicast (`ip_mreq`, `ipv6_mreq`, `IP_MULTICAST_TTL/LOOP/IF`); `if_nametoindex`/`if_indextoname`.
- `AF_UNIX` stream and datagram sockets (POSIX); stream only on Windows 10 1803+; abstract namespace on Linux.
- **Done when:** `test_options` and `test_unix` pass, and the multicast examples work on Linux and macOS CI (where runner networking allows; otherwise loopback multicast only).

### Phase 5: higher-level I/O and examples

**Status (2026-12-17): implemented; waiting for CI.** Locally on macOS: 137 tests with strict and default flags (the same 2 skipped as in Phase 4), the `error stop` check, the ABI check (162 constants) and 25 Python interop cases.

- [x] `sf_stream`: `socket_stream_type` and `socket_stream` (§6.5): `read_line`, `read_until`, `read_exact`, `read_available`, `write`, `flush`, `close`, `is_open`, `buffered`. The read buffer grows as needed and keeps received data across timeouts and errors.
- [x] `sf_bytes`: `pack_network` and `unpack_network` for `int16`, `int32`, `int64`, `real32` and `real64`, scalars and arrays; pure Fortran (`transfer`, and a byte swap on little-endian hosts). Arrays, and the stream's string/byte conversions, are converted one value at a time into allocatable results, so large data needs no stack temporary (F26).
- [x] New portable code `SF_EOF` with kind `SF_KIND_EOF` and `err%is_eof()`. The umbrella module now exports `int8` … `real64` as well as `dp`.
- [x] Tests: `stream` suite (13), 3 `sf_bytes` tests in `inet`, a broadcast test in `udp` (skipped where there is no broadcast route: F29), and `check_error_stop` for the `error stop` path.
- [x] Examples `binary_protocol` and `udp_broadcast_discovery`, and the `sim_dashboard` demo: a live browser dashboard for a running simulation, with plots by fplotlib, as a separate fpm package in `demo/`. `http_get` rewritten on `socket_stream_type`, with chunked bodies. Interop: binary records (IPv4, IPv6) and discovery, both ways; `http_get` with chunked and close-delimited bodies; the dashboard's page, plot, status and event stream.
- **Changes from the original plan:**
  - `socket_stream` moves the socket into the stream instead of sharing it. A shared handle could be closed twice, and the second `close` might hit a handle the OS had reused.
  - `read_line` has no `sep` argument; `read_until` takes any delimiter. An `eof` argument, `max_len` and `SF_EOF` were added (§6.5).
  - No `send_ptr`: a `c_f_pointer` view of an array as `int8` gives the same zero-copy send (§5.2).
  - The sanitizer and valgrind jobs of §8.4 stay in Phase 6 (hardening), where the roadmap lists them.
- Full Python interop suite.
- **Done when:** all of §8 and §9 pass.

### Phase 5b: HTTP server module

Added on 2026-12-18 (§12, decision 9).

**Status (2026-12-18): implemented; waiting for CI.** Locally on macOS: 152 tests with strict and default flags (15 of them in `test_http`; the same 2 skipped as before), the `error stop` check, the ABI check, and 26 Python interop cases.

- [x] `sf_http` and `socket_fortran_http` (§6.7): `http_server_type`, `http_request_type`, `http_header_type`. Pure Fortran, with no new C.
- [x] `test_http` suite (§8.1): 15 tests
- [x] Example `http_job_server`, and its interop case (§8.2)
- [x] `sim_dashboard` rewritten on `socket_fortran_http`, with buttons that pause, resume and restart the run (presets `mitosis`, `coral` and `pulsing`). The server code in the demo went from about 200 lines to about 70.
- [x] README (a usage section, the example, the demo), CONTRIBUTING and the FORD front page
- **Implementation notes:**
  - Each connection's output is an explicit buffer with first and last positions. Data is appended by substring assignment, and the buffer grows by allocating and copying, so a large reply never passes through a temporary that ifx would put on the 1 MiB Windows stack (F26). For the same reason, a reply's header and body are queued separately, not concatenated.
  - A request whose reply the program has not sent yet takes its connection out of the selector, so nothing is read from it meanwhile. A client that leaves during that time is noticed only when the reply is sent.
  - Pipelined requests stay in the stream's buffer, which the selector does not see. `serve` reads them first, on every round.
  - Accepted connections get `TCP_NODELAY`, so small replies and events go out at once.
  - The `Date` header comes from `date_and_time` and its UTC offset. The interop case checks it against the clock.
- **Done when:** `test_http` passes with strict and default flags on every CI cell, and the interop cases pass.

### Phase 6: documentation and 1.0

- FORD API docs published to GitHub Pages. Guides:
  - getting started
  - Python-to-Fortran cheat sheet (from §6)
  - error handling
  - timeouts
  - porting to a new OS (ABI tool workflow)
- Hardening: the sanitizer job, fuzz-style tests of the address parsers, and a review of every `c_f_pointer` and buffer length.
- A documentation pass: read the generated FORD output end to end and fix unclear docstrings. Completeness is already enforced by `doc-lint`.

### After 1.0 (candidates)

- `epoll` (Linux; note that `epoll_event` is *packed* on x86-64, so it is handled as bytes) and `kqueue` selector backends.
- `sendmsg`/`recvmsg`, fd passing, `SO_TIMESTAMP`.
- `getservbyname`/`getservbyport`.
- Linux musl and NetBSD/OpenBSD tables.
- A companion TLS package.
- `SOCK_RAW`/ICMP ping (needs privileges).

---

## 11. Risks and mitigations

| Risk | Impact | Mitigation |
|---|---|---|
| Wrong constant or struct offset on some OS | Silent misbehavior | ABI check in CI on every OS (§8.3). Addresses are byte arrays, so most structs never cross the boundary as Fortran types. |
| Variadic-call ABI (F1) | Wrong flags; hard-to-diagnose bugs | All variadic calls go through the C shim; no ABI tricks |
| Code that relies on short-circuit evaluation | Crashes or wrong results that depend on the compiler and optimization level | Coding rule plus `doc-lint` heuristic (§5.3); `-fcheck=all` / `-check all` in the `dev` profile catch most violations at runtime |
| fpm feature/profile behavior changes or has bugs (feature support is new in 0.13) | Missing macros or link libraries | The `#error` fallback makes a missing macro a loud compile failure. Pin fpm in pixi. Phase 0 prototypes 1–2. |
| Compiler gaps (LFortran, older flang) for allocatable characters, generics or optional derived-type arguments | Build failures | Stay within features gfortran 11+ and ifx support; LFortran is not in CI; record a minimum version per compiler after Phase 0 |
| Windows differences: `select` instead of `poll` (F24), `SO_REUSEADDR` semantics (Windows lets other processes steal the port; like Python, `create_server` does not set it on Windows), AF_UNIX gaps | Behavior differs from POSIX | Documented per procedure; tests assert the documented behavior on Windows |
| CI runner networking (multicast, IPv6 off on some runners) | Flaky tests | Feature-detect and skip with a message; loopback only; no external network unless `SF_NETWORK_TESTS=1` |
| No finalizer, so users leak sockets | Resource leaks in long-running codes | Docs; `close` is idempotent; examples always close; revisit after 1.0 |
| Thread safety (e.g. OpenMP codes) | Races | Each `socket_type` belongs to one thread. The only globals are the Winsock init flag and the default timeout, which are documented and set early. errno is read right after each call through the shim, so it is thread-local. |

---

## 12. Decisions (settled 2026-12-16)

1. **Error style:** an optional `err` argument of `type(socket_error_type)`; when it is absent, an error calls `error stop` (§6.3). No `stat=`/`errmsg=` variants.
2. **Type naming:** `_type` suffix for all public types: `socket_type`, `sockaddr_type`, `addrinfo_type`, `socket_error_type`, `selector_type`, `socket_stream_type`, `linger_type`.
3. **Minimum Windows version:** Windows 10 1803. This gives AF_UNIX stream sockets. (Its `WSAPoll` still misses failed connects, so Windows waits with `select`: F24.)
4. **CMake:** none. fpm is the only build system.
5. **C-free build mode:** none. The two-function C shim (§3) is always compiled on POSIX.
6. **Documentation:** every procedure has a `!!` docstring and every argument has an inline `!!` docstring, enforced by `doc-lint` (§5.3).
7. **Short-circuit evaluation:** never relied on (§5.3).
8. **CI matrix (2026-12-17):** 64-bit only. gfortran on Linux and macOS; gfortran and ifx on Windows (§7.3). pixi drops the `flang` and `lfortran` environments and linux-aarch64 (§7.1).
9. **HTTP server (2026-12-18):** a small HTTP/1.1 server is part of this package (§6.7, Phase 5b). It is a separate module, `socket_fortran_http`, that the umbrella module does not re-export. Its API is polling-style: the program calls `serve` and takes requests with `next_request`, with no callbacks. Other protocols (HTTP clients, WebSocket, TLS) remain non-goals.
