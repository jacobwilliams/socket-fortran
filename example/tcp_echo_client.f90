program tcp_echo_client
    !! TCP echo client: sends a message, then prints everything the server
    !! sends back until the server closes the connection.
    !!
    !! Usage: `tcp_echo_client host port message`
    !!
    !! Shows `create_connection` (the host may be a name or a numeric IPv4
    !! or IPv6 address) and error handling with `err`: a refused connection
    !! is reported instead of stopping the program with `error stop`.

    use, intrinsic :: iso_fortran_env, only: output_unit, error_unit
    use socket_fortran

    implicit none

    type(socket_type) :: s
    type(socket_error_type) :: err
    character(len=256) :: host
    character(len=32) :: port_text
    character(len=:), allocatable :: message
    character(len=:), allocatable :: reply
    character(len=:), allocatable :: piece
    integer :: port
    integer :: length

    if (command_argument_count() /= 3) then
        write (error_unit, "(a)") "usage: tcp_echo_client host port message"
        error stop 2
    end if
    call get_command_argument(1, host)
    call get_command_argument(2, port_text)
    read (port_text, *) port
    call get_command_argument(3, length=length)
    allocate (character(len=length) :: message)
    call get_command_argument(3, message)

    call create_connection(s, trim(host), port, err=err)
    if (.not. err%ok()) then
        write (error_unit, "(a)") "tcp_echo_client: "//err%message
        error stop 1
    end if

    call s%sendall(message)
    call s%shutdown(SHUT_WR) ! tell the server we are done sending

    reply = ""
    do
        call s%recv(piece, 4096)
        if (len(piece) == 0) exit ! the server closed the connection
        reply = reply//piece
    end do
    call s%close()

    write (output_unit, "(a)") reply
end program tcp_echo_client
