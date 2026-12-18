program udp_echo_server
    !! UDP echo server: sends every datagram back to its sender.
    !!
    !! Usage: `udp_echo_server [host [port [max_datagrams]]]`
    !!
    !! * `host`: numeric address to listen on (default `127.0.0.1`; `::1` for IPv6)
    !! * `port`: port to listen on (default 7000; 0 lets the OS choose)
    !! * `max_datagrams`: stop after echoing this many datagrams (default 0: never)
    !!
    !! Prints `listening on <address>` once it is ready, then one line per datagram.

    use, intrinsic :: iso_fortran_env, only: output_unit
    use socket_fortran

    implicit none

    type(socket_type) :: s
    type(sockaddr_type) :: addr
    type(sockaddr_type) :: sender
    character(len=:), allocatable :: host
    character(len=65535) :: buf
    integer :: port
    integer :: max_datagrams
    integer :: count
    integer :: n
    integer :: family

    call get_arguments(host, port, max_datagrams)
    family = AF_INET
    if (index(host, ":") > 0) family = AF_INET6

    call socket(s, family, SOCK_DGRAM)
    call s%bind(host, port)
    call s%getsockname(addr)
    write (output_unit, "(a)") "listening on "//addr%to_string()
    flush (output_unit)

    count = 0
    do
        call s%recvfrom_into(buf, n, sender)
        write (output_unit, "(a, i0, a)") "datagram of ", n, " bytes from "//sender%to_string()
        flush (output_unit)
        call s%sendto(buf(1:n), sender)
        count = count + 1
        if (max_datagrams > 0) then
            if (count >= max_datagrams) exit
        end if
    end do
    call s%close()

contains

    subroutine get_arguments(host, port, max_datagrams)
        !! Read the optional command-line arguments.
        character(len=:), allocatable, intent(out) :: host !! address to listen on
        integer, intent(out) :: port !! port to listen on
        integer, intent(out) :: max_datagrams !! number of datagrams to echo, 0 for no limit

        character(len=256) :: arg

        host = "127.0.0.1"
        port = 7000
        max_datagrams = 0
        if (command_argument_count() >= 1) then
            call get_command_argument(1, arg)
            host = trim(arg)
        end if
        if (command_argument_count() >= 2) then
            call get_command_argument(2, arg)
            read (arg, *) port
        end if
        if (command_argument_count() >= 3) then
            call get_command_argument(3, arg)
            read (arg, *) max_datagrams
        end if
    end subroutine get_arguments

end program udp_echo_server
