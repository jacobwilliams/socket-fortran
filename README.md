<p align="center"><img src="media/socket-fortran-logo.svg" alt="socket-fortran logo: two Fortran logos joined by a lightning bolt" width="440"></p>

# socket-fortran

[![Language](https://img.shields.io/badge/-Fortran-734f96?logo=fortran&logoColor=white)](https://github.com/topics/fortran)
[![Docs](https://img.shields.io/badge/docs-API%20reference-blue.svg)](https://jacobwilliams.github.io/socket-fortran/)
[![CI](https://github.com/jacobwilliams/socket-fortran/actions/workflows/ci.yml/badge.svg)](https://github.com/jacobwilliams/socket-fortran/actions/workflows/ci.yml)
[![codecov](https://codecov.io/gh/jacobwilliams/socket-fortran/branch/master/graph/badge.svg)](https://codecov.io/gh/jacobwilliams/socket-fortran)

A modern Fortran (F2018) library for network sockets on Linux, macOS, FreeBSD
and Windows. The API is modeled on Python's
[`socket`](https://docs.python.org/3/library/socket.html) module, so Python's
documentation and the many socket tutorials written for it carry over.

## Features

- TCP, UDP and Unix-domain sockets, over IPv4 and IPv6
- Name resolution (`getaddrinfo`, `getnameinfo`), and `create_connection` /
  `create_server`, which try every address of a host
- Blocking, non-blocking and timeout modes, with Python's semantics
- `selector_type`, so one thread can serve many sockets (Python's
  `selectors`), without the 64-socket limit of Windows `select`
- Typed `setsockopt` / `getsockopt` (logical, integer, `linger_type`, raw
  bytes); IPv4 and IPv6 multicast; broadcast
- A buffered stream (`read_line`, `read_until`, `read_exact`) and big-endian
  packing of numbers (`pack_network`, `unpack_network`), for text and binary
  protocols; `sendall` and `read_exact` of whole `int32`, `int64`, `real32`
  and `real64` arrays of any rank, without copies
- A small HTTP/1.1 server (`socket_fortran_http`) for a program that serves
  a browser or scripts while it runs. It handles pages, JSON, form and query
  parameters, and live updates with Server-Sent Events, through a polling API
  that never blocks the computation.
- Portable error codes: `err%code == SF_ECONNREFUSED` works on every OS
- Almost pure Fortran: `bind(c)` interfaces to the OS socket API, plus one
  ~25-line C file on POSIX ([plan.md §3](plan.md) explains why)

## Installation

Add it to your `fpm.toml`:

```toml
[dependencies]
socket-fortran = { git = "https://github.com/jacobwilliams/socket-fortran" }
```

Then `use socket_fortran` gives you the whole API. fpm picks the platform
layer and, on Windows, links `ws2_32` and `iphlpapi`. On POSIX the build also
needs a C compiler. fpm is the only supported build system.

## Quick start

A client:

```fortran
program echo_client
    use socket_fortran
    implicit none
    type(socket_type) :: s
    type(socket_error_type) :: err
    character(len=:), allocatable :: reply

    call create_connection(s, "localhost", 7000, timeout=5.0_dp, err=err)
    if (.not. err%ok()) error stop err%message
    call s%sendall("hello")
    call s%recv(reply, 1024)
    print "(a)", reply
    call s%close()
end program echo_client
```

A server:

```fortran
program echo_server
    use socket_fortran
    implicit none
    type(socket_type) :: server, conn
    type(sockaddr_type) :: peer
    character(len=4096) :: buf
    integer :: n

    call create_server(server, "127.0.0.1", 7000)
    do
        call server%accept(conn, peer)
        print "(a)", "connection from "//peer%to_string()
        do
            call conn%recv_into(buf, n)
            if (n == 0) exit ! the client closed its side
            call conn%sendall(buf(1:n))
        end do
        call conn%close()
    end do
end program echo_server
```

## Usage

### Coming from Python

The names are Python's: `socket`, `bind`, `listen`, `accept`, `connect`,
`connect_ex`, `send`, `sendall`, `sendto`, `recv`, `recv_into`, `recvfrom`,
`recvfrom_into`, `shutdown`, `getsockname`, `getpeername`, `settimeout`,
`setblocking`, `setsockopt`, `getsockopt`, `getaddrinfo`, `getnameinfo`,
`gethostname`, `getfqdn`, `gethostbyname`, `create_connection`,
`create_server`, `socketpair`, `has_ipv6`, `setdefaulttimeout`, `inet_pton`,
`inet_ntop`, `htons`, `if_nametoindex` and so on. The constants are too
(`AF_INET6`, `SOCK_STREAM`, `SO_REUSEADDR`, `TCP_NODELAY`, `MSG_PEEK`, …),
each with the right value for the OS you build on. A constant your OS lacks
is `SF_UNSUPPORTED`, and using it gives the error `SF_ENOTSUP`.

The differences:

| Python | Fortran |
|---|---|
| `s = socket.socket(AF_INET, SOCK_STREAM)` | `call socket(s, AF_INET, SOCK_STREAM)` |
| `s.connect((host, port))` | `call s%connect(host, port)`, or a `sockaddr_type` |
| `data = s.recv(1024)` | `call s%recv(data, 1024)` (results are arguments) |
| `s.type` | `s%socktype` (`type` is a Fortran keyword) |
| exceptions | an optional `err` argument (see below) |
| garbage collection | call `s%close()` yourself |

Data is a character string or an `integer(int8)` array. A socket has no
finalizer, and copying a `socket_type` copies the OS handle, so close each
socket exactly once (`close` is idempotent).

### Errors

Every procedure that can fail takes an optional `err` argument. Pass it to
handle errors yourself; leave it out and an error stops the program with a
message such as
`socket-fortran: connect to 127.0.0.1:7000: Connection refused (ECONNREFUSED)`.

```fortran
call s%connect("localhost", 7000, err=err)
if (err%code == SF_ECONNREFUSED) then
    print "(a)", "nobody is listening"
else if (err%is_timeout()) then
    print "(a)", "timed out"
else if (.not. err%ok()) then
    error stop err%message
end if
```

`err%code` is the same on every OS; `err%sys_code` is the raw `errno` or
Winsock code.

### Timeouts and non-blocking sockets

As in Python, a socket blocks by default; `call s%settimeout(2.5_dp)` gives
it a timeout (`err%is_timeout()` when it expires), and
`call s%setblocking(.false.)` makes it non-blocking (`err%is_would_block()`).
`setdefaulttimeout` applies to every socket created afterwards.

To serve many sockets from one thread, register them with a
`selector_type` and wait for the ones that are ready:

```fortran
call sel%register(server, EVENT_READ, data=0)
do
    call sel%select(ready, timeout=1.0_dp) ! ready is a selector_key_type array
    do i = 1, size(ready)
        ! ready(i)%sock is ready for ready(i)%ready; ready(i)%data is your value
    end do
end do
```

### Buffered streams and binary data

`socket_stream_type` (Python's `socket.makefile`) buffers a connected socket.
It reads lines, delimited records and exact byte counts, however the data was
split in transit. `pack_network` and `unpack_network` (Python's `struct` with
`"!"`) convert `int16` … `int64`, `real32` and `real64` values and arrays to
and from big-endian bytes:

```fortran
call create_connection(s, "localhost", 7003)
call socket_stream(stream, s)               ! the stream now owns the socket
call stream%write(pack_network(int(size(x), int32)))
call stream%write(pack_network(x))          ! x is a real(real64) array
call stream%flush()
call stream%read_exact(bytes, 24)
call unpack_network(bytes, stats)           ! stats is a real(real64) array of size 3
call stream%read_line(line, eof=eof)        ! or read_until(data, delim)
call stream%close()
```

To move large arrays quickly, `sendall` and `read_exact` also take `int32`,
`int64`, `real32` and `real64` arrays of any rank (or scalars). The array's
memory goes out as it is, in the machine's byte order and number format, with
no copy or conversion, and `read_exact` receives straight into the array.
x86-64 and ARM machines are all little-endian, so this works between them
and with Python (`numpy.frombuffer(data, "<f8")`) or a browser
(`new Float64Array(buffer)`); use `pack_network` when a protocol needs
network byte order. The array must be contiguous: a whole array, or a
section such as `grid(:, j)`.

```fortran
call s%sendall([nx, ny])                    ! the shape, as two int32 values
call s%sendall(grid)                        ! real(real64) :: grid(nx, ny)

call stream%read_exact(dims)                ! integer(int32) :: dims(2), on the other side
allocate (grid(dims(1), dims(2)))
call stream%read_exact(grid)
```

A timeout while `read_exact` fills an array loses nothing: the bytes that
arrived stay in the stream for the next call. Data written with
`stream%write` is buffered, so `flush` the stream before sending through its
socket.

### Options, multicast and Unix sockets

```fortran
call s%setsockopt(IPPROTO_TCP, TCP_NODELAY, .true.)
call s%setsockopt(SOL_SOCKET, SO_RCVBUF, 1048576)
call s%setsockopt(SOL_SOCKET, SO_LINGER, linger_type(enabled=.true., seconds=5))
call udp%join_group("239.255.43.21")        ! IPv4 or IPv6 multicast group

call socket(u, AF_UNIX, SOCK_STREAM)
call remove_socket_file("/tmp/app.sock")    ! a missing file is not an error
call u%bind("/tmp/app.sock")
```

[docs/options.md](docs/options.md) lists every option and whether each OS
supports it. Unix sockets are stream and datagram on POSIX, stream only on
Windows; Linux also has abstract names (`achar(0)//name`), which create no
file.

### HTTP server

`use socket_fortran_http` gives a small HTTP/1.1 server, for a program that
serves a browser or scripts on the same machine while it computes. It is a
separate module, and `socket_fortran` does not export it.

The server never calls back into your code. Your loop calls `serve`, then
takes the complete requests with `next_request` and answers each one, at
once or later. Answering later is the pattern for long jobs: reply `202`
with a job id, then report progress through events.

```fortran
use socket_fortran_http
type(http_server_type) :: http
type(http_request_type) :: req
integer :: steps

call http%listen("127.0.0.1", 8080)
do
    call advance()                          ! one step of your simulation
    call http%serve(0.0_dp)                 ! network I/O; never waits
    do while (http%next_request(req))
        select case (req%path)
        case ("/status")
            call http%reply(req, status_json(), content_type="application/json")
        case ("/run")                       ! e.g. POST /run?steps=100, or a form
            steps = 10
            call req%get_param("steps", steps)
            call start_run(steps)
            call http%reply(req, '{"started":true}', status=202, content_type="application/json")
        case ("/events")
            call http%start_events(req)     ! a browser's EventSource('/events')
        case default
            call http%reply(req, "not found", status=404)
        end select
    end do
    call http%send_event(progress_json())   ! to every open event stream
end do
```

**What the server handles for you:**
- query strings and form bodies (`param`, and `get_param` for text, integer,
  `real(dp)` and logical values)
- keep-alive connections and `HEAD` requests
- limits on the size of a request, with automatic 400, 413 and 431 replies
- send queues, so a large reply or a slow browser never blocks the program

**What it leaves out:**
- TLS
- chunked request bodies
- JSON parsing: parse `req%body` yourself, or use a JSON library

It listens on 127.0.0.1 here because anyone who can reach the port can drive
the program.

## Examples

[example/](example/) has a runnable program for each feature. In a clone of
this repository, run them through [pixi](https://pixi.sh), which provides fpm
and gfortran (a plain `fpm run` needs both on your `PATH`):

| Example | Shows |
|---|---|
| `tcp_echo_server`, `tcp_echo_client` | `create_server`, `accept`, `create_connection` |
| `udp_echo_server`, `udp_echo_client` | `sendto`, `recvfrom` |
| `http_get` | an HTTP/1.1 client on `socket_stream_type`, with chunked bodies |
| `resolve` | `getaddrinfo`, like `getent ahosts` |
| `selector_chat_server` | many clients on one thread with `selector_type` |
| `timeout_demo` | blocking, timeout and non-blocking modes side by side |
| `port_check` | `create_connection` with a timeout over a list of ports |
| `multicast_sender`, `multicast_receiver` | IPv4 and IPv6 multicast |
| `udp_broadcast_discovery` | finding servers on the local network by broadcast |
| `unix_socket_ipc` | an echo server and client over a Unix socket |
| `binary_protocol` | length-prefixed records of `real64` arrays |
| `http_job_server` | a browser page that starts computations and watches them run (`socket_fortran_http`) |

```sh
pixi run fpm run --example tcp_echo_server -- 127.0.0.1 7000
pixi run fpm run --example tcp_echo_client -- localhost 7000 "hello"
pixi run fpm run --example http_get -- example.com
pixi run fpm run --example resolve -- localhost http
pixi run fpm run --example selector_chat_server -- 127.0.0.1 7001
pixi run fpm run --example timeout_demo
pixi run fpm run --example port_check -- localhost 22 80 443 -t 1
pixi run fpm run --example multicast_receiver -- 239.255.43.21 7002
pixi run fpm run --example multicast_sender -- 239.255.43.21 7002 3
pixi run fpm run --example udp_broadcast_discovery -- server 7002
pixi run fpm run --example udp_broadcast_discovery -- client 7002 1
pixi run fpm run --example unix_socket_ipc -- server /tmp/demo.sock
pixi run fpm run --example unix_socket_ipc -- client /tmp/demo.sock "hello"
pixi run fpm run --example binary_protocol -- server 127.0.0.1 7003
pixi run fpm run --example binary_protocol -- client 127.0.0.1 7003 5 1000
pixi run fpm run --example http_job_server -- 8081     # then open http://127.0.0.1:8081/
```

## Demo: a live simulation dashboard

[demo/sim_dashboard/](demo/sim_dashboard/) is a simulation that serves a live
dashboard to a browser on the same machine while it runs. The model is
Gray-Scott reaction-diffusion, where spots divide until they fill the grid.
The page's buttons pause, resume and restart the run, with a choice of
patterns. Everything is Fortran:

- the simulation itself
- the plots, drawn as SVG by
  [fplotlib](https://github.com/fortran-lang/fplotlib)
- the web server, `socket_fortran_http`: the page, the plot, a JSON status,
  the controls and a Server-Sent Events stream, so the simulation never waits
  for a browser

```sh
pixi run dashboard 8080     # then open http://127.0.0.1:8080/
```

<p align="center"><img src="media/sim_dashboard.png" alt="The dashboard in a browser: a field of spots on the left, and the growth of the area they cover on the right" width="800"></p>

The demo is its own fpm package: it depends on socket-fortran by path, and
on fplotlib. Keeping it separate means fplotlib is not needed to build the
library or the examples. It is also kept out of the strict test build, which
fplotlib does not pass.

## Platforms and compilers

| OS | Compilers tested in CI |
|---|---|
| Linux (x86-64) | gfortran |
| macOS (arm64) | gfortran |
| Windows 10 1803+ (x64) | gfortran, ifx |

The library is standard Fortran 2018, so other compilers (LLVM flang,
LFortran) should work, but they are not tested. FreeBSD has a platform table
but is not tested in CI.

## Documentation

- API reference: `pixi run docs` builds it with FORD into `build/docs`. Every
  procedure and argument is documented in the source.
- [docs/options.md](docs/options.md): socket options on each OS.
- [plan.md](plan.md): design, cross-platform findings and roadmap.

## Development

All tools come from [pixi](https://pixi.sh):

```sh
pixi run test            # build and run the tests with gfortran
pixi run -e ifx test     # ... with Intel ifx   (Linux, Windows)
pixi run interop         # the examples against Python's socket module
pixi run abi-check       # the platform constants against the C headers
pixi run ci              # everything CI runs for the default environment
pixi run docs            # API documentation in build/docs
```

Tests use loopback only and need no network. The interop suite runs each
example against Python's own `socket` module, in both directions. See
[CONTRIBUTING.md](CONTRIBUTING.md) for the coding and documentation rules.

## License

BSD-3-Clause. See [LICENSE](LICENSE).

## Related/Similar Fortran projects

 * [http-client](https://github.com/fortran-lang/http-client): A user-friendly, high-level API to make HTTP requests in Fortran
 * [fsocket](https://github.com/trifling/fsocket): A Fortran interface to POSIX stream sockets
 * [fortran-curl](https://github.com/interkosmos/fortran-curl): Fortran 2008 interface bindings to libcurl