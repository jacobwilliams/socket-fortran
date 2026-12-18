module test_smoke
    !! Phase 0 smoke tests: platform selection, creating and closing sockets,
    !! the C shim (non-blocking mode and `errno`), and OS error mapping.

    use iso_c_binding, only: c_int
    use testdrive, only: new_unittest, unittest_type, error_type, check
    use socket_fortran
    use sf_c_api, only: sf_os_getsockopt_int, sf_os_set_nonblocking, sf_os_query_nonblocking
    use sf_errors, only: sf_map_os_error
    use sf_platform, only: OS_EINTR, OS_EBADF, OS_EINVAL, OS_EWOULDBLOCK, OS_EINPROGRESS, &
                           OS_ENOTSOCK, OS_EAFNOSUPPORT, OS_ECONNREFUSED

    implicit none

    private

    public :: collect_smoke

contains

    subroutine collect_smoke(testsuite)
        !! Register the smoke tests with test-drive.
        type(unittest_type), allocatable, intent(out) :: testsuite(:) !! the tests in this suite

        testsuite = [ &
                    new_unittest("platform_selected", test_platform_selected), &
                    new_unittest("tcp_open_close", test_tcp_open_close), &
                    new_unittest("udp_open_close", test_udp_open_close), &
                    new_unittest("ipv6_open_close", test_ipv6_open_close), &
                    new_unittest("close_is_idempotent", test_close_is_idempotent), &
                    new_unittest("nonblocking_toggle", test_nonblocking_toggle), &
                    new_unittest("invalid_family_error", test_invalid_family_error), &
                    new_unittest("invalid_protocol_error", test_invalid_protocol_error), &
                    new_unittest("os_error_mapping", test_os_error_mapping) &
                    ]
    end subroutine collect_smoke

    function error_text(err) result(text)
        !! The message of `err`, or an empty string if it has none.
        type(socket_error_type), intent(in) :: err !! the error status
        character(len=:), allocatable :: text !! the message text

        if (allocated(err%message)) then
            text = err%message
        else
            text = ""
        end if
    end function error_text

    subroutine test_platform_selected(error)
        !! Exactly one known platform was selected at build time.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        select case (SF_PLATFORM_NAME)
        case ("linux", "macos", "freebsd")
            call check(error, .not. SF_IS_WINDOWS, "SF_IS_WINDOWS is true on a POSIX platform")
        case ("windows")
            call check(error, SF_IS_WINDOWS, "SF_IS_WINDOWS is false on Windows")
        case default
            call check(error, .false., "unknown platform name: "//SF_PLATFORM_NAME)
        end select
    end subroutine test_platform_selected

    subroutine check_open_close(error, family, socktype)
        !! Create a socket, check that it is open and that `SO_TYPE` matches,
        !! then close it and check that it is closed.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        integer, intent(in) :: family !! address family to test
        integer, intent(in) :: socktype !! socket type to test

        type(socket_type) :: s
        type(socket_error_type) :: err
        integer(c_int) :: value
        integer(c_int) :: rc

        call socket(s, family, socktype, err=err)
        call check(error, err%ok(), "socket() failed: "//error_text(err))
        if (allocated(error)) return

        call check(error, s%is_open(), "socket is not open after creation")
        if (.not. allocated(error)) then
            call sf_os_getsockopt_int(s%fd, SOL_SOCKET, SO_TYPE, value, rc)
            call check(error, int(rc), 0, "getsockopt(SO_TYPE) failed")
        end if
        if (.not. allocated(error)) call check(error, int(value), socktype, "SO_TYPE does not match")

        call s%close(err=err)
        if (.not. allocated(error)) call check(error, err%ok(), "close() failed: "//error_text(err))
        if (.not. allocated(error)) call check(error, .not. s%is_open(), "socket still open after close")
    end subroutine check_open_close

    subroutine test_tcp_open_close(error)
        !! An IPv4 TCP socket can be created and closed.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        call check_open_close(error, AF_INET, SOCK_STREAM)
    end subroutine test_tcp_open_close

    subroutine test_udp_open_close(error)
        !! An IPv4 UDP socket can be created and closed.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        call check_open_close(error, AF_INET, SOCK_DGRAM)
    end subroutine test_udp_open_close

    subroutine test_ipv6_open_close(error)
        !! An IPv6 TCP socket can be created and closed.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        call check_open_close(error, AF_INET6, SOCK_STREAM)
    end subroutine test_ipv6_open_close

    subroutine test_close_is_idempotent(error)
        !! Closing a closed socket, or one that was never opened, does nothing.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: s
        type(socket_error_type) :: err

        call s%close(err=err)
        call check(error, err%ok(), "close() of a never-opened socket failed")
        if (allocated(error)) return

        call socket(s, AF_INET, SOCK_STREAM)
        call s%close()
        call s%close(err=err)
        call check(error, err%ok(), "second close() failed: "//error_text(err))
        if (.not. allocated(error)) call check(error, s%fileno() == -1, "fileno() of a closed socket is not -1")
    end subroutine test_close_is_idempotent

    subroutine test_nonblocking_toggle(error)
        !! The OS socket can be switched to non-blocking mode and back.
        !! On POSIX this exercises `fcntl` through the C shim.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: s
        integer(c_int) :: rc
        logical :: nonblocking
        logical :: supported

        call socket(s, AF_INET, SOCK_STREAM)

        call sf_os_set_nonblocking(s%fd, .true., rc)
        call check(error, int(rc), 0, "set non-blocking failed")
        if (.not. allocated(error)) then
            call sf_os_query_nonblocking(s%fd, nonblocking, supported, rc)
            call check(error, int(rc), 0, "query after set non-blocking failed")
        end if
        if (.not. allocated(error)) then
            if (supported) call check(error, nonblocking, "socket is not non-blocking after set")
        end if

        if (.not. allocated(error)) then
            call sf_os_set_nonblocking(s%fd, .false., rc)
            call check(error, int(rc), 0, "set blocking failed")
        end if
        if (.not. allocated(error)) then
            call sf_os_query_nonblocking(s%fd, nonblocking, supported, rc)
            call check(error, int(rc), 0, "query after set blocking failed")
        end if
        if (.not. allocated(error)) then
            if (supported) call check(error, .not. nonblocking, "socket is still non-blocking")
        end if

        call s%close()
    end subroutine test_nonblocking_toggle

    subroutine test_invalid_family_error(error)
        !! An unsupported address family is reported as an OS error with the
        !! portable code `SF_EAFNOSUPPORT`. On POSIX this exercises `errno`
        !! through the C shim.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        integer, parameter :: bogus_family = 12345 !! not a valid address family on any OS
        type(socket_type) :: s
        type(socket_error_type) :: err

        call socket(s, bogus_family, SOCK_STREAM, err=err)
        call check(error, .not. err%ok(), "socket() with a bogus family succeeded")
        if (.not. allocated(error)) call check(error, .not. s%is_open(), "socket is open after a failure")
        if (.not. allocated(error)) call check(error, err%kind, SF_KIND_OS, "error kind is not SF_KIND_OS")
        if (.not. allocated(error)) call check(error, err%sys_code /= 0, "sys_code is 0")
        if (.not. allocated(error)) call check(error, err%code, SF_EAFNOSUPPORT, &
                                               "unexpected error code; message: "//error_text(err))
        if (.not. allocated(error)) call check(error, len(error_text(err)) > 0, "error message is empty")
        call s%close()
    end subroutine test_invalid_family_error

    subroutine test_invalid_protocol_error(error)
        !! A negative protocol number is rejected before calling the OS.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: s
        type(socket_error_type) :: err

        call socket(s, AF_INET, SOCK_STREAM, proto=-1, err=err)
        call check(error, err%kind, SF_KIND_INVALID_ARG, "error kind is not SF_KIND_INVALID_ARG")
        if (.not. allocated(error)) call check(error, err%code, SF_EINVAL, "error code is not SF_EINVAL")
        if (.not. allocated(error)) call check(error, .not. s%is_open(), "socket is open after a failure")
    end subroutine test_invalid_protocol_error

    subroutine test_os_error_mapping(error)
        !! Every platform error code maps to its portable `SF_E*` code.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        call check(error, sf_map_os_error(0_c_int), SF_OK, "0")
        if (.not. allocated(error)) call check(error, sf_map_os_error(OS_EINTR), SF_EINTR, "EINTR")
        if (.not. allocated(error)) call check(error, sf_map_os_error(OS_EBADF), SF_EBADF, "EBADF")
        if (.not. allocated(error)) call check(error, sf_map_os_error(OS_EINVAL), SF_EINVAL, "EINVAL")
        if (.not. allocated(error)) call check(error, sf_map_os_error(OS_EWOULDBLOCK), SF_EWOULDBLOCK, "EWOULDBLOCK")
        if (.not. allocated(error)) call check(error, sf_map_os_error(OS_EINPROGRESS), SF_EINPROGRESS, "EINPROGRESS")
        if (.not. allocated(error)) call check(error, sf_map_os_error(OS_ENOTSOCK), SF_ENOTSOCK, "ENOTSOCK")
        if (.not. allocated(error)) call check(error, sf_map_os_error(OS_EAFNOSUPPORT), SF_EAFNOSUPPORT, "EAFNOSUPPORT")
        if (.not. allocated(error)) call check(error, sf_map_os_error(OS_ECONNREFUSED), SF_ECONNREFUSED, "ECONNREFUSED")
        if (.not. allocated(error)) call check(error, sf_map_os_error(999999_c_int), SF_EUNKNOWN, "unknown code")
    end subroutine test_os_error_mapping

end module test_smoke
