module test_udp
    !! UDP tests over loopback in one process: datagrams sent with `sendto`
    !! are already queued when the receiver calls `recvfrom`.

    use testdrive, only: new_unittest, unittest_type, error_type, check, skip_test
    use socket_fortran
    use sf_kinds, only: int8
    use test_util, only: error_text, ipv6_loopback_available

    implicit none

    private

    public :: collect_udp

contains

    subroutine collect_udp(testsuite)
        !! Register the UDP tests with test-drive.
        type(unittest_type), allocatable, intent(out) :: testsuite(:) !! the tests in this suite

        testsuite = [ &
                    new_unittest("sendto_recvfrom_text", test_sendto_recvfrom_text), &
                    new_unittest("sendto_host_port", test_sendto_host_port), &
                    new_unittest("bytes_recvfrom_into", test_bytes_recvfrom_into), &
                    new_unittest("connected_udp", test_connected_udp), &
                    new_unittest("empty_datagram", test_empty_datagram), &
                    new_unittest("truncated_datagram", test_truncated_datagram), &
                    new_unittest("ipv6_datagram", test_ipv6_datagram), &
                    new_unittest("broadcast", test_broadcast) &
                    ]
    end subroutine collect_udp

    subroutine bound_pair(error, family, host, a, b, addr_a, addr_b)
        !! Two UDP sockets bound to `host` with OS-chosen ports.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        integer, intent(in) :: family !! `AF_INET` or `AF_INET6`
        character(len=*), intent(in) :: host !! loopback address
        type(socket_type), intent(out) :: a !! first socket
        type(socket_type), intent(out) :: b !! second socket
        type(sockaddr_type), intent(out) :: addr_a !! address of `a`
        type(sockaddr_type), intent(out) :: addr_b !! address of `b`

        type(socket_error_type) :: err

        call socket(a, family, SOCK_DGRAM, err=err)
        if (err%ok()) call a%bind(host, 0, err)
        if (err%ok()) call a%getsockname(addr_a, err)
        if (err%ok()) call socket(b, family, SOCK_DGRAM, err=err)
        if (err%ok()) call b%bind(host, 0, err)
        if (err%ok()) call b%getsockname(addr_b, err)
        call check(error, err%ok(), "setting up two UDP sockets: "//error_text(err))
    end subroutine bound_pair

    subroutine test_sendto_recvfrom_text(error)
        !! A text datagram arrives with the sender's address.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: a
        type(socket_type) :: b
        type(sockaddr_type) :: addr_a
        type(sockaddr_type) :: addr_b
        type(sockaddr_type) :: sender
        character(len=:), allocatable :: data
        integer :: nsent

        call bound_pair(error, AF_INET, "127.0.0.1", a, b, addr_a, addr_b)
        if (allocated(error)) return
        call a%sendto("ping", addr_b, nsent)
        call check(error, nsent, 4, "bytes sent")
        if (allocated(error)) return
        call b%recvfrom(data, 100, sender)
        call check(error, data, "ping", "datagram")
        if (allocated(error)) return
        call check(error, sender == addr_a, "sender "//sender%to_string()//" vs "//addr_a%to_string())
        call a%close()
        call b%close()
    end subroutine test_sendto_recvfrom_text

    subroutine test_sendto_host_port(error)
        !! `sendto` accepts a numeric host and a port.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: a
        type(socket_type) :: b
        type(sockaddr_type) :: addr_a
        type(sockaddr_type) :: addr_b
        type(sockaddr_type) :: sender
        character(len=:), allocatable :: data

        call bound_pair(error, AF_INET, "127.0.0.1", a, b, addr_a, addr_b)
        if (allocated(error)) return
        call a%sendto("by host and port", "127.0.0.1", addr_b%port())
        call b%recvfrom(data, 100, sender)
        call check(error, data, "by host and port")
        call a%close()
        call b%close()
    end subroutine test_sendto_host_port

    subroutine test_bytes_recvfrom_into(error)
        !! A binary datagram arrives intact in an existing buffer.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: a
        type(socket_type) :: b
        type(sockaddr_type) :: addr_a
        type(sockaddr_type) :: addr_b
        type(sockaddr_type) :: sender
        integer(int8) :: sent(256)
        integer(int8) :: buf(1024)
        integer :: n
        integer :: i

        do i = 1, size(sent)
            sent(i) = int(i - 129, int8)
        end do
        call bound_pair(error, AF_INET, "127.0.0.1", a, b, addr_a, addr_b)
        if (allocated(error)) return
        call a%sendto(sent, addr_b)
        call b%recvfrom_into(buf, n, sender)
        call check(error, n, size(sent), "datagram size")
        if (allocated(error)) return
        call check(error, all(buf(1:n) == sent), "datagram contents")
        if (allocated(error)) return
        call check(error, sender == addr_a, "sender")
        call a%close()
        call b%close()
    end subroutine test_bytes_recvfrom_into

    subroutine test_connected_udp(error)
        !! A connected UDP socket can use `send` and `recv`.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: a
        type(socket_type) :: b
        type(sockaddr_type) :: addr_a
        type(sockaddr_type) :: addr_b
        type(sockaddr_type) :: peer
        character(len=:), allocatable :: data
        integer :: nsent

        call bound_pair(error, AF_INET, "127.0.0.1", a, b, addr_a, addr_b)
        if (allocated(error)) return
        call a%connect(addr_b)
        call a%getpeername(peer)
        call check(error, peer == addr_b, "getpeername of a connected UDP socket")
        if (allocated(error)) return
        call a%send("connected", nsent)
        call b%recv(data, 100)
        call check(error, data, "connected", "b received")
        if (allocated(error)) return
        call b%sendto("reply", addr_a)
        call a%recv(data, 100)
        call check(error, data, "reply", "a received")
        call a%close()
        call b%close()
    end subroutine test_connected_udp

    subroutine test_empty_datagram(error)
        !! A zero-length datagram is delivered as an empty message.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: a
        type(socket_type) :: b
        type(sockaddr_type) :: addr_a
        type(sockaddr_type) :: addr_b
        type(sockaddr_type) :: sender
        character(len=:), allocatable :: data

        call bound_pair(error, AF_INET, "127.0.0.1", a, b, addr_a, addr_b)
        if (allocated(error)) return
        call a%sendto("", addr_b)
        call b%recvfrom(data, 100, sender)
        call check(error, len(data), 0, "empty datagram")
        if (allocated(error)) return
        call check(error, sender == addr_a, "sender of the empty datagram")
        call a%close()
        call b%close()
    end subroutine test_empty_datagram

    subroutine test_truncated_datagram(error)
        !! A datagram larger than the buffer is truncated. (Windows also
        !! reports `SF_EMSGSIZE`; POSIX silently drops the rest.)
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: a
        type(socket_type) :: b
        type(sockaddr_type) :: addr_a
        type(sockaddr_type) :: addr_b
        type(sockaddr_type) :: sender
        type(socket_error_type) :: err
        character(len=10) :: buf
        integer :: n

        call bound_pair(error, AF_INET, "127.0.0.1", a, b, addr_a, addr_b)
        if (allocated(error)) return
        call a%sendto(repeat("x", 100), addr_b)
        call b%recvfrom_into(buf, n, sender, err=err)
        if (err%ok()) then
            call check(error, n, 10, "truncated to the buffer size")
        else
            call check(error, err%code, SF_EMSGSIZE, "error for a truncated datagram: "//error_text(err))
        end if
        call a%close()
        call b%close()
    end subroutine test_truncated_datagram

    subroutine test_ipv6_datagram(error)
        !! A datagram over the IPv6 loopback address.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: a
        type(socket_type) :: b
        type(sockaddr_type) :: addr_a
        type(sockaddr_type) :: addr_b
        type(sockaddr_type) :: sender
        character(len=:), allocatable :: data

        if (.not. ipv6_loopback_available()) then
            call skip_test(error, "IPv6 loopback is not available")
            return
        end if
        call bound_pair(error, AF_INET6, "::1", a, b, addr_a, addr_b)
        if (allocated(error)) return
        call a%sendto("v6", "::1", addr_b%port())
        call b%recvfrom(data, 100, sender)
        call check(error, data, "v6", "datagram")
        if (allocated(error)) return
        call check(error, sender%to_string(), addr_a%to_string(), "sender")
        call a%close()
        call b%close()
    end subroutine test_ipv6_datagram

    subroutine test_broadcast(error)
        !! Sending to `"<broadcast>"` (255.255.255.255) is refused with
        !! `SF_EACCES` until `SO_BROADCAST` is set, then accepted. Delivery is
        !! not checked: whether a host hears its own broadcast depends on the
        !! OS and the network. Skipped if the machine has no route for
        !! broadcasts (the macOS CI runner): the OS then fails the send with
        !! `SF_EHOSTUNREACH` or similar before it looks at `SO_BROADCAST`.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: s
        type(socket_error_type) :: err

        call socket(s, AF_INET, SOCK_DGRAM)
        call s%sendto("ping", "<broadcast>", 9, err=err)
        if (no_broadcast_route(err)) then
            call s%close()
            call skip_test(error, "no route for broadcasts: "//error_text(err))
            return
        end if
        call check(error, err%code, SF_EACCES, "broadcast without SO_BROADCAST: "//error_text(err))
        if (allocated(error)) then
            call s%close()
            return
        end if
        call s%setsockopt(SOL_SOCKET, SO_BROADCAST, .true.)
        call s%sendto("ping", "<broadcast>", 9, err=err)
        call s%close()
        if (no_broadcast_route(err)) then
            call skip_test(error, "no route for broadcasts: "//error_text(err))
            return
        end if
        call check(error, err%ok(), "broadcast with SO_BROADCAST: "//error_text(err))
    end subroutine test_broadcast

    pure function no_broadcast_route(err) result(no_route)
        !! True if `err` says the machine has no network a broadcast can go
        !! out on.
        type(socket_error_type), intent(in) :: err !! status of a broadcast `sendto`
        logical :: no_route !! true for an unreachable or missing network

        select case (err%code)
        case (SF_ENETUNREACH, SF_EHOSTUNREACH, SF_ENETDOWN, SF_EADDRNOTAVAIL)
            no_route = .true.
        case default
            no_route = .false.
        end select
    end function no_broadcast_route

end module test_udp
