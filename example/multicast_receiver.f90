program multicast_receiver
    !! Receive datagrams sent to a multicast group.
    !!
    !! Usage: `multicast_receiver [group [port [count [interface]]]]`
    !!
    !! * `group`: IPv4 or IPv6 multicast group (default `239.255.43.21`)
    !! * `port`: port to receive on (default 7002; 0 lets the OS choose)
    !! * `count`: stop after this many datagrams (default 0: never)
    !! * `interface`: local interface to join on: an IPv4 address such as
    !!   `127.0.0.1`, or for IPv6 an interface name or index (default: the
    !!   OS chooses)
    !!
    !! Prints `listening on <address>` once it has joined the group, then one
    !! line per datagram. Shows `join_group`, `leave_group` and
    !! `SO_REUSEADDR`, which lets several receivers share the port.

    use, intrinsic :: iso_fortran_env, only: output_unit
    use socket_fortran

    implicit none

    type(socket_type) :: sock
    type(sockaddr_type) :: addr
    type(sockaddr_type) :: sender
    character(len=:), allocatable :: group
    character(len=:), allocatable :: iface
    character(len=:), allocatable :: data
    integer :: port
    integer :: count
    integer :: received

    call get_arguments(group, port, count, iface)

    if (index(group, ":") > 0) then
        call socket(sock, AF_INET6, SOCK_DGRAM)
    else
        call socket(sock, AF_INET, SOCK_DGRAM)
    end if
    call sock%setsockopt(SOL_SOCKET, SO_REUSEADDR, .true.)
    call sock%bind("", port) ! the wildcard address: datagrams to the group arrive here
    call sock%join_group(group, iface)
    call sock%getsockname(addr)
    write (output_unit, "(a)") "listening on "//addr%to_string()//" for group "//group
    flush (output_unit)

    received = 0
    do
        call sock%recvfrom(data, 65507, sender)
        write (output_unit, "(a)") "from "//sender%to_string()//": "//data
        flush (output_unit)
        received = received + 1
        if (count > 0) then
            if (received >= count) exit
        end if
    end do

    call sock%leave_group(group, iface)
    call sock%close()

contains

    subroutine get_arguments(group, port, count, iface)
        !! Read the optional command-line arguments.
        character(len=:), allocatable, intent(out) :: group !! the multicast group
        integer, intent(out) :: port !! the port to receive on
        integer, intent(out) :: count !! datagrams to receive, 0 for no limit
        character(len=:), allocatable, intent(out) :: iface !! local interface, or ""

        character(len=256) :: arg

        group = "239.255.43.21"
        port = 7002
        count = 0
        iface = ""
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
    end subroutine get_arguments

end program multicast_receiver
