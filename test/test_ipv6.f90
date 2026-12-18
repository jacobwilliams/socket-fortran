module test_ipv6
    !! IPv6 tests: loopback connections, `IPV6_V6ONLY`, and a dual-stack
    !! server reached by an IPv4 client. Skipped when this machine has no
    !! IPv6 loopback (some CI containers).

    use testdrive, only: new_unittest, unittest_type, error_type, check, skip_test
    use socket_fortran
    use test_util, only: error_text, ipv6_loopback_available

    implicit none

    private

    public :: collect_ipv6

contains

    subroutine collect_ipv6(testsuite)
        !! Register the IPv6 tests with test-drive.
        type(unittest_type), allocatable, intent(out) :: testsuite(:) !! the tests in this suite

        testsuite = [ &
                    new_unittest("has_ipv6", test_has_ipv6), &
                    new_unittest("resolve_ipv6", test_resolve_ipv6), &
                    new_unittest("loopback_server", test_loopback_server), &
                    new_unittest("v6only_server", test_v6only_server), &
                    new_unittest("dualstack_server", test_dualstack_server) &
                    ]
    end subroutine collect_ipv6

    subroutine require_ipv6(error, available)
        !! Skip the test if this machine has no IPv6 loopback.
        type(error_type), allocatable, intent(out) :: error !! set to "skipped" if IPv6 is unavailable
        logical, intent(out) :: available !! true if the test can run

        available = ipv6_loopback_available()
        if (.not. available) call skip_test(error, "IPv6 loopback (::1) is not available")
    end subroutine require_ipv6

    subroutine test_has_ipv6(error)
        !! `has_ipv6` is true where IPv6 loopback works.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        logical :: available

        call require_ipv6(error, available)
        if (.not. available) return
        call check(error, has_ipv6(), "has_ipv6() is false, but ::1 works")
    end subroutine test_has_ipv6

    subroutine test_resolve_ipv6(error)
        !! `getaddrinfo` restricted to `AF_INET6` returns IPv6 addresses only.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(addrinfo_type), allocatable :: results(:)
        integer :: i
        logical :: available

        call require_ipv6(error, available)
        if (.not. available) return
        call getaddrinfo(results, "::1", 80, family=AF_INET6, socktype=SOCK_STREAM)
        call check(error, size(results), 1, "one result for ::1")
        if (allocated(error)) return
        call check(error, results(1)%addr%to_string(), "[::1]:80")
        if (allocated(error)) return
        call getaddrinfo(results, "", 80, family=AF_INET6, socktype=SOCK_STREAM, flags=AI_PASSIVE)
        do i = 1, size(results)
            call check(error, results(i)%family, AF_INET6, "family of "//results(i)%addr%to_string())
            if (allocated(error)) return
        end do
    end subroutine test_resolve_ipv6

    subroutine test_loopback_server(error)
        !! `create_server` on `::1` and `create_connection` to it.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: server
        type(socket_type) :: client
        type(socket_type) :: conn
        type(sockaddr_type) :: addr
        type(sockaddr_type) :: peer
        type(socket_error_type) :: err
        character(len=:), allocatable :: data
        logical :: available

        call require_ipv6(error, available)
        if (.not. available) return
        call create_server(server, "::1", 0, err=err)
        call check(error, err%ok(), "create_server on ::1: "//error_text(err))
        if (allocated(error)) return
        call check(error, server%family, AF_INET6, "server family")
        if (allocated(error)) return
        call server%getsockname(addr)
        call create_connection(client, "::1", addr%port(), err=err)
        call check(error, err%ok(), "create_connection to ::1: "//error_text(err))
        if (allocated(error)) return
        call server%accept(conn, peer)
        call check(error, peer%host(), "::1", "peer address")
        if (allocated(error)) return
        call client%sendall("over IPv6")
        call conn%recv(data, 100)
        call check(error, data, "over IPv6", "data")
        call conn%close()
        call client%close()
        call server%close()
    end subroutine test_loopback_server

    subroutine test_v6only_server(error)
        !! A plain IPv6 server is IPv6-only: an IPv4 client is refused.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: server
        type(socket_type) :: client
        type(sockaddr_type) :: addr
        type(socket_error_type) :: err
        integer :: v6only
        logical :: available

        call require_ipv6(error, available)
        if (.not. available) return
        call create_server(server, "", 0, family=AF_INET6, err=err)
        call check(error, err%ok(), "create_server on [::]: "//error_text(err))
        if (allocated(error)) return
        call server%getsockopt(IPPROTO_IPV6, IPV6_V6ONLY, v6only)
        call check(error, v6only /= 0, "IPV6_V6ONLY is off")
        if (allocated(error)) return
        call server%getsockname(addr)
        call socket(client, AF_INET, SOCK_STREAM)
        call client%connect("127.0.0.1", addr%port(), err)
        call check(error, err%code, SF_ECONNREFUSED, "IPv4 client: "//error_text(err))
        call client%close()
        call server%close()
    end subroutine test_v6only_server

    subroutine test_dualstack_server(error)
        !! A dual-stack server accepts an IPv4 client, seen as `::ffff:127.0.0.1`.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: server
        type(socket_type) :: client
        type(socket_type) :: conn
        type(sockaddr_type) :: addr
        type(sockaddr_type) :: peer
        type(socket_error_type) :: err
        integer :: v6only
        logical :: available

        call require_ipv6(error, available)
        if (.not. available) return
        if (.not. has_dualstack_ipv6()) then
            call skip_test(error, "dual-stack IPv6 sockets are not supported here")
            return
        end if
        call create_server(server, "", 0, dualstack_ipv6=.true., err=err)
        call check(error, err%ok(), "dual-stack create_server: "//error_text(err))
        if (allocated(error)) return
        call check(error, server%family, AF_INET6, "dual-stack family")
        if (allocated(error)) return
        call server%getsockopt(IPPROTO_IPV6, IPV6_V6ONLY, v6only)
        call check(error, v6only, 0, "IPV6_V6ONLY")
        if (allocated(error)) return
        call server%getsockname(addr)

        call socket(client, AF_INET, SOCK_STREAM)
        call client%connect("127.0.0.1", addr%port(), err)
        call check(error, err%ok(), "IPv4 client: "//error_text(err))
        if (allocated(error)) return
        call server%accept(conn, peer)
        call check(error, peer%host(), "::ffff:127.0.0.1", "IPv4-mapped peer")
        call conn%close()
        call client%close()
        if (allocated(error)) return

        call create_connection(client, "::1", addr%port(), err=err)
        call check(error, err%ok(), "IPv6 client: "//error_text(err))
        if (allocated(error)) return
        call server%accept(conn, peer)
        call check(error, peer%host(), "::1", "IPv6 peer")
        call conn%close()
        call client%close()
        call server%close()
    end subroutine test_dualstack_server

end module test_ipv6
