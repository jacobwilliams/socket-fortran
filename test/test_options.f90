module test_options
    !! Socket options: integer, logical, `linger_type` and byte values; the
    !! multicast request structures; unsupported options; interface names.

    use testdrive, only: new_unittest, unittest_type, error_type, check, skip_test
    use socket_fortran
    use sf_kinds, only: int8, int32
    use test_util, only: error_text, ipv6_loopback_available

    implicit none

    private

    public :: collect_options

contains

    subroutine collect_options(testsuite)
        !! Register the socket option tests with test-drive.
        type(unittest_type), allocatable, intent(out) :: testsuite(:) !! the tests in this suite

        testsuite = [ &
                    new_unittest("logical_options", test_logical_options), &
                    new_unittest("tcp_keepalive_options", test_tcp_keepalive_options), &
                    new_unittest("buffer_sizes", test_buffer_sizes), &
                    new_unittest("linger", test_linger), &
                    new_unittest("ip_options", test_ip_options), &
                    new_unittest("ipv6_options", test_ipv6_options), &
                    new_unittest("read_only_options", test_read_only_options), &
                    new_unittest("unsupported_option", test_unsupported_option), &
                    new_unittest("bytes_options", test_bytes_options), &
                    new_unittest("closed_socket", test_closed_socket), &
                    new_unittest("membership_requests", test_membership_requests), &
                    new_unittest("interface_names", test_interface_names) &
                    ]
    end subroutine collect_options

    subroutine require_ok(error, err, what)
        !! Fail the test if `err` holds an error.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        type(socket_error_type), intent(in) :: err !! status of the last call
        character(len=*), intent(in) :: what !! the call, for the failure message

        call check(error, err%ok(), what//": "//error_text(err))
    end subroutine require_ok

    subroutine check_flag(error, sock, level, optname, name)
        !! Turn an on/off option on and off, reading it back each time.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        type(socket_type), intent(inout) :: sock !! the socket
        integer, intent(in) :: level !! option level
        integer, intent(in) :: optname !! option name
        character(len=*), intent(in) :: name !! option name, for messages

        type(socket_error_type) :: err
        logical :: value

        call sock%setsockopt(level, optname, .true., err)
        call require_ok(error, err, "set "//name)
        if (allocated(error)) return
        call sock%getsockopt(level, optname, value, err)
        call require_ok(error, err, "get "//name)
        if (allocated(error)) return
        call check(error, value, name//" is not on")
        if (allocated(error)) return
        call sock%setsockopt(level, optname, .false., err)
        call require_ok(error, err, "clear "//name)
        if (allocated(error)) return
        call sock%getsockopt(level, optname, value, err)
        call require_ok(error, err, "get "//name)
        if (allocated(error)) return
        call check(error, .not. value, name//" is not off")
    end subroutine check_flag

    subroutine check_int(error, sock, level, optname, value, name)
        !! Set an integer option and read the same value back.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        type(socket_type), intent(inout) :: sock !! the socket
        integer, intent(in) :: level !! option level
        integer, intent(in) :: optname !! option name
        integer, intent(in) :: value !! the value to set
        character(len=*), intent(in) :: name !! option name, for messages

        type(socket_error_type) :: err
        integer :: got

        call sock%setsockopt(level, optname, value, err)
        call require_ok(error, err, "set "//name)
        if (allocated(error)) return
        call sock%getsockopt(level, optname, got, err)
        call require_ok(error, err, "get "//name)
        if (allocated(error)) return
        call check(error, got, value, name)
    end subroutine check_int

    subroutine test_logical_options(error)
        !! On/off options read back as set.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: tcp
        type(socket_type) :: udp
        type(socket_error_type) :: err

        call socket(tcp, AF_INET, SOCK_STREAM, err=err)
        call require_ok(error, err, "socket")
        if (.not. allocated(error)) call check_flag(error, tcp, SOL_SOCKET, SO_REUSEADDR, "SO_REUSEADDR")
        if (.not. allocated(error)) call check_flag(error, tcp, SOL_SOCKET, SO_KEEPALIVE, "SO_KEEPALIVE")
        if (.not. allocated(error)) call check_flag(error, tcp, IPPROTO_TCP, TCP_NODELAY, "TCP_NODELAY")
        if (.not. allocated(error)) call check_flag(error, tcp, SOL_SOCKET, SO_OOBINLINE, "SO_OOBINLINE")
        if (.not. allocated(error)) then
            call socket(udp, AF_INET, SOCK_DGRAM, err=err)
            call require_ok(error, err, "socket")
        end if
        if (.not. allocated(error)) call check_flag(error, udp, SOL_SOCKET, SO_BROADCAST, "SO_BROADCAST")
        if (.not. allocated(error)) call check_flag(error, udp, IPPROTO_IP, IP_MULTICAST_LOOP, "IP_MULTICAST_LOOP")
        call tcp%close()
        call udp%close()
    end subroutine test_logical_options

    subroutine test_tcp_keepalive_options(error)
        !! The TCP keep-alive timing options read back as set.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: s
        type(socket_error_type) :: err

        call socket(s, AF_INET, SOCK_STREAM, err=err)
        call require_ok(error, err, "socket")
        if (.not. allocated(error)) call check_int(error, s, IPPROTO_TCP, TCP_KEEPIDLE, 75, "TCP_KEEPIDLE")
        if (.not. allocated(error)) call check_int(error, s, IPPROTO_TCP, TCP_KEEPINTVL, 9, "TCP_KEEPINTVL")
        if (.not. allocated(error)) call check_int(error, s, IPPROTO_TCP, TCP_KEEPCNT, 4, "TCP_KEEPCNT")
        call s%close()
    end subroutine test_tcp_keepalive_options

    subroutine test_buffer_sizes(error)
        !! `SO_RCVBUF` and `SO_SNDBUF` are at least what was asked for (Linux
        !! doubles the value for its own bookkeeping).
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: s
        type(socket_error_type) :: err
        integer :: nbytes

        call socket(s, AF_INET, SOCK_STREAM, err=err)
        call require_ok(error, err, "socket")
        if (.not. allocated(error)) then
            call s%setsockopt(SOL_SOCKET, SO_RCVBUF, 65536, err)
            call require_ok(error, err, "set SO_RCVBUF")
        end if
        if (.not. allocated(error)) then
            call s%getsockopt(SOL_SOCKET, SO_RCVBUF, nbytes, err)
            call require_ok(error, err, "get SO_RCVBUF")
        end if
        if (.not. allocated(error)) call check(error, nbytes >= 65536, "SO_RCVBUF smaller than requested")
        if (.not. allocated(error)) then
            call s%setsockopt(SOL_SOCKET, SO_SNDBUF, 32768, err)
            call require_ok(error, err, "set SO_SNDBUF")
        end if
        if (.not. allocated(error)) then
            call s%getsockopt(SOL_SOCKET, SO_SNDBUF, nbytes, err)
            call require_ok(error, err, "get SO_SNDBUF")
        end if
        if (.not. allocated(error)) call check(error, nbytes >= 32768, "SO_SNDBUF smaller than requested")
        call s%close()
    end subroutine test_buffer_sizes

    subroutine test_linger(error)
        !! `SO_LINGER` with `linger_type` reads back as set; bad values and a
        !! `linger_type` for another option are rejected.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: s
        type(socket_error_type) :: err
        type(linger_type) :: value

        call socket(s, AF_INET, SOCK_STREAM, err=err)
        call require_ok(error, err, "socket")
        if (.not. allocated(error)) then
            call s%getsockopt(SOL_SOCKET, SO_LINGER, value, err)
            call require_ok(error, err, "get default SO_LINGER")
        end if
        if (.not. allocated(error)) call check(error, .not. value%enabled, "linger is on by default")
        if (.not. allocated(error)) then
            call s%setsockopt(SOL_SOCKET, SO_LINGER, linger_type(.true., 7), err)
            call require_ok(error, err, "set SO_LINGER")
        end if
        if (.not. allocated(error)) then
            call s%getsockopt(SOL_SOCKET, SO_LINGER, value, err)
            call require_ok(error, err, "get SO_LINGER")
        end if
        if (.not. allocated(error)) call check(error, value%enabled, "linger not enabled")
        if (.not. allocated(error)) call check(error, value%seconds, 7, "linger seconds")
        if (.not. allocated(error)) then
            call s%setsockopt(SOL_SOCKET, SO_LINGER, linger_type(.true., -1), err)
            call check(error, err%code, SF_EINVAL, "negative linger: "//error_text(err))
        end if
        if (.not. allocated(error)) then
            call s%setsockopt(SOL_SOCKET, SO_KEEPALIVE, linger_type(.true., 1), err)
            call check(error, err%code, SF_EINVAL, "linger_type for SO_KEEPALIVE: "//error_text(err))
        end if
        call s%close()
    end subroutine test_linger

    subroutine test_ip_options(error)
        !! IPv4 options read back as set.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: s
        type(socket_error_type) :: err

        call socket(s, AF_INET, SOCK_DGRAM, err=err)
        call require_ok(error, err, "socket")
        if (.not. allocated(error)) call check_int(error, s, IPPROTO_IP, IP_TTL, 42, "IP_TTL")
        if (.not. allocated(error)) call check_int(error, s, IPPROTO_IP, IP_MULTICAST_TTL, 5, "IP_MULTICAST_TTL")
        if (.not. allocated(error)) then
            call s%set_multicast_interface("127.0.0.1", err)
            call require_ok(error, err, "set_multicast_interface")
        end if
        if (.not. allocated(error)) then
            call s%set_multicast_interface("", err)
            call require_ok(error, err, "set_multicast_interface to the default")
        end if
        call s%close()
    end subroutine test_ip_options

    subroutine test_ipv6_options(error)
        !! IPv6 options read back as set.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: s
        type(socket_error_type) :: err

        if (.not. ipv6_loopback_available()) then
            call skip_test(error, "IPv6 loopback is not available")
            return
        end if
        call socket(s, AF_INET6, SOCK_DGRAM, err=err)
        call require_ok(error, err, "socket")
        if (.not. allocated(error)) call check_int(error, s, IPPROTO_IPV6, IPV6_UNICAST_HOPS, 33, "IPV6_UNICAST_HOPS")
        if (.not. allocated(error)) call check_int(error, s, IPPROTO_IPV6, IPV6_MULTICAST_HOPS, 3, "IPV6_MULTICAST_HOPS")
        if (.not. allocated(error)) then
            call check_flag(error, s, IPPROTO_IPV6, IPV6_MULTICAST_LOOP, "IPV6_MULTICAST_LOOP")
        end if
        if (.not. allocated(error)) call check_flag(error, s, IPPROTO_IPV6, IPV6_V6ONLY, "IPV6_V6ONLY")
        call s%close()
    end subroutine test_ipv6_options

    subroutine test_read_only_options(error)
        !! `SO_TYPE` gives the socket type; `SO_ACCEPTCONN` turns on with
        !! `listen` (macOS cannot read it: `ENOPROTOOPT`).
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: s
        type(socket_error_type) :: err
        integer :: value
        logical :: listening

        call socket(s, AF_INET, SOCK_STREAM, err=err)
        call require_ok(error, err, "socket")
        if (.not. allocated(error)) then
            call s%getsockopt(SOL_SOCKET, SO_TYPE, value, err)
            call require_ok(error, err, "get SO_TYPE")
        end if
        if (.not. allocated(error)) call check(error, value, SOCK_STREAM, "SO_TYPE")
        if (.not. allocated(error)) then
            call s%getsockopt(SOL_SOCKET, SO_ACCEPTCONN, listening, err)
            if (SF_PLATFORM_NAME == "macos") then
                call check(error, err%code, SF_ENOPROTOOPT, "SO_ACCEPTCONN on macOS: "//error_text(err))
                call s%close()
                return
            end if
            call require_ok(error, err, "get SO_ACCEPTCONN")
        end if
        if (.not. allocated(error)) call check(error, .not. listening, "listening before listen")
        if (.not. allocated(error)) then
            call s%bind("127.0.0.1", 0, err)
            call require_ok(error, err, "bind")
        end if
        if (.not. allocated(error)) then
            call s%listen(err=err)
            call require_ok(error, err, "listen")
        end if
        if (.not. allocated(error)) then
            call s%getsockopt(SOL_SOCKET, SO_ACCEPTCONN, listening, err)
            call require_ok(error, err, "get SO_ACCEPTCONN")
        end if
        if (.not. allocated(error)) call check(error, listening, "not listening after listen")
        call s%close()
    end subroutine test_read_only_options

    subroutine test_unsupported_option(error)
        !! An option the platform lacks (`SF_UNSUPPORTED`) gives `SF_ENOTSUP`
        !! without calling the OS.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: s
        type(socket_error_type) :: err
        integer :: value

        call socket(s, AF_INET, SOCK_STREAM, err=err)
        call require_ok(error, err, "socket")
        if (.not. allocated(error)) then
            call s%setsockopt(SOL_SOCKET, SF_UNSUPPORTED, 1, err)
            call check(error, err%code, SF_ENOTSUP, "set: "//error_text(err))
        end if
        if (.not. allocated(error)) then
            call s%getsockopt(SOL_SOCKET, SF_UNSUPPORTED, value, err)
            call check(error, err%code, SF_ENOTSUP, "get: "//error_text(err))
        end if
        if (.not. allocated(error)) then
            call s%setsockopt(SOL_SOCKET, SO_EXCLUSIVEADDRUSE, .true., err)
            if (SF_IS_WINDOWS) then
                call require_ok(error, err, "SO_EXCLUSIVEADDRUSE on Windows")
            else
                call check(error, err%code, SF_ENOTSUP, "SO_EXCLUSIVEADDRUSE: "//error_text(err))
            end if
        end if
        call s%close()
    end subroutine test_unsupported_option

    subroutine test_bytes_options(error)
        !! The byte forms of `setsockopt` and `getsockopt` (Python's
        !! `bytes` values) agree with the integer forms.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: s
        type(socket_error_type) :: err
        integer(int8), allocatable :: bytes(:)
        integer :: value

        call socket(s, AF_INET, SOCK_DGRAM, err=err)
        call require_ok(error, err, "socket")
        if (.not. allocated(error)) then
            call s%setsockopt(IPPROTO_IP, IP_TTL, transfer(17_int32, [0_int8]), err)
            call require_ok(error, err, "set IP_TTL bytes")
        end if
        if (.not. allocated(error)) then
            call s%getsockopt(IPPROTO_IP, IP_TTL, value, err)
            call require_ok(error, err, "get IP_TTL")
        end if
        if (.not. allocated(error)) call check(error, value, 17, "IP_TTL set from bytes")
        if (.not. allocated(error)) then
            call s%getsockopt(IPPROTO_IP, IP_TTL, bytes, 4, err)
            call require_ok(error, err, "get IP_TTL bytes")
        end if
        if (.not. allocated(error)) call check(error, size(bytes), 4, "IP_TTL byte count")
        if (.not. allocated(error)) call check(error, transfer(bytes, 0_int32), 17_int32, "IP_TTL from bytes")
        if (.not. allocated(error)) then
            call s%getsockopt(IPPROTO_IP, IP_TTL, bytes, 0, err)
            call check(error, err%code, SF_EINVAL, "buflen 0: "//error_text(err))
        end if
        call s%close()
    end subroutine test_bytes_options

    subroutine test_closed_socket(error)
        !! Options of a closed socket report `SF_ECLOSED`.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: s
        type(socket_error_type) :: err
        logical :: value

        call s%getsockopt(SOL_SOCKET, SO_KEEPALIVE, value, err)
        call check(error, err%is_closed(), "get on a closed socket: "//error_text(err))
        if (allocated(error)) return
        call s%setsockopt(SOL_SOCKET, SO_LINGER, linger_type(), err)
        call check(error, err%is_closed(), "set on a closed socket: "//error_text(err))
    end subroutine test_closed_socket

    subroutine test_membership_requests(error)
        !! `make_ip_mreq` and `make_ipv6_mreq` lay out the C structures.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        integer(int8), allocatable :: mreq(:)
        type(socket_error_type) :: err

        call make_ip_mreq(mreq, "239.1.2.3", "127.0.0.1", err)
        call require_ok(error, err, "make_ip_mreq")
        if (allocated(error)) return
        call check(error, all(mreq == [int(239 - 256, int8), 1_int8, 2_int8, 3_int8, 127_int8, 0_int8, 0_int8, 1_int8]), &
                   "ip_mreq bytes")
        if (allocated(error)) return
        call make_ip_mreq(mreq, "239.1.2.3", err=err)
        call require_ok(error, err, "make_ip_mreq without an interface")
        if (allocated(error)) return
        call check(error, all(mreq(5:8) == 0_int8), "default interface is INADDR_ANY")
        if (allocated(error)) return
        call make_ipv6_mreq(mreq, "ff02::1", 3, err)
        call require_ok(error, err, "make_ipv6_mreq")
        if (allocated(error)) return
        call check(error, size(mreq), 20, "ipv6_mreq size")
        if (allocated(error)) return
        call check(error, mreq(1) == int(255 - 256, int8) .and. mreq(16) == 1_int8, "ipv6_mreq group")
        if (allocated(error)) return
        call check(error, transfer(mreq(17:20), 0_int32), 3_int32, "ipv6_mreq interface")
        if (allocated(error)) return
        call make_ip_mreq(mreq, "not-an-address", err=err)
        call check(error, err%code, SF_EINVAL, "bad group: "//error_text(err))
    end subroutine test_membership_requests

    subroutine test_interface_names(error)
        !! `if_nametoindex` and `if_indextoname` agree on the loopback
        !! interface; unknown names and indexes are errors.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_error_type) :: err
        character(len=:), allocatable :: name
        integer :: ifindex

        if (SF_IS_WINDOWS) then
            ! the loopback pseudo-interface is ifindex 1 ("loopback_0")
            name = if_indextoname(1, err)
            call require_ok(error, err, "if_indextoname(1)")
            if (allocated(error)) return
        else if (SF_PLATFORM_NAME == "linux") then
            name = "lo"
        else
            name = "lo0"
        end if
        ifindex = if_nametoindex(name, err)
        call require_ok(error, err, "if_nametoindex('"//name//"')")
        if (allocated(error)) return
        call check(error, ifindex > 0, "loopback ifindex")
        if (allocated(error)) return
        call check(error, if_indextoname(ifindex, err), name, "if_indextoname round trip")
        if (allocated(error)) return
        ifindex = if_nametoindex("no-such-interface0", err)
        call check(error, err%code, SF_EINVAL, "unknown name: "//error_text(err))
        if (allocated(error)) return
        name = if_indextoname(0, err)
        call check(error, err%code, SF_EINVAL, "ifindex 0: "//error_text(err))
    end subroutine test_interface_names

end module test_options
