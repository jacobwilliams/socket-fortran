# socket-fortran

A modern Fortran (F2018) library for network sockets on Linux, macOS, FreeBSD
and Windows. The API is modeled on Python's
[`socket`](https://docs.python.org/3/library/socket.html) module.

> **Status: pre-alpha (Phase 2 of [the plan](plan.md)).** Blocking TCP and UDP
> sockets work over IPv4 and IPv6, with host names resolved through
> `getaddrinfo`. Timeouts, non-blocking mode and the selector arrive in later
> phases. The API will change.

## Example

```fortran
program echo_client
    use socket_fortran
    implicit none
    type(socket_type) :: s
    type(socket_error_type) :: err
    character(len=:), allocatable :: reply

    call create_connection(s, "localhost", 7000, err=err)
    if (.not. err%ok()) error stop err%message
    call s%sendall("hello")
    call s%recv(reply, 1024)
    print "(a)", reply
    call s%close()
end program echo_client
```

The names follow Python's `socket` module: `bind`, `listen`, `accept`,
`connect`, `connect_ex`, `send`, `sendall`, `sendto`, `recv`, `recv_into`,
`recvfrom`, `recvfrom_into`, `shutdown`, `getsockname`, `getpeername`,
`getaddrinfo`, `getnameinfo`, `gethostname`, `getfqdn`, `gethostbyname`,
`create_connection`, `create_server`, `has_ipv6`, `inet_pton`, `inet_ntop`,
`htons` and so on. Data can be a character string or an `integer(int8)` array.
Addresses are a `sockaddr_type`, or a host (name or numeric address) and a
port.

See [example/](example/) for TCP and UDP echo servers and clients, an HTTP
client and a `getaddrinfo` tool:

```sh
fpm run --example tcp_echo_server -- 127.0.0.1 7000
fpm run --example tcp_echo_client -- localhost 7000 "hello"
fpm run --example http_get -- example.com
fpm run --example resolve -- localhost http
```

Every procedure that can fail takes an optional `err` argument. If you leave it
out, an error stops the program with a message.

## Platforms and compilers

| OS | Compilers tested in CI |
|---|---|
| Linux (x86-64) | gfortran |
| macOS (arm64) | gfortran |
| Windows 10 1803+ (x64) | gfortran, ifx |

The library is standard Fortran 2018, so other compilers (LLVM flang,
LFortran) and FreeBSD should work too, but they are not tested.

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
pixi run interop         # the examples against Python's socket module
pixi run ci              # everything CI runs for the default environment
pixi run docs            # API documentation in build/docs
```

See [CONTRIBUTING.md](CONTRIBUTING.md) for the coding and documentation rules.

## License

BSD-3-Clause. See [LICENSE](LICENSE).
