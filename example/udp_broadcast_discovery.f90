program udp_broadcast_discovery
    !! Find servers on the local network with a UDP broadcast, the way
    !! printers, game servers and instruments announce themselves.
    !!
    !! Usage:
    !!
    !! * `udp_broadcast_discovery server [port [max_requests [name]]]`: listen
    !!   on every IPv4 interface (`0.0.0.0`) and answer each `SF-DISCOVER`
    !!   datagram with `SF-HERE <name>` (default name: the host name).
    !!   Defaults: port 7002, 0 requests (no limit). Prints
    !!   `listening on <address>`, then one line per request.
    !! * `udp_broadcast_discovery client [port [wait [address]]]`: send
    !!   `SF-DISCOVER` to `address` (default `<broadcast>`, i.e.
    !!   255.255.255.255) and print every reply that arrives within `wait`
    !!   seconds (default 1), then the number of servers found.
    !!
    !! Sending to a broadcast address needs `SO_BROADCAST`; without it the OS
    !! refuses with `SF_EACCES`. Routers do not forward broadcasts, so only
    !! the local network is searched. A unicast `address` (e.g. `127.0.0.1`)
    !! works too, which is handy for testing.

    use, intrinsic :: iso_fortran_env, only: output_unit, error_unit, int64
    use socket_fortran

    implicit none

    character(len=*), parameter :: REQUEST = "SF-DISCOVER" !! the discovery request
    character(len=*), parameter :: ANSWER = "SF-HERE " !! start of each reply
    character(len=16) :: mode

    if (command_argument_count() < 1) call usage()
    call get_command_argument(1, mode)
    select case (trim(mode))
    case ("server")
        call run_server()
    case ("client")
        call run_client()
    case default
        call usage()
    end select

contains

    subroutine usage()
        !! Print the usage and stop.
        write (error_unit, "(a)") "usage: udp_broadcast_discovery server [port [max_requests [name]]]"
        write (error_unit, "(a)") "       udp_broadcast_discovery client [port [wait [address]]]"
        error stop 2
    end subroutine usage

    function argument(i, default) result(value)
        !! Command-line argument `i`, or `default` if it is missing.
        integer, intent(in) :: i !! argument number
        character(len=*), intent(in) :: default !! value if there are fewer arguments
        character(len=:), allocatable :: value !! the argument

        character(len=1024) :: arg

        if (command_argument_count() >= i) then
            call get_command_argument(i, arg)
            value = trim(arg)
        else
            value = default
        end if
    end function argument

    function to_int(text) result(value)
        !! An integer from its text; stops with the usage on bad input.
        character(len=*), intent(in) :: text !! the digits
        integer :: value !! the number

        integer :: ios

        read (text, *, iostat=ios) value
        if (ios /= 0) call usage()
    end function to_int

    function to_real(text) result(value)
        !! A real number from its text; stops with the usage on bad input.
        character(len=*), intent(in) :: text !! the number as text
        real(dp) :: value !! the number

        integer :: ios

        read (text, *, iostat=ios) value
        if (ios /= 0) call usage()
    end function to_real

    subroutine run_server()
        !! Answer discovery requests.
        type(socket_type) :: s
        type(sockaddr_type) :: addr
        type(sockaddr_type) :: sender
        character(len=:), allocatable :: name
        character(len=2048) :: buf
        integer :: port
        integer :: max_requests
        integer :: answered
        integer :: n

        port = to_int(argument(2, "7002"))
        max_requests = to_int(argument(3, "0"))
        name = argument(4, gethostname())

        call socket(s, AF_INET, SOCK_DGRAM)
        call s%bind("", port)
        call s%getsockname(addr)
        write (output_unit, "(a)") "listening on "//addr%to_string()
        flush (output_unit)

        answered = 0
        do
            call s%recvfrom_into(buf, n, sender)
            if (buf(1:n) /= REQUEST) cycle
            write (output_unit, "(a)") "request from "//sender%to_string()
            flush (output_unit)
            call s%sendto(ANSWER//name, sender)
            answered = answered + 1
            if (max_requests > 0) then
                if (answered >= max_requests) exit
            end if
        end do
        call s%close()
    end subroutine run_server

    subroutine run_client()
        !! Broadcast a request and collect the replies.
        type(socket_type) :: s
        type(sockaddr_type) :: sender
        type(socket_error_type) :: err
        character(len=:), allocatable :: address
        character(len=2048) :: buf
        real(dp) :: wait_time
        real(dp) :: left
        integer(int64) :: start
        integer(int64) :: now
        integer(int64) :: rate
        integer :: port
        integer :: n
        integer :: found

        port = to_int(argument(2, "7002"))
        wait_time = to_real(argument(3, "1"))
        address = argument(4, "<broadcast>")

        call socket(s, AF_INET, SOCK_DGRAM)
        call s%setsockopt(SOL_SOCKET, SO_BROADCAST, .true.)
        call s%sendto(REQUEST, address, port, err=err)
        if (.not. err%ok()) then
            write (error_unit, "(a)") "udp_broadcast_discovery: "//err%message
            error stop 1
        end if

        found = 0
        call system_clock(start, rate)
        do
            call system_clock(now)
            left = wait_time - real(now - start, dp) / real(rate, dp)
            if (left <= 0.0_dp) exit
            call s%settimeout(left)
            call s%recvfrom_into(buf, n, sender, err=err)
            if (err%is_timeout()) exit
            if (.not. err%ok()) then
                write (error_unit, "(a)") "udp_broadcast_discovery: "//err%message
                error stop 1
            end if
            if (n < len(ANSWER)) cycle
            if (buf(1:len(ANSWER)) /= ANSWER) cycle
            write (output_unit, "(a)") "reply from "//sender%to_string()//": "//buf(len(ANSWER) + 1:n)
            found = found + 1
        end do
        call s%close()
        write (output_unit, "(i0, a)") found, " server(s) found"
    end subroutine run_client

end program udp_broadcast_discovery
