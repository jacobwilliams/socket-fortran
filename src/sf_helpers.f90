module sf_helpers
    !! Convenience functions built on `socket_type` and the resolver
    !! (Python's `socket.create_connection`, `socket.create_server`,
    !! `socket.has_ipv6` and `socket.has_dualstack_ipv6`).

    use sf_platform, only: SF_IS_WINDOWS, SF_UNSUPPORTED, AF_INET, AF_INET6, SOCK_STREAM, SOL_SOCKET, &
                           SO_REUSEADDR, SO_REUSEPORT, IPPROTO_IPV6, IPV6_V6ONLY
    use sf_errors, only: socket_error_type, sf_raise, sf_forward, SF_EINVAL, SF_ENOTSUP, SF_EAI_NONAME, &
                         SF_KIND_INVALID_ARG, SF_KIND_GAI
    use sf_resolver, only: addrinfo_type, getaddrinfo
    use sf_socket, only: socket_type, socket

    implicit none

    private

    public :: create_connection
    public :: create_server
    public :: has_ipv6
    public :: has_dualstack_ipv6

contains

    subroutine create_connection(sock, host, port, source_host, source_port, err)
        !! Connect a TCP socket to `host`:`port` (Python
        !! `socket.create_connection((host, port), source_address=...)`).
        !!
        !! The host is resolved with `getaddrinfo` (IPv4 and IPv6), and each
        !! address is tried in the order returned, each with a new socket,
        !! until one connects. If none does, the error of the last attempt is
        !! reported. With `source_host` or `source_port`, each socket is bound
        !! to that local address first.
        type(socket_type), intent(out) :: sock !! the connected socket (closed on error)
        character(len=*), intent(in) :: host !! host name or numeric address
        integer, intent(in) :: port !! port number, 1-65535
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
