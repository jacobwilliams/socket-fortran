module sf_helpers
    !! Convenience functions built on `socket_type` and the resolver
    !! (Python's `socket.create_connection`, `socket.create_server`,
    !! `socket.socketpair`, `socket.has_ipv6` and `socket.has_dualstack_ipv6`),
    !! and `remove_socket_file` for Unix socket paths (Python `os.unlink`).

    use iso_c_binding, only: c_int
    use sf_kinds, only: dp
    use sf_platform, only: SF_IS_WINDOWS, SF_UNSUPPORTED, AF_UNIX, AF_INET, AF_INET6, SOCK_STREAM, SOL_SOCKET, &
                           SO_REUSEADDR, SO_REUSEPORT, IPPROTO_IPV6, IPV6_V6ONLY, OS_ENOENT
    use sf_c_api, only: sf_os_socketpair, sf_os_unlink
    use sf_cstrings, only: sf_c_string
    use sf_errors, only: socket_error_type, sf_raise, sf_raise_os, sf_forward, SF_EINVAL, SF_ENOTSUP, &
                         SF_EAI_NONAME, SF_EAFNOSUPPORT, SF_EINPROGRESS, SF_ECONNABORTED, SF_KIND_INVALID_ARG, &
                         SF_KIND_GAI, SF_KIND_OS
    use sf_resolver, only: addrinfo_type, getaddrinfo
    use sf_sockaddr, only: sockaddr_type
    use sf_socket, only: socket_type, socket, getdefaulttimeout

    implicit none

    private

    public :: create_connection
    public :: create_server
    public :: socketpair
    public :: remove_socket_file
    public :: has_ipv6
    public :: has_dualstack_ipv6

contains

    subroutine create_connection(sock, host, port, timeout, source_host, source_port, err)
        !! Connect a TCP socket to `host`:`port` (Python
        !! `socket.create_connection((host, port), timeout, source_address)`).
        !!
        !! The host is resolved with `getaddrinfo` (IPv4 and IPv6), and each
        !! address is tried in the order returned, each with a new socket,
        !! until one connects. If none does, the error of the last attempt is
        !! reported. `timeout` is set on each socket before it connects (each
        !! attempt gets the full time); without it the sockets have the default
        !! timeout. With `source_host` or `source_port`, each socket is bound
        !! to that local address first.
        type(socket_type), intent(out) :: sock !! the connected socket (closed on error)
        character(len=*), intent(in) :: host !! host name or numeric address
        integer, intent(in) :: port !! port number, 1-65535
        real(dp), intent(in), optional :: timeout !! `SF_BLOCKING`, 0 or seconds (default: `getdefaulttimeout()`)
        character(len=*), intent(in), optional :: source_host !! local address to bind first (default: any)
        integer, intent(in), optional :: source_port !! local port to bind first (default 0: any)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        type(addrinfo_type), allocatable :: results(:)
        type(socket_type) :: candidate
        type(socket_error_type) :: local
        type(socket_error_type) :: last
        type(socket_error_type) :: ignored
        logical :: bind_first
        integer :: i

        call getaddrinfo(results, host, port, socktype=SOCK_STREAM, err=local)
        if (.not. local%ok()) then
            call sf_forward(err, local)
            return
        end if
        if (size(results) == 0) then
            call sf_raise(err, SF_EAI_NONAME, SF_KIND_GAI, "create_connection: no addresses for '"//trim(host)//"'")
            return
        end if
        bind_first = present(source_host)
        if (present(source_port)) bind_first = .true.

        do i = 1, size(results)
            call socket(candidate, results(i)%family, results(i)%socktype, results(i)%proto, local)
            if (.not. local%ok()) then
                last = local
                cycle
            end if
            if (present(timeout)) then
                call candidate%settimeout(timeout, local)
                if (.not. local%ok()) then
                    last = local
                    call candidate%close(ignored)
                    cycle
                end if
            end if
            if (bind_first) then
                call bind_source(candidate, source_host, source_port, local)
                if (.not. local%ok()) then
                    last = local
                    call candidate%close(ignored)
                    cycle
                end if
            end if
            call candidate%connect(results(i)%addr, local)
            if (local%ok()) then
                sock = candidate
                return
            end if
            last = local
            call candidate%close(ignored)
        end do
        call sf_forward(err, last)
    end subroutine create_connection

    subroutine bind_source(sock, source_host, source_port, err)
        !! Bind `sock` to the optional source address of `create_connection`.
        type(socket_type), intent(inout) :: sock !! the socket
        character(len=*), intent(in), optional :: source_host !! local address (default: any)
        integer, intent(in), optional :: source_port !! local port (default 0: any)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer :: port

        port = 0
        if (present(source_port)) port = source_port
        if (present(source_host)) then
            call sock%bind(source_host, port, err)
        else
            call sock%bind("", port, err)
        end if
    end subroutine bind_source

    subroutine create_server(sock, host, port, family, backlog, reuse_port, dualstack_ipv6, err)
        !! A TCP socket bound to `host`:`port` and listening (Python
        !! `socket.create_server((host, port), family=..., backlog=...,
        !! reuse_port=..., dualstack_ipv6=...)`).
        !!
        !! `SO_REUSEADDR` is set, except on Windows, where it would let other
        !! sockets take over the port (Python does the same). IPv6 sockets are
        !! IPv6-only unless `dualstack_ipv6` is true, in which case IPv4
        !! clients can connect too (as IPv4-mapped addresses).
        !!
        !! The family defaults to `AF_INET6` if `dualstack_ipv6` is true or
        !! `host` is a numeric IPv6 address, and to `AF_INET` otherwise.
        type(socket_type), intent(out) :: sock !! the listening socket (closed on error)
        character(len=*), intent(in) :: host !! local address: name, numeric address, or `""` for any
        integer, intent(in) :: port !! port number; 0 lets the OS choose (see `getsockname`)
        integer, intent(in), optional :: family !! `AF_INET` or `AF_INET6` (default: see above)
        integer, intent(in), optional :: backlog !! maximum number of pending connections (default 128)
        logical, intent(in), optional :: reuse_port !! set `SO_REUSEPORT` (not on Windows; default false)
        logical, intent(in), optional :: dualstack_ipv6 !! accept IPv4 and IPv6 on one `AF_INET6` socket (default false)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        type(socket_type) :: server
        type(socket_error_type) :: local
        type(socket_error_type) :: ignored
        integer :: fam
        logical :: reuse
        logical :: dual

        reuse = .false.
        if (present(reuse_port)) reuse = reuse_port
        dual = .false.
        if (present(dualstack_ipv6)) dual = dualstack_ipv6
        if (present(family)) then
            fam = family
        else if (dual) then
            fam = AF_INET6
        else if (index(host, ":") > 0) then
            fam = AF_INET6
        else
            fam = AF_INET
        end if

        if (reuse) then
            if (SO_REUSEPORT == SF_UNSUPPORTED) then
                call sf_raise(err, SF_ENOTSUP, SF_KIND_INVALID_ARG, &
                              "create_server: SO_REUSEPORT is not supported on this platform")
                return
            end if
        end if
        if (dual) then
            if (fam /= AF_INET6) then
                call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "create_server: dualstack_ipv6 requires AF_INET6")
                return
            end if
            if (.not. has_dualstack_ipv6()) then
                call sf_raise(err, SF_ENOTSUP, SF_KIND_INVALID_ARG, &
                              "create_server: dual-stack IPv6 is not supported on this machine")
                return
            end if
        end if

        call socket(server, fam, SOCK_STREAM, err=local)
        if (.not. local%ok()) then
            call sf_forward(err, local)
            return
        end if
        if (.not. SF_IS_WINDOWS) call server%setsockopt(SOL_SOCKET, SO_REUSEADDR, 1, ignored)
        if (reuse) call server%setsockopt(SOL_SOCKET, SO_REUSEPORT, 1, local)
        if (local%ok()) then
            if (fam == AF_INET6) then
                if (dual) then
                    call server%setsockopt(IPPROTO_IPV6, IPV6_V6ONLY, 0, local)
                else
                    call server%setsockopt(IPPROTO_IPV6, IPV6_V6ONLY, 1, local)
                end if
            end if
        end if
        if (local%ok()) call server%bind(host, port, local)
        if (local%ok()) call server%listen(backlog, local)
        if (.not. local%ok()) then
            call server%close(ignored)
            call sf_forward(err, local)
            return
        end if
        sock = server
    end subroutine create_server

    subroutine socketpair(first, second, family, socktype, proto, err)
        !! A pair of connected sockets (Python `socket.socketpair()`), e.g. to
        !! wake up a selector from elsewhere or to test protocol code.
        !!
        !! `AF_UNIX` (the default on POSIX) uses the OS `socketpair`. `AF_INET`
        !! (the default on Windows, which has no native `socketpair`) and
        !! `AF_INET6` are emulated as in Python: a listener on the loopback
        !! address accepts one connection and is closed, and the two ends are
        !! checked to be connected to each other. Both sockets get the default
        !! timeout.
        type(socket_type), intent(out) :: first !! one end (Python's first socket; the accepted one when emulated)
        type(socket_type), intent(out) :: second !! the other end
        integer, intent(in), optional :: family !! `AF_UNIX`, `AF_INET` or `AF_INET6` (default: see above)
        integer, intent(in), optional :: socktype !! socket type (default `SOCK_STREAM`; emulation: stream only)
        integer, intent(in), optional :: proto !! protocol number (default 0)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        type(socket_error_type) :: local
        integer :: fam
        integer :: kind
        integer :: protocol
        integer(c_int) :: rc

        if (present(family)) then
            fam = family
        else if (SF_IS_WINDOWS) then
            fam = AF_INET
        else
            fam = AF_UNIX
        end if
        kind = SOCK_STREAM
        if (present(socktype)) kind = socktype
        protocol = 0
        if (present(proto)) protocol = proto

        if (fam == AF_UNIX) then
            if (SF_IS_WINDOWS) then
                call sf_raise(err, SF_EAFNOSUPPORT, SF_KIND_INVALID_ARG, &
                              "socketpair: AF_UNIX pairs are not supported on Windows; use AF_INET")
                return
            end if
            call sf_os_socketpair(int(fam, c_int), int(kind, c_int), int(protocol, c_int), first%fd, second%fd, rc)
            if (rc /= 0) then
                call sf_raise_os(err, rc, "socketpair")
                return
            end if
            first%family = fam
            first%socktype = kind
            first%proto = protocol
            second%family = fam
            second%socktype = kind
            second%proto = protocol
            ! socketpair sockets start blocking; apply the default timeout
            call first%settimeout(getdefaulttimeout(), local)
            if (local%ok()) call second%settimeout(getdefaulttimeout(), local)
            if (.not. local%ok()) then
                call close_pair(first, second)
                call sf_forward(err, local)
            end if
            return
        end if

        if (fam /= AF_INET) then
            if (fam /= AF_INET6) then
                call sf_raise(err, SF_EAFNOSUPPORT, SF_KIND_INVALID_ARG, &
                              "socketpair: family must be AF_UNIX, AF_INET or AF_INET6")
                return
            end if
        end if
        if (kind /= SOCK_STREAM) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "socketpair: only SOCK_STREAM can be emulated")
            return
        end if
        call emulated_socketpair(first, second, fam, protocol, local)
        if (.not. local%ok()) call sf_forward(err, local)
    end subroutine socketpair

    subroutine emulated_socketpair(first, second, family, protocol, err)
        !! Python's `_fallback_socketpair`: connect two sockets through a
        !! temporary loopback listener, then check they are each other's peers
        !! (so no other process slipped in a connection).
        type(socket_type), intent(out) :: first !! the accepted end
        type(socket_type), intent(out) :: second !! the connecting end
        integer, intent(in) :: family !! `AF_INET` or `AF_INET6`
        integer, intent(in) :: protocol !! protocol number
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        type(socket_type) :: listener
        type(sockaddr_type) :: listen_addr
        type(sockaddr_type) :: first_local
        type(sockaddr_type) :: first_peer
        type(sockaddr_type) :: second_local
        type(sockaddr_type) :: second_peer
        type(socket_error_type) :: local
        type(socket_error_type) :: ignored
        real(dp) :: timeout

        call socket(listener, family, SOCK_STREAM, protocol, local)
        if (.not. local%ok()) then
            call sf_forward(err, local)
            return
        end if
        if (family == AF_INET6) then
            call listener%bind("::1", 0, local)
        else
            call listener%bind("127.0.0.1", 0, local)
        end if
        if (local%ok()) call listener%listen(1, local)
        if (local%ok()) call listener%getsockname(listen_addr, local)
        if (local%ok()) call socket(second, family, SOCK_STREAM, protocol, local)
        if (local%ok()) then
            ! connect without blocking, accept, then restore the default timeout
            timeout = second%gettimeout()
            call second%settimeout(0.0_dp, local)
            if (local%ok()) call second%connect(listen_addr, local)
            if (local%code == SF_EINPROGRESS) local = socket_error_type()
            if (local%ok()) call second%settimeout(timeout, local)
        end if
        if (local%ok()) call listener%accept(first, err=local)
        call listener%close(ignored)
        if (local%ok()) call first%getsockname(first_local, local)
        if (local%ok()) call first%getpeername(first_peer, local)
        if (local%ok()) call second%getsockname(second_local, local)
        if (local%ok()) call second%getpeername(second_peer, local)
        if (.not. local%ok()) then
            call close_pair(first, second)
            call sf_forward(err, local)
            return
        end if
        if (.not. (first_local == second_peer)) then
            call close_pair(first, second)
            call sf_raise(err, SF_ECONNABORTED, SF_KIND_OS, "socketpair: unexpected peer connection")
            return
        end if
        if (.not. (second_local == first_peer)) then
            call close_pair(first, second)
            call sf_raise(err, SF_ECONNABORTED, SF_KIND_OS, "socketpair: unexpected peer connection")
        end if
    end subroutine emulated_socketpair

    subroutine close_pair(first, second)
        !! Close both sockets of a failed `socketpair`, ignoring errors.
        type(socket_type), intent(inout) :: first !! one end
        type(socket_type), intent(inout) :: second !! the other end

        type(socket_error_type) :: ignored

        call first%close(ignored)
        call second%close(ignored)
    end subroutine close_pair

    subroutine remove_socket_file(path, err)
        !! Remove the file of a Unix socket bound to `path` (Python
        !! `os.unlink(path)`). Closing the socket does not remove it, and
        !! `bind` fails while it exists, so servers usually call this before
        !! `bind` and after `close`. A missing file is not an error. A Linux
        !! abstract name (starting with `achar(0)`) has no file: nothing is
        !! done.
        character(len=*), intent(in) :: path !! the socket path
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(c_int) :: rc

        if (len(path) == 0) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "remove_socket_file: the path is empty")
            return
        end if
        if (path(1:1) == achar(0)) return
        call sf_os_unlink(sf_c_string(path), rc)
        if (rc == OS_ENOENT) return
        if (rc /= 0) call sf_raise_os(err, rc, "remove_socket_file "//path)
    end subroutine remove_socket_file

    function has_ipv6() result(available)
        !! True if this machine can create IPv6 sockets (Python
        !! `socket.has_ipv6`, but checked at run time).
        logical :: available !! true if an `AF_INET6` socket can be created

        type(socket_type) :: s
        type(socket_error_type) :: local
        type(socket_error_type) :: ignored

        call socket(s, AF_INET6, SOCK_STREAM, err=local)
        available = local%ok()
        call s%close(ignored)
    end function has_ipv6

    function has_dualstack_ipv6() result(available)
        !! True if one `AF_INET6` TCP socket can accept both IPv4 and IPv6
        !! connections (Python `socket.has_dualstack_ipv6()`).
        logical :: available !! true if `IPV6_V6ONLY` can be turned off

        type(socket_type) :: s
        type(socket_error_type) :: local
        type(socket_error_type) :: ignored

        available = .false.
        call socket(s, AF_INET6, SOCK_STREAM, err=local)
        if (.not. local%ok()) return
        call s%setsockopt(IPPROTO_IPV6, IPV6_V6ONLY, 0, local)
        available = local%ok()
        call s%close(ignored)
    end function has_dualstack_ipv6

end module sf_helpers
