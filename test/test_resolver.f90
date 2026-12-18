module test_resolver
    !! Tests for name resolution (`getaddrinfo`, `getnameinfo`,
    !! `gethostname`, `getfqdn`, `gethostbyname`), connecting and binding by
    !! name, `create_connection` and `create_server`.
    !!
    !! Only `localhost` and numeric addresses are resolved, so no network is
    !! needed. Lookups of real external names run only when the environment
    !! variable `SF_NETWORK_TESTS` is `1`.

    use testdrive, only: new_unittest, unittest_type, error_type, check, skip_test
    use socket_fortran
    use test_util, only: error_text, contains_text

    implicit none

    private

    public :: collect_resolver

contains

    subroutine collect_resolver(testsuite)
        !! Register the resolver tests with test-drive.
        type(unittest_type), allocatable, intent(out) :: testsuite(:) !! the tests in this suite

        testsuite = [ &
                    new_unittest("localhost", test_localhost), &
                    new_unittest("numeric_hosts", test_numeric_hosts), &
                    new_unittest("passive_and_loopback", test_passive_and_loopback), &
                    new_unittest("unknown_host", test_unknown_host), &
                    new_unittest("invalid_arguments", test_invalid_arguments), &
                    new_unittest("canonname", test_canonname), &
                    new_unittest("getnameinfo_numeric", test_getnameinfo_numeric), &
                    new_unittest("hostnames", test_hostnames), &
                    new_unittest("gethostbyname", test_gethostbyname), &
                    new_unittest("connect_by_name", test_connect_by_name), &
                    new_unittest("udp_by_name", test_udp_by_name), &
                    new_unittest("create_connection", test_create_connection), &
                    new_unittest("create_connection_tries_all", test_create_connection_tries_all), &
                    new_unittest("create_connection_refused", test_create_connection_refused), &
                    new_unittest("create_server", test_create_server), &
                    new_unittest("create_server_reuse_port", test_create_server_reuse_port), &
                    new_unittest("external_names", test_external_names) &
                    ]
    end subroutine collect_resolver

    subroutine test_localhost(error)
        !! `localhost` resolves to loopback addresses with the requested port.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(addrinfo_type), allocatable :: results(:)
        type(socket_error_type) :: err
        integer :: i

        call getaddrinfo(results, "localhost", 8080, socktype=SOCK_STREAM, err=err)
        call check(error, err%ok(), "getaddrinfo localhost: "//error_text(err))
        if (allocated(error)) return
        call check(error, size(results) > 0, "no results for localhost")
        if (allocated(error)) return
        do i = 1, size(results)
            call check(error, results(i)%socktype, SOCK_STREAM, "socket type")
            if (allocated(error)) return
            call check(error, results(i)%addr%port(), 8080, "port of "//results(i)%addr%to_string())
            if (allocated(error)) return
            call check(error, results(i)%family, results(i)%addr%family(), "family of "//results(i)%addr%to_string())
            if (allocated(error)) return
            if (results(i)%family == AF_INET) then
                call check(error, index(results(i)%addr%host(), "127.") == 1, "IPv4 "//results(i)%addr%host())
            else
                call check(error, results(i)%family, AF_INET6, "family")
                if (allocated(error)) return
                call check(error, results(i)%addr%host(), "::1", "IPv6 localhost")
            end if
            if (allocated(error)) return
        end do
    end subroutine test_localhost

    subroutine test_numeric_hosts(error)
        !! Numeric IPv4 and IPv6 hosts resolve to themselves without DNS.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(addrinfo_type), allocatable :: results(:)

        call getaddrinfo(results, "192.0.2.7", "80", socktype=SOCK_DGRAM, flags=AI_NUMERICHOST)
        call check(error, size(results), 1, "one IPv4 result")
        if (allocated(error)) return
        call check(error, results(1)%family, AF_INET, "IPv4 family")
        if (allocated(error)) return
        call check(error, results(1)%addr%to_string(), "192.0.2.7:80")
        if (allocated(error)) return

        call getaddrinfo(results, "2001:db8::5", 443, socktype=SOCK_STREAM, flags=AI_NUMERICHOST)
        call check(error, size(results), 1, "one IPv6 result")
        if (allocated(error)) return
        call check(error, results(1)%family, AF_INET6, "IPv6 family")
        if (allocated(error)) return
        call check(error, results(1)%addr%to_string(), "[2001:db8::5]:443")
    end subroutine test_numeric_hosts

    subroutine test_passive_and_loopback(error)
        !! No host gives the wildcard address with `AI_PASSIVE` and the
        !! loopback address without it.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(addrinfo_type), allocatable :: results(:)

        call getaddrinfo(results, "", 5000, family=AF_INET, socktype=SOCK_STREAM, flags=AI_PASSIVE)
        call check(error, size(results) > 0, "no passive result")
        if (allocated(error)) return
        call check(error, results(1)%addr%to_string(), "0.0.0.0:5000", "passive address")
        if (allocated(error)) return

        call getaddrinfo(results, "", 5000, family=AF_INET, socktype=SOCK_STREAM)
        call check(error, size(results) > 0, "no loopback result")
        if (allocated(error)) return
        call check(error, results(1)%addr%to_string(), "127.0.0.1:5000", "loopback address")
    end subroutine test_passive_and_loopback

    subroutine test_unknown_host(error)
        !! A failed lookup is a resolver error (`SF_KIND_GAI`). `AI_NUMERICHOST`
        !! makes any name fail without asking DNS, so this is deterministic.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(addrinfo_type), allocatable :: results(:)
        type(socket_error_type) :: err

        call getaddrinfo(results, "localhost", 80, flags=AI_NUMERICHOST, err=err)
        call check(error, .not. err%ok(), "AI_NUMERICHOST accepted a name")
        if (allocated(error)) return
        call check(error, err%kind, SF_KIND_GAI, "kind: "//error_text(err))
        if (allocated(error)) return
        call check(error, err%code, SF_EAI_NONAME, "code: "//error_text(err))
        if (allocated(error)) return
        call check(error, size(results), 0, "results on error")
        if (allocated(error)) return
        call check(error, contains_text(error_text(err), "'localhost'"), error_text(err))
    end subroutine test_unknown_host

    subroutine test_invalid_arguments(error)
        !! Bad ports and unset addresses are rejected before calling the OS.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(addrinfo_type), allocatable :: results(:)
        type(sockaddr_type) :: unset
        type(socket_error_type) :: err
        character(len=:), allocatable :: host
        character(len=:), allocatable :: service

        call getaddrinfo(results, "localhost", 70000, err=err)
        call check(error, err%code, SF_EINVAL, "port 70000: "//error_text(err))
        if (allocated(error)) return
        call check(error, err%kind, SF_KIND_INVALID_ARG, "kind")
        if (allocated(error)) return
        call getnameinfo(unset, host, service, err=err)
        call check(error, err%code, SF_EINVAL, "unset address: "//error_text(err))
    end subroutine test_invalid_arguments

    subroutine test_canonname(error)
        !! `canonname` is always allocated; empty without `AI_CANONNAME`.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(addrinfo_type), allocatable :: results(:)

        call getaddrinfo(results, "127.0.0.1", "", socktype=SOCK_STREAM, flags=AI_NUMERICHOST)
        call check(error, size(results) > 0, "no result")
        if (allocated(error)) return
        call check(error, allocated(results(1)%canonname), "canonname not allocated")
        if (allocated(error)) return
        call check(error, results(1)%canonname, "", "canonname without AI_CANONNAME")
        if (allocated(error)) return

        call getaddrinfo(results, "localhost", "", socktype=SOCK_STREAM, flags=AI_CANONNAME)
        call check(error, size(results) > 0, "no result with AI_CANONNAME")
        if (allocated(error)) return
        call check(error, allocated(results(1)%canonname), "canonname not allocated with AI_CANONNAME")
    end subroutine test_canonname

    subroutine test_getnameinfo_numeric(error)
        !! `NI_NUMERICHOST` and `NI_NUMERICSERV` give the numeric forms.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(sockaddr_type) :: addr
        character(len=:), allocatable :: host
        character(len=:), allocatable :: service

        call make_sockaddr(addr, "127.0.0.1", 8080)
        call getnameinfo(addr, host, service, ior(NI_NUMERICHOST, NI_NUMERICSERV))
        call check(error, host, "127.0.0.1", "IPv4 host")
        if (allocated(error)) return
        call check(error, service, "8080", "IPv4 service")
        if (allocated(error)) return

        call make_sockaddr(addr, "2001:db8::1", 443)
        call getnameinfo(addr, host, service, ior(NI_NUMERICHOST, NI_NUMERICSERV))
        call check(error, host, "2001:db8::1", "IPv6 host")
        if (allocated(error)) return
        call check(error, service, "443", "IPv6 service")
    end subroutine test_getnameinfo_numeric

    subroutine test_hostnames(error)
        !! `gethostname` and `getfqdn` return non-empty names.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_error_type) :: err
        character(len=:), allocatable :: name

        name = gethostname(err)
        call check(error, err%ok(), "gethostname: "//error_text(err))
        if (allocated(error)) return
        call check(error, len(name) > 0, "empty host name")
        if (allocated(error)) return
        call check(error, len(name) < 256, "host name too long: "//name)
        if (allocated(error)) return
        ! only localhost: the machine's own name may need slow DNS lookups
        call check(error, len(getfqdn("localhost")) > 0, "empty getfqdn('localhost')")
    end subroutine test_hostnames

    subroutine test_gethostbyname(error)
        !! `gethostbyname` returns dotted IPv4 text, with Python's special names.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        character(len=:), allocatable :: address

        call check(error, gethostbyname("127.0.0.1"), "127.0.0.1", "numeric")
        if (allocated(error)) return
        call check(error, gethostbyname(""), "0.0.0.0", "empty name")
        if (allocated(error)) return
        call check(error, gethostbyname("<broadcast>"), "255.255.255.255", "<broadcast>")
        if (allocated(error)) return
        address = gethostbyname("localhost")
        call check(error, index(address, "127.") == 1, "localhost is "//address)
    end subroutine test_gethostbyname

    subroutine listen_loopback(error, server, port)
        !! A TCP socket listening on 127.0.0.1 with an OS-chosen port.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        type(socket_type), intent(out) :: server !! the listening socket
        integer, intent(out) :: port !! its port

        type(sockaddr_type) :: addr
        type(socket_error_type) :: err

        port = 0
        call socket(server, AF_INET, SOCK_STREAM, err=err)
        if (err%ok()) call server%bind("127.0.0.1", 0, err)
        if (err%ok()) call server%listen(err=err)
        if (err%ok()) call server%getsockname(addr, err)
        call check(error, err%ok(), "listening on 127.0.0.1: "//error_text(err))
        port = addr%port()
    end subroutine listen_loopback

    subroutine test_connect_by_name(error)
        !! `connect("localhost", port)` resolves the name in the socket's family.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: server
        type(socket_type) :: client
        type(socket_type) :: conn
        type(sockaddr_type) :: peer
        type(socket_error_type) :: err
        integer :: port

        call listen_loopback(error, server, port)
        if (allocated(error)) return
        call socket(client, AF_INET, SOCK_STREAM)
        call client%connect("localhost", port, err)
        call check(error, err%ok(), "connect to localhost: "//error_text(err))
        if (allocated(error)) return
        call server%accept(conn, peer)
        call check(error, peer%host(), "127.0.0.1", "peer address")
        call conn%close()
        call client%close()
        call server%close()
    end subroutine test_connect_by_name

    subroutine test_udp_by_name(error)
        !! `bind` and `sendto` accept `localhost`.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: a
        type(socket_type) :: b
        type(sockaddr_type) :: addr_b
        type(sockaddr_type) :: sender
        type(socket_error_type) :: err
        character(len=:), allocatable :: data

        call socket(a, AF_INET, SOCK_DGRAM)
        call socket(b, AF_INET, SOCK_DGRAM)
        call b%bind("localhost", 0, err)
        call check(error, err%ok(), "bind to localhost: "//error_text(err))
        if (allocated(error)) return
        call b%getsockname(addr_b)
        call check(error, addr_b%host(), "127.0.0.1", "bound address")
        if (allocated(error)) return
        call a%sendto("by name", "localhost", addr_b%port(), err=err)
        call check(error, err%ok(), "sendto localhost: "//error_text(err))
        if (allocated(error)) return
        call b%recvfrom(data, 100, sender)
        call check(error, data, "by name", "datagram")
        call a%close()
        call b%close()
    end subroutine test_udp_by_name

    subroutine test_create_connection(error)
        !! `create_connection` connects to a numeric host, and data flows.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: server
        type(socket_type) :: client
        type(socket_type) :: conn
        type(socket_error_type) :: err
        character(len=:), allocatable :: data
        integer :: port

        call listen_loopback(error, server, port)
        if (allocated(error)) return
        call create_connection(client, "127.0.0.1", port, err=err)
        call check(error, err%ok(), "create_connection: "//error_text(err))
        if (allocated(error)) return
        call check(error, client%family, AF_INET, "family")
        if (allocated(error)) return
        call server%accept(conn)
        call client%sendall("hello")
        call conn%recv(data, 100)
        call check(error, data, "hello", "data")
        call conn%close()
        call client%close()
        call server%close()
    end subroutine test_create_connection

    subroutine test_create_connection_tries_all(error)
        !! `localhost` may resolve to `::1` first; the server listens on IPv4
        !! only, so `create_connection` must go on to `127.0.0.1`.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: server
        type(socket_type) :: client
        type(socket_type) :: conn
        type(socket_error_type) :: err
        integer :: port

        call listen_loopback(error, server, port)
        if (allocated(error)) return
        call create_connection(client, "localhost", port, err=err)
        call check(error, err%ok(), "create_connection to localhost: "//error_text(err))
        if (allocated(error)) return
        call check(error, client%family, AF_INET, "connected over IPv4")
        if (allocated(error)) return
        call server%accept(conn)
        call conn%close()
        call client%close()
        call server%close()
    end subroutine test_create_connection_tries_all

    subroutine test_create_connection_refused(error)
        !! With no listener, the last connection error is reported.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: server
        type(socket_type) :: client
        type(socket_error_type) :: err
        integer :: port

        call listen_loopback(error, server, port)
        if (allocated(error)) return
        call server%close() ! nothing listens on `port` any more
        call create_connection(client, "127.0.0.1", port, err=err)
        call check(error, err%code, SF_ECONNREFUSED, "code: "//error_text(err))
        if (allocated(error)) return
        call check(error, .not. client%is_open(), "socket left open after failure")
    end subroutine test_create_connection_refused

    subroutine test_create_server(error)
        !! `create_server` returns a listening socket on an OS-chosen port.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: server
        type(socket_type) :: client
        type(socket_type) :: conn
        type(sockaddr_type) :: addr
        type(socket_error_type) :: err
        integer :: reuse

        call create_server(server, "127.0.0.1", 0, err=err)
        call check(error, err%ok(), "create_server: "//error_text(err))
        if (allocated(error)) return
        call server%getsockname(addr)
        call check(error, addr%port() > 0, "port not assigned")
        if (allocated(error)) return
        call check(error, server%family, AF_INET, "family")
        if (allocated(error)) return
        call server%getsockopt(SOL_SOCKET, SO_REUSEADDR, reuse)
        if (SF_IS_WINDOWS) then
            call check(error, reuse, 0, "SO_REUSEADDR must stay off on Windows")
        else
            call check(error, reuse /= 0, "SO_REUSEADDR not set")
        end if
        if (allocated(error)) return
        call create_connection(client, "127.0.0.1", addr%port())
        call server%accept(conn)
        call conn%close()
        call client%close()
        call server%close()
    end subroutine test_create_server

    subroutine test_create_server_reuse_port(error)
        !! With `reuse_port`, two servers share a port (POSIX); on Windows,
        !! which has no `SO_REUSEPORT`, the request is refused.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: first
        type(socket_type) :: second
        type(sockaddr_type) :: addr
        type(socket_error_type) :: err

        call create_server(first, "127.0.0.1", 0, reuse_port=.true., err=err)
        if (SO_REUSEPORT == SF_UNSUPPORTED) then
            call check(error, err%code, SF_ENOTSUP, "reuse_port on Windows: "//error_text(err))
            return
        end if
        call check(error, err%ok(), "first server: "//error_text(err))
        if (allocated(error)) return
        call first%getsockname(addr)
        call create_server(second, "127.0.0.1", addr%port(), reuse_port=.true., err=err)
        call check(error, err%ok(), "second server on the same port: "//error_text(err))
        call second%close()
        call first%close()
    end subroutine test_create_server_reuse_port

    subroutine test_external_names(error)
        !! Real DNS lookups; only with `SF_NETWORK_TESTS=1`.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(addrinfo_type), allocatable :: results(:)
        type(socket_error_type) :: err
        character(len=8) :: value
        integer :: status

        call get_environment_variable("SF_NETWORK_TESTS", value, status=status)
        if (status /= 0) then
            call skip_test(error, "set SF_NETWORK_TESTS=1 to run DNS lookups")
            return
        end if
        if (trim(value) /= "1") then
            call skip_test(error, "set SF_NETWORK_TESTS=1 to run DNS lookups")
            return
        end if
        call getaddrinfo(results, "example.com", 80, socktype=SOCK_STREAM, err=err)
        call check(error, err%ok(), "example.com: "//error_text(err))
        if (allocated(error)) return
        call check(error, size(results) > 0, "no addresses for example.com")
        if (allocated(error)) return
        call getaddrinfo(results, "nonexistent.invalid", 80, err=err)
        call check(error, err%kind, SF_KIND_GAI, "nonexistent.invalid: "//error_text(err))
    end subroutine test_external_names

end module test_resolver
