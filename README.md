# socket-fortran

A modern Fortran (F2018) library for network sockets on Linux, macOS, FreeBSD
and Windows. The API is modeled on Python's
[`socket`](https://docs.python.org/3/library/socket.html) module.

> **Status: pre-alpha (Phase 5 of [the plan](plan.md)).** TCP, UDP and Unix
> sockets work over IPv4 and IPv6, with host names resolved through
> `getaddrinfo`. Sockets can be blocking, non-blocking or have a timeout, and
> `selector_type` serves many sockets from one thread. Typed socket options,
> multicast, a buffered stream (`read_line`, `read_exact`) and network
> byte-order packing are supported. The API will change until 1.0.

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
`create_connection`, `create_server`, `socketpair`, `has_ipv6`, `settimeout`,
`setblocking`, `setdefaulttimeout`, `setsockopt`, `getsockopt`,
`if_nametoindex`, `inet_pton`, `inet_ntop`, `htons` and so on, and
`selector_type` follows Python's `selectors` module. See
[docs/options.md](docs/options.md) for the socket options on each OS. Data can be a character string or an `integer(int8)` array.
Addresses are a `sockaddr_type`, or a host (name or numeric address) and a
port.

For line- or record-oriented protocols, `socket_stream_type` (Python's
`socket.makefile`) buffers a connected socket, and `pack_network` /
`unpack_network` (Python's `struct` with `"!"`) convert numbers to and from
big-endian bytes:

```fortran
call create_connection(s, "localhost", 7003)
call socket_stream(stream, s)             ! the stream now owns the socket
call stream%write(pack_network(int(size(x), int32)))
call stream%write(pack_network(x))        ! x is a real(real64) array
call stream%flush()
call stream%read_line(line, eof=eof)      ! or read_exact(bytes, n), read_until(data, delim)
call stream%close()
```

See [example/](example/) for TCP and UDP echo servers and clients, an HTTP
client, a `getaddrinfo` tool, a single-threaded chat server built on the
selector, a tour of the timeout modes, a port checker, a multicast sender and
receiver, Unix-socket IPC, UDP broadcast discovery and a binary protocol for
arrays of reals:

```sh
fpm run --example tcp_echo_server -- 127.0.0.1 7000
fpm run --example tcp_echo_client -- localhost 7000 "hello"
fpm run --example http_get -- example.com
fpm run --example resolve -- localhost http
fpm run --example selector_chat_server -- 127.0.0.1 7001
fpm run --example timeout_demo
fpm run --example port_check -- localhost 22 80 443 -t 1
fpm run --example multicast_receiver -- 239.255.43.21 7002
fpm run --example multicast_sender -- 239.255.43.21 7002 3
fpm run --example unix_socket_ipc -- server /tmp/demo.sock
fpm run --example unix_socket_ipc -- client /tmp/demo.sock "hello"
fpm run --example udp_broadcast_discovery -- server 7002
fpm run --example udp_broadcast_discovery -- client 7002 1
fpm run --example binary_protocol -- server 127.0.0.1 7003
fpm run --example binary_protocol -- client 127.0.0.1 7003 5 1000
```

A socket can block (the default), be non-blocking (`call s%setblocking(.false.)`)
or have a timeout (`call s%settimeout(2.5_dp)`); a timed-out call reports
`err%is_timeout()`.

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

fpm selects the right platform layer and, on Windows, links `ws2_32` and
`iphlpapi` automatically. On POSIX the build also needs a C compiler for one ~25-line file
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
