program multicast_sender
    !! Send datagrams to a multicast group.
    !!
    !! Usage: `multicast_sender [group [port [count [interface [message]]]]]`
    !!
    !! * `group`: IPv4 or IPv6 multicast group (default `239.255.43.21`)
    !! * `port`: destination port (default 7002)
    !! * `count`: number of datagrams, sent 0.2 s apart (default 3)
    !! * `interface`: local interface to send through: an IPv4 address such
    !!   as `127.0.0.1`, or for IPv6 an interface name or index (default:
    !!   the route to the group)
    !! * `message`: the text to send (default `hello, group`)
    !!
    !! Shows `set_multicast_interface` and the multicast TTL (hop limit) and
    !! loop-back options. A TTL of 1 keeps the datagrams on the local network.

    use, intrinsic :: iso_fortran_env, only: output_unit
    use socket_fortran

    implicit none

    type(socket_type) :: sock
    type(selector_type) :: sleeper
    type(selector_key_type), allocatable :: ready(:)
    character(len=:), allocatable :: group
    character(len=:), allocatable :: iface
    character(len=:), allocatable :: message
    integer :: port
    integer :: count
    integer :: i

    call get_arguments(group, port, count, iface, message)

    if (index(group, ":") > 0) then
        call socket(sock, AF_INET6, SOCK_DGRAM)
        call sock%setsockopt(IPPROTO_IPV6, IPV6_MULTICAST_HOPS, 1)
        call sock%setsockopt(IPPROTO_IPV6, IPV6_MULTICAST_LOOP, .true.)
    else
        call socket(sock, AF_INET, SOCK_DGRAM)
        call sock%setsockopt(IPPROTO_IP, IP_MULTICAST_TTL, 1)
        call sock%setsockopt(IPPROTO_IP, IP_MULTICAST_LOOP, .true.) ! also deliver to receivers on this host
    end if
    if (len(iface) > 0) call sock%set_multicast_interface(iface)

    do i = 1, count
        call sock%sendto(message, group, port)
        write (output_unit, "(a, i0, a)") "sent datagram ", i, " to "//group
        flush (output_unit)
        if (i < count) call sleeper%select(ready, 0.2_dp) ! an empty selector just sleeps
    end do
    call sock%close()

contains

    subroutine get_arguments(group, port, count, iface, message)
        !! Read the optional command-line arguments.
        character(len=:), allocatable, intent(out) :: group !! the multicast group
        integer, intent(out) :: port !! the destination port
        integer, intent(out) :: count !! number of datagrams
        character(len=:), allocatable, intent(out) :: iface !! local interface, or ""
        character(len=:), allocatable, intent(out) :: message !! the text to send

        character(len=1024) :: arg

        group = "239.255.43.21"
        port = 7002
        count = 3
        iface = ""
        message = "hello, group"
        if (command_argument_count() >= 1) then
            call get_command_argument(1, arg)
            group = trim(arg)
        end if
        if (command_argument_count() >= 2) then
            call get_command_argument(2, arg)
            read (arg, *) port
        end if
        if (command_argument_count() >= 3) then
            call get_command_argument(3, arg)
            read (arg, *) count
        end if
        if (command_argument_count() >= 4) then
            call get_command_argument(4, arg)
            iface = trim(arg)
        end if
        if (command_argument_count() >= 5) then
            call get_command_argument(5, arg)
            message = trim(arg)
        end if
    end subroutine get_arguments

end program multicast_sender
