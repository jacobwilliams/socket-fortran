module test_socketpair
    !! `socketpair`: the native `AF_UNIX` pair on POSIX and the loopback
    !! emulation used on Windows (and for `AF_INET`/`AF_INET6` anywhere).

    use testdrive, only: new_unittest, unittest_type, error_type, check, skip_test
    use socket_fortran
    use test_util, only: error_text, ipv6_loopback_available

    implicit none

    private

    public :: collect_socketpair

contains

    subroutine collect_socketpair(testsuite)
        !! Register the socketpair tests with test-drive.
        type(unittest_type), allocatable, intent(out) :: testsuite(:) !! the tests in this suite

        testsuite = [ &
                    new_unittest("default_family", test_default_family), &
                    new_unittest("inet_emulated", test_inet_emulated), &
                    new_unittest("inet6_emulated", test_inet6_emulated), &
                    new_unittest("unix_datagram", test_unix_datagram), &
                    new_unittest("invalid_arguments", test_invalid_arguments), &
                    new_unittest("default_timeout", test_default_timeout) &
                    ]
    end subroutine collect_socketpair

    subroutine require_ok(error, err, what)
        !! Fail the test if `err` holds an error.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        type(socket_error_type), intent(in) :: err !! status of the last call
        character(len=*), intent(in) :: what !! the call, for the failure message

        call check(error, err%ok(), what//": "//error_text(err))
    end subroutine require_ok

    subroutine exchange(error, a, b)
        !! Send a message each way between the two ends of a pair.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        type(socket_type), intent(inout) :: a !! one end
        type(socket_type), intent(inout) :: b !! the other end

        type(socket_error_type) :: err
        character(len=:), allocatable :: data

        call a%sendall("ping", err=err)
        call require_ok(error, err, "sendall a")
        if (allocated(error)) return
        call b%recv(data, 100, err=err)
        call require_ok(error, err, "recv b")
        if (allocated(error)) return
        call check(error, data, "ping", "a to b")
        if (allocated(error)) return
        call b%sendall("pong", err=err)
        call require_ok(error, err, "sendall b")
        if (allocated(error)) return
        call a%recv(data, 100, err=err)
        call require_ok(error, err, "recv a")
        if (allocated(error)) return
        call check(error, data, "pong", "b to a")
    end subroutine exchange

    subroutine test_default_family(error)
        !! The default pair (`AF_UNIX` on POSIX, `AF_INET` on Windows) is a
        !! connected stream pair.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: a
        type(socket_type) :: b
        type(socket_error_type) :: err

        call socketpair(a, b, err=err)
        call require_ok(error, err, "socketpair")
        if (.not. allocated(error)) then
            if (SF_IS_WINDOWS) then
                call check(error, a%family, AF_INET, "family on Windows")
            else
                call check(error, a%family, AF_UNIX, "family on POSIX")
            end if
        end if
        if (.not. allocated(error)) call check(error, a%socktype, SOCK_STREAM, "socket type")
        if (.not. allocated(error)) call exchange(error, a, b)
        call a%close()
        call b%close()
    end subroutine test_default_family

    subroutine test_inet_emulated(error)
        !! An `AF_INET` pair: the two ends are each other's peers.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: a
        type(socket_type) :: b
        type(sockaddr_type) :: a_local
        type(sockaddr_type) :: b_peer
        type(socket_error_type) :: err

        call socketpair(a, b, AF_INET, err=err)
        call require_ok(error, err, "socketpair")
        if (.not. allocated(error)) call check(error, a%family, AF_INET, "family")
        if (.not. allocated(error)) then
            call a%getsockname(a_local, err)
            call require_ok(error, err, "getsockname")
        end if
        if (.not. allocated(error)) then
            call b%getpeername(b_peer, err)
            call require_ok(error, err, "getpeername")
        end if
        if (.not. allocated(error)) call check(error, a_local == b_peer, "ends are not peers")
        if (.not. allocated(error)) call exchange(error, a, b)
        call a%close()
        call b%close()
    end subroutine test_inet_emulated

    subroutine test_inet6_emulated(error)
        !! An `AF_INET6` pair, if IPv6 loopback works here.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: a
        type(socket_type) :: b
        type(socket_error_type) :: err

        if (.not. ipv6_loopback_available()) then
            call skip_test(error, "IPv6 loopback is not available")
            return
        end if
        call socketpair(a, b, AF_INET6, err=err)
        call require_ok(error, err, "socketpair")
        if (.not. allocated(error)) call check(error, b%family, AF_INET6, "family")
        if (.not. allocated(error)) call exchange(error, a, b)
        call a%close()
        call b%close()
    end subroutine test_inet6_emulated

    subroutine test_unix_datagram(error)
        !! A native `AF_UNIX` datagram pair keeps message boundaries (POSIX);
        !! on Windows `AF_UNIX` pairs are not supported.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: a
        type(socket_type) :: b
        type(socket_error_type) :: err
        character(len=:), allocatable :: data
        integer :: n

        call socketpair(a, b, AF_UNIX, SOCK_DGRAM, err=err)
        if (SF_IS_WINDOWS) then
            call check(error, err%code, SF_EAFNOSUPPORT, "AF_UNIX on Windows: "//error_text(err))
            return
        end if
        call require_ok(error, err, "socketpair")
        if (.not. allocated(error)) then
            call a%send("one", n, err=err)
            call require_ok(error, err, "send one")
        end if
        if (.not. allocated(error)) then
            call a%send("two", n, err=err)
            call require_ok(error, err, "send two")
        end if
        if (.not. allocated(error)) then
            call b%recv(data, 100, err=err)
            call require_ok(error, err, "recv one")
        end if
        if (.not. allocated(error)) call check(error, data, "one", "first datagram")
        if (.not. allocated(error)) then
            call b%recv(data, 100, err=err)
            call require_ok(error, err, "recv two")
        end if
        if (.not. allocated(error)) call check(error, data, "two", "second datagram")
        call a%close()
        call b%close()
    end subroutine test_unix_datagram

    subroutine test_invalid_arguments(error)
        !! The emulation supports stream sockets only, and the family must
        !! be one `socketpair` knows.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: a
        type(socket_type) :: b
        type(socket_error_type) :: err

        call socketpair(a, b, AF_INET, SOCK_DGRAM, err=err)
        call check(error, err%code, SF_EINVAL, "AF_INET datagram pair: "//error_text(err))
        if (allocated(error)) return
        call check(error, .not. a%is_open(), "socket left open")
        if (allocated(error)) return
        call socketpair(a, b, AF_UNSPEC, err=err)
        call check(error, err%code, SF_EAFNOSUPPORT, "AF_UNSPEC pair: "//error_text(err))
    end subroutine test_invalid_arguments

    subroutine test_default_timeout(error)
        !! Both ends get the default timeout. The default is always reset.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: a
        type(socket_type) :: b
        type(socket_error_type) :: err
        real(dp) :: timeouts(2)

        timeouts = 0.0_dp
        call setdefaulttimeout(3.0_dp)
        call socketpair(a, b, err=err)
        call setdefaulttimeout(SF_BLOCKING)
        call require_ok(error, err, "socketpair")
        if (.not. allocated(error)) then
            timeouts = [a%gettimeout(), b%gettimeout()]
            call check(error, all(timeouts == 3.0_dp), "pair did not get the default timeout")
        end if
        call a%close()
        call b%close()
    end subroutine test_default_timeout

end module test_socketpair
