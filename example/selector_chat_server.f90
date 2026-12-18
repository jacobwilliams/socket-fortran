program selector_chat_server
    !! Line-based chat server: one thread, many clients, with a selector.
    !!
    !! Usage: `selector_chat_server [host [port [max_clients]]]`
    !!
    !! * `host`: address or name to listen on (default `127.0.0.1`)
    !! * `port`: port to listen on (default 7001; 0 lets the OS choose)
    !! * `max_clients`: stop once this many clients have left (default 0: never)
    !!
    !! Each client gets `welcome <id>` when it connects. Every complete line
    !! a client sends is passed on to all the other clients as `<id>: <line>`.
    !! Prints `listening on <address>` once it is ready.
    !!
    !! Shows `selector_type` with non-blocking sockets: the listener and the
    !! clients are registered for `EVENT_READ`, and a client is registered for
    !! `EVENT_WRITE` too only while it has output waiting, so a slow client
    !! never blocks the others.

    use, intrinsic :: iso_fortran_env, only: output_unit
    use socket_fortran

    implicit none

    type :: client_type
        !! One connected client.
        type(socket_type) :: sock !! its socket (closed when the slot is free)
        integer :: id = 0 !! its number, shown to the others
        character(len=:), allocatable :: inbuf !! received text not yet ending in a newline
        character(len=:), allocatable :: outbuf !! text waiting to be sent
    end type client_type

    integer, parameter :: LISTENER = 0 !! selector data value of the listening socket

    type(socket_type) :: server
    type(sockaddr_type) :: addr
    type(selector_type) :: sel
    type(selector_key_type), allocatable :: ready(:)
    type(client_type), allocatable :: clients(:)
    character(len=:), allocatable :: host
    integer :: port
    integer :: max_clients
    integer :: next_id
    integer :: departed
    integer :: k

    call get_arguments(host, port, max_clients)

    call create_server(server, host, port, backlog=1024)
    call server%setblocking(.false.)
    call server%getsockname(addr)
    write (output_unit, "(a)") "listening on "//addr%to_string()
    flush (output_unit)

    allocate (clients(16))
    call sel%register(server, EVENT_READ, LISTENER)
    next_id = 0
    departed = 0
    do
        if (max_clients > 0) then
            if (departed >= max_clients) exit
        end if
        call sel%select(ready)
        do k = 1, size(ready)
            if (ready(k)%data == LISTENER) then
                call accept_clients()
            else
                ! a client may have been dropped earlier in this round
                if (iand(ready(k)%ready, EVENT_READ) /= 0) then
                    if (clients(ready(k)%data)%sock%is_open()) call read_client(ready(k)%data)
                end if
                if (iand(ready(k)%ready, EVENT_WRITE) /= 0) then
                    if (clients(ready(k)%data)%sock%is_open()) call flush_client(ready(k)%data)
                end if
            end if
        end do
    end do

    do k = 1, size(clients)
        if (clients(k)%sock%is_open()) call drop_client(k)
    end do
    call sel%close()
    call server%close()
    write (output_unit, "(a, i0, a)") "served ", departed, " clients"

contains

    subroutine accept_clients()
        !! Accept every waiting connection (the listener is non-blocking).
        type(socket_type) :: conn
        type(socket_error_type) :: err
        integer :: slot

        do
            call server%accept(conn, err=err)
            if (err%is_would_block()) return
            if (.not. err%ok()) then
                ! e.g. the client gave up before it was accepted
                write (output_unit, "(a)") "accept failed: "//socket_error_name(err%code)
                return
            end if
            call conn%setblocking(.false.)
            slot = free_slot()
            next_id = next_id + 1
            clients(slot)%sock = conn
            clients(slot)%id = next_id
            clients(slot)%inbuf = ""
            clients(slot)%outbuf = ""
            call sel%register(conn, EVENT_READ, slot)
            call queue(slot, "welcome "//itoa(next_id)//new_line("a"))
        end do
    end subroutine accept_clients

    subroutine read_client(slot)
        !! Read what a client sent and pass each complete line on.
        integer, intent(in) :: slot !! the client's slot

        character(len=4096) :: buf
        type(socket_error_type) :: err
        integer :: n
        integer :: eol
        integer :: other
        character(len=:), allocatable :: line

        call clients(slot)%sock%recv_into(buf, n, err=err)
        if (err%is_would_block()) return
        if (.not. err%ok()) n = 0 ! e.g. reset by the peer: treat as gone
        if (n == 0) then
            call drop_client(slot)
            return
        end if
        clients(slot)%inbuf = clients(slot)%inbuf//buf(1:n)
        do
            eol = index(clients(slot)%inbuf, new_line("a"))
            if (eol == 0) exit
            line = itoa(clients(slot)%id)//": "//clients(slot)%inbuf(1:eol)
            clients(slot)%inbuf = clients(slot)%inbuf(eol + 1:)
            do other = 1, size(clients)
                if (other == slot) cycle
                if (clients(other)%sock%is_open()) call queue(other, line)
            end do
        end do
    end subroutine read_client

    subroutine queue(slot, text)
        !! Add text to a client's output and send what the OS will take now.
        integer, intent(in) :: slot !! the client's slot
        character(len=*), intent(in) :: text !! the text to send

        clients(slot)%outbuf = clients(slot)%outbuf//text
        call flush_client(slot)
    end subroutine queue

    subroutine flush_client(slot)
        !! Send as much waiting output as the OS will take, and watch for
        !! `EVENT_WRITE` only while some is left.
        integer, intent(in) :: slot !! the client's slot

        type(socket_error_type) :: err
        integer :: nsent

        do while (len(clients(slot)%outbuf) > 0)
            call clients(slot)%sock%send(clients(slot)%outbuf, nsent, err=err)
            if (err%is_would_block()) exit
            if (.not. err%ok()) then
                call drop_client(slot) ! e.g. the client has gone
                return
            end if
            clients(slot)%outbuf = clients(slot)%outbuf(nsent + 1:)
        end do
        if (len(clients(slot)%outbuf) > 0) then
            call sel%modify(clients(slot)%sock, ior(EVENT_READ, EVENT_WRITE))
        else
            call sel%modify(clients(slot)%sock, EVENT_READ)
        end if
    end subroutine flush_client

    subroutine drop_client(slot)
        !! Unregister and close a client, freeing its slot.
        integer, intent(in) :: slot !! the client's slot

        call sel%unregister(clients(slot)%sock)
        call clients(slot)%sock%close()
        clients(slot)%inbuf = ""
        clients(slot)%outbuf = ""
        departed = departed + 1
    end subroutine drop_client

    function free_slot() result(slot)
        !! A free client slot, growing the table if every slot is in use.
        integer :: slot !! index into `clients`

        type(client_type), allocatable :: grown(:)

        do slot = 1, size(clients)
            if (.not. clients(slot)%sock%is_open()) return
        end do
        slot = size(clients) + 1
        allocate (grown(2*size(clients)))
        grown(1:size(clients)) = clients
        call move_alloc(grown, clients)
    end function free_slot

    function itoa(i) result(text)
        !! An integer as text.
        integer, intent(in) :: i !! the integer
        character(len=:), allocatable :: text !! its decimal digits

        character(len=16) :: buf

        write (buf, "(i0)") i
        text = trim(buf)
    end function itoa

    subroutine get_arguments(host, port, max_clients)
        !! Read the optional command-line arguments.
        character(len=:), allocatable, intent(out) :: host !! address to listen on
        integer, intent(out) :: port !! port to listen on
        integer, intent(out) :: max_clients !! stop after this many clients leave, 0 for never

        character(len=256) :: arg

        host = "127.0.0.1"
        port = 7001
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

end program selector_chat_server
