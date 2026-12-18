# socket-fortran

A modern Fortran (F2018) library for network sockets on Linux, macOS, FreeBSD
and Windows. The API is modeled on Python's
[`socket`](https://docs.python.org/3/library/socket.html) module.

> **Status: pre-alpha (Phase 0 of [the plan](plan.md)).** The build, CI and
> platform layer are in place, and sockets can be created and closed. Binding,
> connecting and I/O arrive in Phase 1. The API will change.

## Example (target API)

```fortran
program echo_client
    use socket_fortran
    implicit none
    type(socket_type) :: s
    type(socket_error_type) :: err

    call socket(s, AF_INET, SOCK_STREAM, err=err)
    if (.not. err%ok()) error stop err%message
    ! Phase 1: call s%connect("localhost", 7000); call s%sendall("hello")
    call s%close()
end program echo_client
```

Every procedure that can fail takes an optional `err` argument. If you leave it
out, an error stops the program with a message.

## Platforms and compilers

| OS | Compilers tested in CI |
|---|---|
| Linux (x86-64, aarch64) | gfortran, ifx, LLVM flang |
| macOS (arm64) | gfortran |
| Windows 10 1803+ (x64) | gfortran, ifx, LLVM flang |
| FreeBSD | gfortran (tier 2) |

LFortran is tested but not yet expected to pass.

## Using it in your project

Add it to your `fpm.toml`:

```toml
[dependencies]
socket-fortran = { git = "https://github.com/jacobwilliams/socket-fortran" }
```

fpm selects the right platform layer and, on Windows, links `ws2_32`
automatically. On POSIX the build also needs a C compiler for one ~25-line file
(`src/sf_shim.c`; see [plan.md §3](plan.md) for why).

## Development

All tools come from [pixi](https://pixi.sh):

```sh
pixi run test            # build and run the tests with gfortran
pixi run -e ifx test     # ... with Intel ifx   (Linux, Windows)
pixi run -e flang test   # ... with LLVM flang  (Linux, Windows)
pixi run ci              # everything CI runs for the default environment
pixi run docs            # API documentation in build/docs
```

See [CONTRIBUTING.md](CONTRIBUTING.md) for the coding and documentation rules.

## License

BSD-3-Clause. See [LICENSE](LICENSE).
