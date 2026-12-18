program unix_socket_ipc
    !! Talk between processes on one machine over a Unix-domain socket.
    !!
    !! Usage:
    !!
    !! * `unix_socket_ipc server path [max_clients]`: an echo server on
    !!   `path`; stops after `max_clients` clients (default 0: never)
    !! * `unix_socket_ipc client path message`: sends `message`, prints the
    !!   reply
    !!
    !! The server prints `listening on <path>` once it is ready. Unix sockets
    !! work on Linux, macOS, FreeBSD and Windows 10 1803+ (stream sockets);
    !! the path is a file, which the server removes before `bind` and after
    !! closing. On Linux, a path starting with `@` is used as an abstract
    !! name (no file), as `ss` and `netstat` show them.

    use, intrinsic :: iso_fortran_env, only: output_unit, error_unit
    use socket_fortran

    implicit none

    character(len=1024) :: arg
    character(len=:), allocatable :: mode
    character(len=:), allocatable :: path

    if (command_argument_count() < 2) then
        write (error_unit, "(a)") "usage: unix_socket_ipc server path [max_clients]"
        write (error_unit, "(a)") "       unix_socket_ipc client path message"
        error stop 2
    end if
    call get_command_argument(1, arg)
    mode = trim(arg)
    call get_command_argument(2, arg)
    path = trim(arg)
    if (path(1:1) == "@") path = achar(0)//path(2:)

    if (mode == "server") then
        call serve(path)
    else if (mode == "client") then
        call get_command_argument(3, arg)
        call request(path, trim(arg))
    else
        error stop "unix_socket_ipc: the mode must be server or client"
    end if

contains

    subroutine serve(path)
        !! Echo every client's data back to it.
        character(len=*), intent(in) :: path !! the socket path

        type(socket_type) :: server
        type(socket_type) :: conn
        type(sockaddr_type) :: addr
        character(len=4096) :: buf
        integer :: max_clients
        integer :: served
        integer :: n

        max_clients = 0
        if (command_argument_count() >= 3) then
            call get_command_argument(3, arg)
            read (arg, *) max_clients
        end if

        call socket(server, AF_UNIX, SOCK_STREAM)
        call remove_socket_file(path) ! a stale file from an earlier run would make bind fail
        call server%bind(path)
        call server%listen()
        call server%getsockname(addr)
        write (output_unit, "(a)") "listening on "//addr%to_string()
        flush (output_unit)

        served = 0
        do
            call server%accept(conn)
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
        call remove_socket_file(path)
    end subroutine serve

    subroutine request(path, message)
        !! Send a message and print the whole reply.
        character(len=*), intent(in) :: path !! the socket path
        character(len=*), intent(in) :: message !! the message

        type(socket_type) :: sock
        character(len=:), allocatable :: reply
        character(len=:), allocatable :: chunk

        call socket(sock, AF_UNIX, SOCK_STREAM)
        call sock%connect(path)
        call sock%sendall(message)
        call sock%shutdown(SHUT_WR) ! no more data: the server sees end of stream
        reply = ""
        do
            call sock%recv(chunk, 4096)
            if (len(chunk) == 0) exit
            reply = reply//chunk
        end do
        call sock%close()
        write (output_unit, "(a)") reply
    end subroutine request

end program unix_socket_ipc
