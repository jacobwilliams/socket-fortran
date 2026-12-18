module test_sockaddr
    !! Tests for `sockaddr_type` and `make_sockaddr`: encoding, decoding,
    !! formatting, comparison and input validation.

    use testdrive, only: new_unittest, unittest_type, error_type, check
    use socket_fortran
    use sf_kinds, only: int8, int16, int64
    use sf_platform, only: SOCKADDR_HAS_LEN
    use test_util, only: error_text

    implicit none

    private

    public :: collect_sockaddr

contains

    subroutine collect_sockaddr(testsuite)
        !! Register the sockaddr tests with test-drive.
        type(unittest_type), allocatable, intent(out) :: testsuite(:) !! the tests in this suite

        testsuite = [ &
                    new_unittest("unset_address", test_unset_address), &
                    new_unittest("ipv4_roundtrip", test_ipv4_roundtrip), &
                    new_unittest("ipv4_layout", test_ipv4_layout), &
                    new_unittest("ipv6_roundtrip", test_ipv6_roundtrip), &
                    new_unittest("ipv6_scope_and_flowinfo", test_ipv6_scope_and_flowinfo), &
                    new_unittest("wildcard_addresses", test_wildcard_addresses), &
                    new_unittest("blanks_are_ignored", test_blanks_are_ignored), &
                    new_unittest("equality", test_equality), &
                    new_unittest("invalid_input", test_invalid_input) &
                    ]
    end subroutine collect_sockaddr

    subroutine test_unset_address(error)
        !! A default-initialized address is unset.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(sockaddr_type) :: addr

        call check(error, addr%family(), AF_UNSPEC, "family of an unset address")
        if (allocated(error)) return
        call check(error, addr%port(), 0, "port of an unset address")
        if (allocated(error)) return
        call check(error, addr%host(), "", "host of an unset address")
        if (allocated(error)) return
        call check(error, addr%to_string(), "(unset)", "to_string of an unset address")
    end subroutine test_unset_address

    subroutine test_ipv4_roundtrip(error)
        !! An IPv4 address decodes to what it was built from.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(sockaddr_type) :: addr

        call make_sockaddr(addr, "192.0.2.1", 8080)
        call check(error, addr%family(), AF_INET, "family")
        if (allocated(error)) return
        call check(error, int(addr%len), 16, "length")
        if (allocated(error)) return
        call check(error, addr%host(), "192.0.2.1", "host")
        if (allocated(error)) return
        call check(error, addr%port(), 8080, "port")
        if (allocated(error)) return
        call check(error, addr%to_string(), "192.0.2.1:8080", "to_string")
        if (allocated(error)) return

        call make_sockaddr(addr, "255.255.255.255", 65535)
        call check(error, addr%to_string(), "255.255.255.255:65535", "largest values")
    end subroutine test_ipv4_roundtrip

    subroutine test_ipv4_layout(error)
        !! The encoded bytes match the C `sockaddr_in` layout.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(sockaddr_type) :: addr
        integer(int8), parameter :: expected_body(6) = [int(z'1F', int8), int(z'90', int8), &
                                                        -64_int8, 0_int8, 2_int8, 1_int8]

        call make_sockaddr(addr, "192.0.2.1", 8080) ! port 0x1F90, 192 = -64 as int8
        if (SOCKADDR_HAS_LEN) then
            call check(error, int(addr%raw(1)), 16, "BSD sin_len byte")
            if (allocated(error)) return
            call check(error, int(addr%raw(2)), AF_INET, "BSD sin_family byte")
        else
            call check(error, int(transfer(addr%raw(1:2), 0_int16)), AF_INET, "16-bit sin_family")
        end if
        if (allocated(error)) return
        call check(error, all(addr%raw(3:8) == expected_body), "port and address in network order")
        if (allocated(error)) return
        call check(error, all(addr%raw(9:16) == 0_int8), "sin_zero is zero")
    end subroutine test_ipv4_layout

    subroutine test_ipv6_roundtrip(error)
        !! An IPv6 address decodes to what it was built from.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(sockaddr_type) :: addr

        call make_sockaddr(addr, "2001:DB8::1", 443)
        call check(error, addr%family(), AF_INET6, "family")
        if (allocated(error)) return
        call check(error, int(addr%len), 28, "length")
        if (allocated(error)) return
        call check(error, addr%host(), "2001:db8::1", "host (canonical form)")
        if (allocated(error)) return
        call check(error, addr%port(), 443, "port")
        if (allocated(error)) return
        call check(error, addr%to_string(), "[2001:db8::1]:443", "to_string")
        if (allocated(error)) return
        call check(error, addr%flowinfo(), 0, "flowinfo")
        if (allocated(error)) return
        call check(error, addr%scope_id(), 0_int64, "scope_id")
    end subroutine test_ipv6_roundtrip

    subroutine test_ipv6_scope_and_flowinfo(error)
        !! Scope ids and flow labels are stored and formatted.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(sockaddr_type) :: addr

        call make_sockaddr(addr, "fe80::1%3", 80, flowinfo=5)
        call check(error, addr%scope_id(), 3_int64, "scope from %3")
        if (allocated(error)) return
        call check(error, addr%flowinfo(), 5, "flowinfo")
        if (allocated(error)) return
        call check(error, addr%host(), "fe80::1%3", "host includes the scope")
        if (allocated(error)) return
        call check(error, addr%to_string(), "[fe80::1%3]:80", "to_string")
        if (allocated(error)) return

        call make_sockaddr(addr, "fe80::1%3", 80, scope_id=4000000000_int64)
        call check(error, addr%scope_id(), 4000000000_int64, "scope_id argument overrides %3 (and may exceed 2**31)")
        if (allocated(error)) return

        call make_sockaddr(addr, "::1", 80, flowinfo=1048575)
        call check(error, addr%flowinfo(), 1048575, "largest flow label")
    end subroutine test_ipv6_scope_and_flowinfo

    subroutine test_wildcard_addresses(error)
        !! An empty host means the wildcard address of the family.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(sockaddr_type) :: addr

        call make_sockaddr(addr, "", 0)
        call check(error, addr%to_string(), "0.0.0.0:0", "IPv4 wildcard")
        if (allocated(error)) return
        call make_sockaddr(addr, "", 9, family=AF_INET6)
        call check(error, addr%to_string(), "[::]:9", "IPv6 wildcard")
    end subroutine test_wildcard_addresses

    subroutine test_blanks_are_ignored(error)
        !! Leading and trailing blanks (e.g. from fixed-length variables) are ignored.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(sockaddr_type) :: addr
        character(len=20) :: host

        host = "  127.0.0.1"
        call make_sockaddr(addr, host, 1)
        call check(error, addr%to_string(), "127.0.0.1:1")
    end subroutine test_blanks_are_ignored

    subroutine test_equality(error)
        !! `==` compares family, host, port and scope.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(sockaddr_type) :: a
        type(sockaddr_type) :: b

        call make_sockaddr(a, "10.0.0.1", 80)
        call make_sockaddr(b, "10.0.0.1", 80)
        call check(error, a == b, "same IPv4 address")
        if (allocated(error)) return
        call make_sockaddr(b, "10.0.0.1", 81)
        call check(error, .not. (a == b), "different port")
        if (allocated(error)) return
        call make_sockaddr(b, "::ffff:10.0.0.1", 80)
        call check(error, .not. (a == b), "different family")
        if (allocated(error)) return
        call make_sockaddr(a, "fe80::1%1", 80)
        call make_sockaddr(b, "fe80::1%2", 80)
        call check(error, .not. (a == b), "different scope")
    end subroutine test_equality

    subroutine test_invalid_input(error)
        !! Bad hosts, ports and family combinations are rejected with clear errors.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(sockaddr_type) :: addr
        type(socket_error_type) :: err

        call make_sockaddr(addr, "localhost", 80, err=err)
        call check(error, err%code, SF_EINVAL, "host name: "//error_text(err))
        if (allocated(error)) return
        call check(error, err%kind, SF_KIND_INVALID_ARG, "host name kind")
        if (allocated(error)) return

        call make_sockaddr(addr, "127.0.0.1", -1, err=err)
        call check(error, err%code, SF_EINVAL, "negative port")
        if (allocated(error)) return
        call make_sockaddr(addr, "127.0.0.1", 65536, err=err)
        call check(error, err%code, SF_EINVAL, "port too large")
        if (allocated(error)) return

        call make_sockaddr(addr, "127.0.0.1", 80, family=AF_INET6, err=err)
        call check(error, err%code, SF_EAFNOSUPPORT, "IPv4 host for AF_INET6")
        if (allocated(error)) return
        call make_sockaddr(addr, "::1", 80, family=AF_INET, err=err)
        call check(error, err%code, SF_EAFNOSUPPORT, "IPv6 host for AF_INET")
        if (allocated(error)) return
        call make_sockaddr(addr, "::1", 80, family=AF_UNIX, err=err)
        call check(error, err%code, SF_EAFNOSUPPORT, "AF_UNIX family")
        if (allocated(error)) return

        call make_sockaddr(addr, "fe80::1%eth0", 80, err=err)
        call check(error, err%code, SF_EINVAL, "named scope")
        if (allocated(error)) return
        call make_sockaddr(addr, "::1", 80, flowinfo=1048576, err=err)
        call check(error, err%code, SF_EINVAL, "flowinfo too large")
        if (allocated(error)) return

        call make_sockaddr(addr, "127.0.0.1", 80, err=err)
        call check(error, err%ok(), "a valid address after errors: "//error_text(err))
    end subroutine test_invalid_input

end module test_sockaddr
