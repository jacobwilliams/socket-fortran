module test_inet
    !! Tests for `inet_pton`, `inet_ntop` (including the RFC 5952 canonical
    !! IPv6 text form) and the byte-order helpers.

    use testdrive, only: new_unittest, unittest_type, error_type, check
    use socket_fortran
    use sf_kinds, only: int8, int32, int64

    implicit none

    private

    public :: collect_inet

contains

    subroutine collect_inet(testsuite)
        !! Register the inet tests with test-drive.
        type(unittest_type), allocatable, intent(out) :: testsuite(:) !! the tests in this suite

        testsuite = [ &
                    new_unittest("ipv4_valid", test_ipv4_valid), &
                    new_unittest("ipv4_invalid", test_ipv4_invalid), &
                    new_unittest("ipv6_canonical_form", test_ipv6_canonical_form), &
                    new_unittest("ipv6_invalid", test_ipv6_invalid), &
                    new_unittest("ntop_rejects_wrong_size", test_ntop_rejects_wrong_size), &
                    new_unittest("byte_order", test_byte_order) &
                    ]
    end subroutine collect_inet

    subroutine roundtrip(error, family, text, expected)
        !! Check that `text` parses and formats back as `expected`.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        integer, intent(in) :: family !! `AF_INET` or `AF_INET6`
        character(len=*), intent(in) :: text !! input text
        character(len=*), intent(in) :: expected !! expected canonical text

        integer(int8), allocatable :: packed(:)
        character(len=:), allocatable :: back
        type(socket_error_type) :: err

        call inet_pton(family, text, packed, err)
        call check(error, err%ok(), "inet_pton rejected '"//text//"'")
        if (allocated(error)) return
        call inet_ntop(family, packed, back, err)
        call check(error, err%ok(), "inet_ntop failed for '"//text//"'")
        if (allocated(error)) return
        call check(error, back, expected, "canonical form of '"//text//"'")
    end subroutine roundtrip

    subroutine rejects(error, family, text)
        !! Check that `inet_pton` rejects `text` with `SF_EINVAL`.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        integer, intent(in) :: family !! `AF_INET` or `AF_INET6`
        character(len=*), intent(in) :: text !! input text that must be rejected

        integer(int8), allocatable :: packed(:)
        type(socket_error_type) :: err

        call inet_pton(family, text, packed, err)
        call check(error, err%code, SF_EINVAL, "inet_pton accepted '"//text//"'")
    end subroutine rejects

    subroutine test_ipv4_valid(error)
        !! Valid dotted-decimal addresses round-trip and pack in network order.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        integer(int8), allocatable :: packed(:)

        call roundtrip(error, AF_INET, "0.0.0.0", "0.0.0.0")
        if (allocated(error)) return
        call roundtrip(error, AF_INET, "127.0.0.1", "127.0.0.1")
        if (allocated(error)) return
        call roundtrip(error, AF_INET, "255.255.255.255", "255.255.255.255")
        if (allocated(error)) return
        call inet_pton(AF_INET, "1.2.3.4", packed)
        call check(error, all(packed == [1_int8, 2_int8, 3_int8, 4_int8]), "1.2.3.4 packs to bytes 1, 2, 3, 4")
    end subroutine test_ipv4_valid

    subroutine test_ipv4_invalid(error)
        !! Malformed IPv4 text is rejected (as by `inet_pton`).
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        character(len=12), parameter :: bad(*) = [character(len=12) :: &
                                                  "", "1.2.3", "1.2.3.4.5", "256.1.1.1", "01.2.3.4", &
                                                  "1..2.3", "1.2.3.", ".1.2.3", "a.b.c.d", "1.2.3.-4", &
                                                  "1.2.3.4 x", "1234.1.1.1"]
        integer :: i

        do i = 1, size(bad)
            call rejects(error, AF_INET, trim(bad(i)))
            if (allocated(error)) return
        end do
    end subroutine test_ipv4_invalid

    subroutine test_ipv6_canonical_form(error)
        !! IPv6 text is parsed in all RFC 4291 forms and written in the
        !! RFC 5952 canonical form.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        call roundtrip(error, AF_INET6, "::", "::")
        if (allocated(error)) return
        call roundtrip(error, AF_INET6, "::1", "::1")
        if (allocated(error)) return
        call roundtrip(error, AF_INET6, "1::", "1::")
        if (allocated(error)) return
        call roundtrip(error, AF_INET6, "2001:0db8:0000:0000:0000:0000:0000:0001", "2001:db8::1")
        if (allocated(error)) return
        call roundtrip(error, AF_INET6, "2001:DB8::A", "2001:db8::a")
        if (allocated(error)) return
        ! a single zero group is not compressed (RFC 5952 4.2.2)
        call roundtrip(error, AF_INET6, "2001:db8:0:1:1:1:1:1", "2001:db8:0:1:1:1:1:1")
        if (allocated(error)) return
        ! the longest run is compressed (4.2.3)
        call roundtrip(error, AF_INET6, "2001:0:0:1:0:0:0:1", "2001:0:0:1::1")
        if (allocated(error)) return
        ! on a tie, the first run is compressed (4.2.3)
        call roundtrip(error, AF_INET6, "2001:db8:0:0:1:0:0:1", "2001:db8::1:0:0:1")
        if (allocated(error)) return
        call roundtrip(error, AF_INET6, "1:2:3:4:5:6:7::", "1:2:3:4:5:6:7:0")
        if (allocated(error)) return
        call roundtrip(error, AF_INET6, "fe80::0202:b3ff:fe1e:8329", "fe80::202:b3ff:fe1e:8329")
        if (allocated(error)) return
        ! IPv4-mapped addresses keep the dotted tail (5)
        call roundtrip(error, AF_INET6, "::ffff:192.0.2.1", "::ffff:192.0.2.1")
        if (allocated(error)) return
        call roundtrip(error, AF_INET6, "::FFFF:c000:0201", "::ffff:192.0.2.1")
        if (allocated(error)) return
        call roundtrip(error, AF_INET6, "1:2:3:4:5:6:1.2.3.4", "1:2:3:4:5:6:102:304")
    end subroutine test_ipv6_canonical_form

    subroutine test_ipv6_invalid(error)
        !! Malformed IPv6 text is rejected (as by `inet_pton`).
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        character(len=24), parameter :: bad(*) = [character(len=24) :: &
                                                  "", ":", ":::", "1:2:3:4:5:6:7", "1:2:3:4:5:6:7:8:9", &
                                                  "1::2::3", "12345::", "::g", ":1::", "1::2:", &
                                                  "1:2:3:4:5:6:7:8::", "::1.2.3", "1.2.3.4::", "::%1", &
                                                  "1:2:3:4:5:6:7:1.2.3.4"]
        integer :: i

        do i = 1, size(bad)
            call rejects(error, AF_INET6, trim(bad(i)))
            if (allocated(error)) return
        end do
    end subroutine test_ipv6_invalid

    subroutine test_ntop_rejects_wrong_size(error)
        !! `inet_ntop` rejects byte arrays of the wrong size and unknown families.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        character(len=:), allocatable :: text
        type(socket_error_type) :: err

        call inet_ntop(AF_INET, [1_int8, 2_int8, 3_int8], text, err)
        call check(error, err%code, SF_EINVAL, "3 bytes for AF_INET")
        if (allocated(error)) return
        call inet_ntop(AF_INET6, [1_int8, 2_int8, 3_int8, 4_int8], text, err)
        call check(error, err%code, SF_EINVAL, "4 bytes for AF_INET6")
        if (allocated(error)) return
        call inet_ntop(AF_UNIX, [1_int8, 2_int8, 3_int8, 4_int8], text, err)
        call check(error, err%code, SF_EAFNOSUPPORT, "AF_UNIX")
    end subroutine test_ntop_rejects_wrong_size

    subroutine test_byte_order(error)
        !! `htons`/`htonl` swap bytes on little-endian machines and are their own inverses.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        logical :: little_endian

        little_endian = transfer(1_int32, 0_int8) == 1_int8
        if (little_endian) then
            call check(error, htons(int(z'1234')), int(z'3412'), "htons swaps the two bytes")
            if (allocated(error)) return
            call check(error, htonl(int(z'12345678', int64)), int(z'78563412', int64), "htonl reverses the four bytes")
        else
            call check(error, htons(int(z'1234')), int(z'1234'), "htons is the identity on big-endian")
            if (allocated(error)) return
            call check(error, htonl(int(z'12345678', int64)), int(z'12345678', int64), "htonl is the identity")
        end if
        if (allocated(error)) return
        call check(error, ntohs(htons(65535)), 65535, "ntohs(htons(x)) == x")
        if (allocated(error)) return
        call check(error, ntohl(htonl(4294967295_int64)), 4294967295_int64, "ntohl(htonl(x)) == x")
        if (allocated(error)) return
        call check(error, ntohl(htonl(int(z'80000001', int64))), int(z'80000001', int64), "high bit survives")
    end subroutine test_byte_order

end module test_inet
