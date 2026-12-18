# Socket options

Every option below is a named constant in `socket_fortran` with the value for
the platform the library was built for. `pixi run abi-check` checks each value
against the system C headers. A constant the platform does not have is
`SF_UNSUPPORTED` (-1); passing it to `setsockopt` or `getsockopt` gives
`SF_ENOTSUP` without calling the OS.

```fortran
call s%setsockopt(SOL_SOCKET, SO_REUSEADDR, .true.)        ! on/off options: logical
call s%setsockopt(IPPROTO_IP, IP_TTL, 32)                  ! numeric options: integer
call s%setsockopt(SOL_SOCKET, SO_LINGER, linger_type(.true., 5))
call s%getsockopt(SOL_SOCKET, SO_RCVBUF, size)
call s%getsockopt(level, optname, bytes, buflen)           ! any option, as raw bytes
call s%setsockopt(level, optname, bytes)                   ! e.g. bytes from make_ip_mreq
```

An on/off option can also be set and read as an integer (0 or 1), as in
Python.

**Status** says what the test suite checks. "Tested" means `test_options` or
`test_multicast` sets the option and reads it back, or uses it, on Linux,
macOS and Windows in CI. "Exported" means the constant is checked by the ABI
tool, but the library does not test the option's behavior. In that case, see
your OS documentation.

## `SOL_SOCKET`

| Option | Value | Linux | macOS | FreeBSD | Windows | Status, notes |
|---|---|---|---|---|---|---|
| `SO_REUSEADDR` | logical | yes | yes | yes | yes | Tested. On Windows it lets another socket take over a port in use, so `create_server` does not set it there (as in Python). |
| `SO_REUSEPORT` | logical | yes | yes | yes | no: `SF_ENOTSUP` | Tested through `create_server(reuse_port=.true.)`. |
| `SO_EXCLUSIVEADDRUSE` | logical | no: `SF_ENOTSUP` | no | no | yes | Tested (set). Windows only: no other socket may bind the address. |
| `SO_KEEPALIVE` | logical | yes | yes | yes | yes | Tested. |
| `SO_BROADCAST` | logical | yes | yes | yes | yes | Tested. Needed to send to a broadcast address. |
| `SO_OOBINLINE` | logical | yes | yes | yes | yes | Tested. |
| `SO_DONTROUTE` | logical | yes | yes | yes | yes | Exported. |
| `SO_LINGER` | `linger_type` | yes | yes | yes | yes | Tested. Windows stores seconds as an unsigned 16-bit value (at most 65535). |
| `SO_SNDBUF`, `SO_RCVBUF` | integer | yes | yes | yes | yes | Tested. Linux reports twice the value set: it counts its own bookkeeping. |
| `SO_RCVLOWAT` | integer | yes | yes | yes | read only | Exported. Windows cannot set it. |
| `SO_TYPE` | integer, read only | yes | yes | yes | yes | Tested. |
| `SO_ERROR` | integer, read only | yes | yes | yes | yes | Tested (non-blocking `connect`). Reading it clears it. |
| `SO_ACCEPTCONN` | logical, read only | yes | no: `SF_ENOPROTOOPT` | yes | yes | Tested. macOS defines it but cannot read it. |

## `IPPROTO_TCP`

| Option | Value | Linux | macOS | FreeBSD | Windows | Status, notes |
|---|---|---|---|---|---|---|
| `TCP_NODELAY` | logical | yes | yes | yes | yes | Tested. |
| `TCP_KEEPIDLE` | integer (s) | yes | yes | yes | 10 1709+ | Tested. Called `TCP_KEEPALIVE` in the macOS headers. Takes effect with `SO_KEEPALIVE`. |
| `TCP_KEEPINTVL` | integer (s) | yes | yes | yes | 10 1709+ | Tested. |
| `TCP_KEEPCNT` | integer | yes | yes | yes | 10 1703+ | Tested. |

## `IPPROTO_IP`

| Option | Value | Linux | macOS | FreeBSD | Windows | Status, notes |
|---|---|---|---|---|---|---|
| `IP_TTL` | integer | yes | yes | yes | yes | Tested. |
| `IP_TOS` | integer | yes | yes | yes | ignored | Exported. Windows ignores it unless a system policy allows it. |
| `IP_MULTICAST_TTL` | integer | yes | yes | yes | yes | Tested. 1 (the default) keeps datagrams on the local network. |
| `IP_MULTICAST_LOOP` | logical | yes | yes | yes | yes | Tested. POSIX applies it to the sending socket and Windows to the receiving socket. |
| `IP_MULTICAST_IF` | 4 bytes (IPv4 address) | yes | yes | yes | yes | Tested through `s%set_multicast_interface("127.0.0.1")`. |
| `IP_ADD_MEMBERSHIP`, `IP_DROP_MEMBERSHIP` | bytes from `make_ip_mreq` | yes | yes | yes | yes | Tested through `s%join_group` and `s%leave_group`, over loopback. |

## `IPPROTO_IPV6`

| Option | Value | Linux | macOS | FreeBSD | Windows | Status, notes |
|---|---|---|---|---|---|---|
| `IPV6_V6ONLY` | logical | yes | yes | yes | yes | Tested. Defaults: off on Linux and macOS, on on Windows and FreeBSD. `create_server` sets it explicitly. |
| `IPV6_UNICAST_HOPS` | integer | yes | yes | yes | yes | Tested. |
| `IPV6_MULTICAST_HOPS` | integer | yes | yes | yes | yes | Tested. |
| `IPV6_MULTICAST_LOOP` | logical | yes | yes | yes | yes | Tested. |
| `IPV6_MULTICAST_IF` | integer (interface index) | yes | yes | yes | yes | Tested through `s%set_multicast_interface(name)`. |
| `IPV6_JOIN_GROUP`, `IPV6_LEAVE_GROUP` | bytes from `make_ipv6_mreq` | yes | yes | yes | yes | Tested through `s%join_group` and `s%leave_group` (`ff01::` on loopback). The test skips itself where the OS cannot do this. |

## Multicast helpers

Python has no multicast helpers: you pack the structures with `struct.pack`
yourself. socket-fortran offers both that style and shortcuts:

```fortran
call make_ip_mreq(mreq, "239.255.0.1", "192.0.2.10")         ! struct ip_mreq as bytes
call s%setsockopt(IPPROTO_IP, IP_ADD_MEMBERSHIP, mreq)        ! Python style
call s%join_group("239.255.0.1", "192.0.2.10")               ! the same in one call (argument `iface`)
call s%join_group("ff02::1:3", "eth0")                       ! IPv6: interface name or index
call s%set_multicast_interface("127.0.0.1")                  ! interface for sending
```

`if_nametoindex` and `if_indextoname` convert interface names to indexes and
back. The loopback interface is `lo` on Linux, `lo0` on macOS and FreeBSD, and
`loopback_0` on Windows.
