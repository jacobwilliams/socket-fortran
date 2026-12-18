program tcp_echo_server
    !! TCP echo server: sends every byte it receives back to the client.
    !!
    !! Usage: `tcp_echo_server [host [port [max_clients]]]`
    !!
    !! * `host`: numeric address to listen on (default `127.0.0.1`; `::1` or
    !!   `::` for IPv6, `0.0.0.0` for every IPv4 interface)
    !! * `port`: port to listen on (default 7000; 0 lets the OS choose)
    !! * `max_clients`: stop after serving this many clients (default 0: never)
    !!
    !! Prints `listening on <address>` once it is ready, then one line per client.

    use, intrinsic :: iso_fortran_env, only: output_unit
    use socket_fortran

    implicit none

    type(socket_type) :: server
    type(socket_type) :: conn
    type(sockaddr_type) :: addr
    type(sockaddr_type) :: peer
    character(len=:), allocatable :: host
    character(len=4096) :: buf
    integer :: port
    integer :: max_clients
    integer :: served
    integer :: n
    integer :: family

    call get_arguments(host, port, max_clients)
    family = AF_INET
    if (index(host, ":") > 0) family = AF_INET6

    call socket(server, family, SOCK_STREAM)
    ! let a restarted server reuse the port at once (on Windows this option means something else)
    if (.not. SF_IS_WINDOWS) call server%setsockopt(SOL_SOCKET, SO_REUSEADDR, 1)
    call server%bind(host, port)
    call server%listen()
    call server%getsockname(addr)
    write (output_unit, "(a)") "listening on "//addr%to_string()
    flush (output_unit)

    served = 0
    do
        call server%accept(conn, peer)
        write (output_unit, "(a)") "connection from "//peer%to_string()
        flush (output_unit)
        do
            call conn%recv_into(buf, n)
            if (n == 0) exit ! the client closed its side
            call conn%sendall(buf(1:n))
        end do
        call conn%close()
        served = served + 1
        if (max_clients > 0) then
            if (served >= max_clients) exit
        end if
    end do
    call server%close()

contains

    subroutine get_arguments(host, port, max_clients)
        !! Read the optional command-line arguments.
        character(len=:), allocatable, intent(out) :: host !! address to listen on
        integer, intent(out) :: port !! port to listen on
        integer, intent(out) :: max_clients !! number of clients to serve, 0 for no limit

        character(len=256) :: arg

        host = "127.0.0.1"
        port = 7000
        max_clients = 0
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
            read (arg, *) max_clients
        end if
    end subroutine get_arguments

end program tcp_echo_server
