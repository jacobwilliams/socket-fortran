module test_multicast
    !! Multicast over the loopback interface: joining a group, sending to
    !! it with `IP_MULTICAST_LOOP`, and leaving it. Only loopback is used,
    !! so no network is needed; where the OS cannot do multicast on
    !! loopback, the delivery tests skip themselves.

    use testdrive, only: new_unittest, unittest_type, error_type, check, skip_test
    use socket_fortran
    use test_util, only: error_text, ipv6_loopback_available

    implicit none

    private

    public :: collect_multicast

    character(len=*), parameter :: GROUP4 = "239.255.43.21" !! administratively scoped IPv4 group
    character(len=*), parameter :: GROUP6 = "ff01::4321" !! interface-local IPv6 group

contains

    subroutine collect_multicast(testsuite)
        !! Register the multicast tests with test-drive.
        type(unittest_type), allocatable, intent(out) :: testsuite(:) !! the tests in this suite

        testsuite = [ &
                    new_unittest("ipv4_loopback", test_ipv4_loopback), &
                    new_unittest("ipv6_loopback", test_ipv6_loopback), &
                    new_unittest("membership_errors", test_membership_errors) &
                    ]
    end subroutine collect_multicast

    subroutine require_ok(error, err, what)
        !! Fail the test if `err` holds an error.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        type(socket_error_type), intent(in) :: err !! status of the last call
        character(len=*), intent(in) :: what !! the call, for the failure message

        call check(error, err%ok(), what//": "//error_text(err))
    end subroutine require_ok

    function loopback_interface() result(name)
        !! The name of the loopback interface on this OS.
        character(len=:), allocatable :: name !! e.g. `"lo"` on Linux

        type(socket_error_type) :: err

        if (SF_IS_WINDOWS) then
            name = if_indextoname(1, err)
        else if (SF_PLATFORM_NAME == "linux") then
            name = "lo"
        else
            name = "lo0"
        end if
    end function loopback_interface

    subroutine exchange(error, receiver, sender, group, port)
        !! Send a datagram to the group and receive it on `receiver`.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        type(socket_type), intent(inout) :: receiver !! member of the group, with a timeout
        type(socket_type), intent(inout) :: sender !! socket sending to the group
        character(len=*), intent(in) :: group !! the group address
        integer, intent(in) :: port !! the receiver's port

        type(sockaddr_type) :: from
        type(socket_error_type) :: err
        character(len=:), allocatable :: data

        call sender%sendto("to the group", group, port, err=err)
        if (.not. err%ok()) then
            call skip_test(error, "cannot send to "//group//" on loopback here: "//error_text(err))
            return
        end if
        call receiver%recvfrom(data, 100, from, err=err)
        call require_ok(error, err, "recvfrom "//group)
        if (allocated(error)) return
        call check(error, data, "to the group", "multicast data")
    end subroutine exchange

    subroutine test_ipv4_loopback(error)
        !! An IPv4 group joined on 127.0.0.1 receives what a socket sends
        !! through 127.0.0.1.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: receiver
        type(socket_type) :: sender
        type(sockaddr_type) :: addr
        type(socket_error_type) :: err

        call socket(receiver, AF_INET, SOCK_DGRAM, err=err)
        call require_ok(error, err, "socket")
        if (.not. allocated(error)) then
            call receiver%setsockopt(SOL_SOCKET, SO_REUSEADDR, .true., err)
            call require_ok(error, err, "SO_REUSEADDR")
        end if
        if (.not. allocated(error)) then
            call receiver%bind("", 0, err)
            call require_ok(error, err, "bind")
        end if
        if (.not. allocated(error)) then
            call receiver%getsockname(addr, err)
            call require_ok(error, err, "getsockname")
        end if
        if (.not. allocated(error)) then
            call receiver%settimeout(2.0_dp, err)
            call require_ok(error, err, "settimeout")
        end if
        if (.not. allocated(error)) then
            call receiver%join_group(GROUP4, "127.0.0.1", err)
            if (.not. err%ok()) call skip_test(error, "cannot join a group on loopback here: "//error_text(err))
        end if
        if (.not. allocated(error)) then
            call socket(sender, AF_INET, SOCK_DGRAM, err=err)
            call require_ok(error, err, "sender socket")
        end if
        if (.not. allocated(error)) then
            call sender%set_multicast_interface("127.0.0.1", err)
            call require_ok(error, err, "set_multicast_interface")
        end if
        if (.not. allocated(error)) then
            call sender%setsockopt(IPPROTO_IP, IP_MULTICAST_LOOP, .true., err)
            call require_ok(error, err, "IP_MULTICAST_LOOP")
        end if
        if (.not. allocated(error)) then
            call sender%setsockopt(IPPROTO_IP, IP_MULTICAST_TTL, 1, err)
            call require_ok(error, err, "IP_MULTICAST_TTL")
        end if
        if (.not. allocated(error)) call exchange(error, receiver, sender, GROUP4, addr%port())
        if (.not. allocated(error)) then
            call receiver%leave_group(GROUP4, "127.0.0.1", err)
            call require_ok(error, err, "leave_group")
        end if
        call sender%close()
        call receiver%close()
    end subroutine test_ipv4_loopback

    subroutine test_ipv6_loopback(error)
        !! An interface-local IPv6 group joined on the loopback interface
        !! receives what a socket sends through it.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: receiver
        type(socket_type) :: sender
        type(sockaddr_type) :: addr
        type(socket_error_type) :: err
        character(len=:), allocatable :: lo

        if (.not. ipv6_loopback_available()) then
            call skip_test(error, "IPv6 loopback is not available")
            return
        end if
        lo = loopback_interface()
        call socket(receiver, AF_INET6, SOCK_DGRAM, err=err)
        call require_ok(error, err, "socket")
        if (.not. allocated(error)) then
            call receiver%bind("", 0, err)
            call require_ok(error, err, "bind")
        end if
        if (.not. allocated(error)) then
            call receiver%getsockname(addr, err)
            call require_ok(error, err, "getsockname")
        end if
        if (.not. allocated(error)) then
            call receiver%settimeout(2.0_dp, err)
            call require_ok(error, err, "settimeout")
        end if
        if (.not. allocated(error)) then
            call receiver%join_group(GROUP6, lo, err)
            if (.not. err%ok()) call skip_test(error, "cannot join an IPv6 group on "//lo//" here: "//error_text(err))
        end if
        if (.not. allocated(error)) then
            call socket(sender, AF_INET6, SOCK_DGRAM, err=err)
            call require_ok(error, err, "sender socket")
        end if
        if (.not. allocated(error)) then
            call sender%set_multicast_interface(lo, err)
            call require_ok(error, err, "set_multicast_interface")
        end if
        if (.not. allocated(error)) then
            call sender%setsockopt(IPPROTO_IPV6, IPV6_MULTICAST_LOOP, .true., err)
            call require_ok(error, err, "IPV6_MULTICAST_LOOP")
        end if
        if (.not. allocated(error)) call exchange(error, receiver, sender, GROUP6, addr%port())
        if (.not. allocated(error)) then
            call receiver%leave_group(GROUP6, lo, err)
            call require_ok(error, err, "leave_group")
        end if
        call sender%close()
        call receiver%close()
    end subroutine test_ipv6_loopback

    subroutine test_membership_errors(error)
        !! A malformed group is rejected before calling the OS; a unicast
        !! address is rejected by the OS; an unknown interface name is an
        !! error.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: s
        type(socket_error_type) :: err

        call socket(s, AF_INET, SOCK_DGRAM, err=err)
        call require_ok(error, err, "socket")
        if (.not. allocated(error)) then
            call s%join_group("239.1.2", err=err)
            call check(error, err%code, SF_EINVAL, "malformed group: "//error_text(err))
        end if
        if (.not. allocated(error)) then
            call s%join_group("127.0.0.1", err=err)
            call check(error, .not. err%ok(), "joined a unicast address")
        end if
        call s%close()
        if (allocated(error)) return
        if (.not. ipv6_loopback_available()) return
        call socket(s, AF_INET6, SOCK_DGRAM, err=err)
        call require_ok(error, err, "IPv6 socket")
        if (.not. allocated(error)) then
            call s%join_group(GROUP6, "no-such-interface0", err)
            call check(error, err%code, SF_EINVAL, "unknown interface: "//error_text(err))
        end if
        call s%close()
    end subroutine test_membership_errors

end module test_multicast
