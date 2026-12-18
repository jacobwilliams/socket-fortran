module test_inet
    !! Tests for `inet_pton`, `inet_ntop` (including the RFC 5952 canonical
    !! IPv6 text form), the byte-order helpers and `pack_network` /
    !! `unpack_network`.

    use testdrive, only: new_unittest, unittest_type, error_type, check
    use socket_fortran
    use sf_kinds, only: int8, int16, int32, int64, real32, real64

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
                    new_unittest("byte_order", test_byte_order), &
                    new_unittest("pack_network_vectors", test_pack_network_vectors), &
                    new_unittest("network_roundtrips", test_network_roundtrips), &
                    new_unittest("unpack_too_short", test_unpack_too_short) &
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

    subroutine test_pack_network_vectors(error)
        !! `pack_network` gives big-endian bytes (the same as Python's
        !! `struct.pack("!h")`, `"!i"`, `"!q"`, `"!f"` and `"!d"`).
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        call check(error, all(pack_network(258_int16) == [1_int8, 2_int8]), "int16 258")
        if (allocated(error)) return
        call check(error, all(pack_network(-2_int16) == [-1_int8, -2_int8]), "int16 -2")
        if (allocated(error)) return
        call check(error, all(pack_network(16909060_int32) == [1_int8, 2_int8, 3_int8, 4_int8]), "int32 0x01020304")
        if (allocated(error)) return
        call check(error, all(pack_network(-1_int32) == [-1_int8, -1_int8, -1_int8, -1_int8]), "int32 -1")
        if (allocated(error)) return
        call check(error, all(pack_network(72623859790382856_int64) == &
                              [1_int8, 2_int8, 3_int8, 4_int8, 5_int8, 6_int8, 7_int8, 8_int8]), &
                   "int64 0x0102030405060708")
        if (allocated(error)) return
        ! 1.0 is 0x3F800000 (single) and 0x3FF0000000000000 (double)
        call check(error, all(pack_network(1.0_real32) == [63_int8, -127_int8 - 1_int8, 0_int8, 0_int8]), "real32 1.0")
        if (allocated(error)) return
        call check(error, all(pack_network(1.0_real64) == [63_int8, -16_int8, 0_int8, 0_int8, 0_int8, 0_int8, &
                                                           0_int8, 0_int8]), "real64 1.0")
        if (allocated(error)) return
        ! -2.5 is 0xC004000000000000
        call check(error, all(pack_network(-2.5_real64) == [-64_int8, 4_int8, 0_int8, 0_int8, 0_int8, 0_int8, &
                                                            0_int8, 0_int8]), "real64 -2.5")
        if (allocated(error)) return
        call check(error, all(pack_network([1_int16, 2_int16]) == [0_int8, 1_int8, 0_int8, 2_int8]), &
                   "int16 array: values in order, each big-endian")
        if (allocated(error)) return
        call check(error, size(pack_network([real(real64) ::])) == 0, "empty array gives no bytes")
    end subroutine test_pack_network_vectors

    subroutine test_network_roundtrips(error)
        !! `unpack_network` reverses `pack_network` for every kind, for
        !! scalars and arrays, and ignores extra bytes.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        integer(int16) :: i16
        integer(int16) :: i16s(3)
        integer(int32) :: i32
        integer(int32) :: i32s(3)
        integer(int64) :: i64
        integer(int64) :: i64s(2)
        real(real32) :: r32
        real(real32) :: r32s(2)
        real(real64) :: r64
        real(real64) :: r64s(4)
        real(real64), parameter :: values(4) = [0.0_real64, -1.0e-300_real64, 3.141592653589793_real64, &
                                                huge(1.0_real64)]

        call unpack_network(pack_network(-12345_int16), i16)
        call check(error, i16 == -12345_int16, "int16")
        if (allocated(error)) return
        call unpack_network(pack_network([1_int16, -1_int16, huge(1_int16)]), i16s)
        call check(error, all(i16s == [1_int16, -1_int16, huge(1_int16)]), "int16 array")
        if (allocated(error)) return
        call unpack_network(pack_network(-huge(1_int32) - 1_int32), i32)
        call check(error, i32 == -huge(1_int32) - 1_int32, "int32 minimum")
        if (allocated(error)) return
        call unpack_network(pack_network([7_int32, -7_int32, 0_int32]), i32s)
        call check(error, all(i32s == [7_int32, -7_int32, 0_int32]), "int32 array")
        if (allocated(error)) return
        call unpack_network([pack_network(huge(1_int64)), 9_int8, 9_int8], i64)
        call check(error, i64 == huge(1_int64), "int64, with extra bytes after it")
        if (allocated(error)) return
        call unpack_network(pack_network([-5_int64, 5_int64]), i64s)
        call check(error, all(i64s == [-5_int64, 5_int64]), "int64 array")
        if (allocated(error)) return
        call unpack_network(pack_network(-0.375_real32), r32)
        call check(error, r32 == -0.375_real32, "real32")
        if (allocated(error)) return
        call unpack_network(pack_network([1.5_real32, tiny(1.0_real32)]), r32s)
        call check(error, all(r32s == [1.5_real32, tiny(1.0_real32)]), "real32 array")
        if (allocated(error)) return
        call unpack_network(pack_network(values(3)), r64)
        call check(error, r64 == values(3), "real64")
        if (allocated(error)) return
        call unpack_network(pack_network(values), r64s)
        call check(error, all(r64s == values), "real64 array")
    end subroutine test_network_roundtrips

    subroutine test_unpack_too_short(error)
        !! Too few bytes give `SF_EINVAL` and a zero result.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_error_type) :: err
        integer(int32) :: value
        real(real64) :: values(2)

        value = 42
        call unpack_network([1_int8, 2_int8, 3_int8], value, err)
        call check(error, err%code, SF_EINVAL, "3 bytes for an int32")
        if (allocated(error)) return
        call check(error, value, 0_int32, "value is reset on error")
        if (allocated(error)) return
        call unpack_network(pack_network(1.0_real64), values, err)
        call check(error, err%code, SF_EINVAL, "8 bytes for two real64 values")
        if (allocated(error)) return
        call check(error, index(err%message, "need 16 bytes, got 8") > 0, "message: "//err%message)
    end subroutine test_unpack_too_short

end module test_inet
