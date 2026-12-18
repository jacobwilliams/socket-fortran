program udp_echo_client
    !! UDP echo client: sends one datagram and prints the reply.
    !!
    !! Usage: `udp_echo_client host port message`
    !!
    !! The client waits for the reply without a timeout (timeouts arrive in
    !! a later version), so the server must be running.

    use, intrinsic :: iso_fortran_env, only: output_unit, error_unit
    use socket_fortran

    implicit none

    type(socket_type) :: s
    type(sockaddr_type) :: server
    type(sockaddr_type) :: sender
    character(len=256) :: host
    character(len=32) :: port_text
    character(len=:), allocatable :: message
    character(len=:), allocatable :: reply
    integer :: port
    integer :: length

    if (command_argument_count() /= 3) then
        write (error_unit, "(a)") "usage: udp_echo_client host port message"
        error stop 2
    end if
    call get_command_argument(1, host)
    call get_command_argument(2, port_text)
    read (port_text, *) port
    call get_command_argument(3, length=length)
    allocate (character(len=length) :: message)
    call get_command_argument(3, message)

    call make_sockaddr(server, host, port)
    call socket(s, server%family(), SOCK_DGRAM)
    call s%sendto(message, server)
    call s%recvfrom(reply, 65535, sender)
    call s%close()

    write (output_unit, "(a)") reply
end program udp_echo_client
