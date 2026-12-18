module test_selector
    !! `selector_type`: registration, readiness of listeners and connected
    !! sockets, timeouts, many connections and a large non-blocking
    !! transfer, over loopback in one process.

    use testdrive, only: new_unittest, unittest_type, error_type, check
    use socket_fortran
    use sf_kinds, only: int64
    use test_util, only: error_text

    implicit none

    private

    public :: collect_selector

    integer, parameter :: NUM_CLIENTS = 100 !! connections in `many_connections` (below the macOS default fd limit of 256)

contains

    subroutine collect_selector(testsuite)
        !! Register the selector tests with test-drive.
        type(unittest_type), allocatable, intent(out) :: testsuite(:) !! the tests in this suite

        testsuite = [ &
                    new_unittest("register_and_errors", test_register_and_errors), &
                    new_unittest("write_ready", test_write_ready), &
                    new_unittest("read_ready", test_read_ready), &
                    new_unittest("listener_readable", test_listener_readable), &
                    new_unittest("select_timeout", test_select_timeout), &
                    new_unittest("empty_selector", test_empty_selector), &
                    new_unittest("eof_readable", test_eof_readable), &
                    new_unittest("many_connections", test_many_connections), &
                    new_unittest("large_transfer", test_large_transfer) &
                    ]
    end subroutine collect_selector

    subroutine require_ok(error, err, what)
        !! Fail the test if `err` holds an error.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        type(socket_error_type), intent(in) :: err !! status of the last call
        character(len=*), intent(in) :: what !! the call, for the failure message

        call check(error, err%ok(), what//": "//error_text(err))
    end subroutine require_ok

    function now() result(seconds)
        !! Monotonic wall-clock time in seconds.
        real(dp) :: seconds !! seconds since an arbitrary start

        integer(int64) :: count
        integer(int64) :: rate

        call system_clock(count, rate)
        seconds = real(count, dp)/real(rate, dp)
    end function now

    subroutine listener(error, srv, port)
        !! A TCP listener on 127.0.0.1 (port chosen by the OS).
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        type(socket_type), intent(out) :: srv !! the listening socket
        integer, intent(out) :: port !! its port

        type(sockaddr_type) :: addr
        type(socket_error_type) :: err

        port = 0
        call create_server(srv, "127.0.0.1", 0, backlog=2*NUM_CLIENTS, err=err)
        call require_ok(error, err, "create_server")
        if (allocated(error)) return
        call srv%getsockname(addr, err)
        call require_ok(error, err, "getsockname")
        if (allocated(error)) return
        port = addr%port()
    end subroutine listener

    subroutine tcp_pair(error, srv, cli, conn)
        !! A listener, a client connected to it and the accepted socket.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        type(socket_type), intent(out) :: srv !! the listening socket
        type(socket_type), intent(out) :: cli !! the client socket
        type(socket_type), intent(out) :: conn !! the accepted socket

        type(socket_error_type) :: err
        integer :: port

        call listener(error, srv, port)
        if (allocated(error)) return
        call create_connection(cli, "127.0.0.1", port, err=err)
        call require_ok(error, err, "create_connection")
        if (allocated(error)) return
        call srv%accept(conn, err=err)
        call require_ok(error, err, "accept")
    end subroutine tcp_pair

    subroutine close_all(a, b, c)
        !! Close three sockets.
        type(socket_type), intent(inout) :: a !! first socket
        type(socket_type), intent(inout) :: b !! second socket
        type(socket_type), intent(inout) :: c !! third socket

        call a%close()
        call b%close()
        call c%close()
    end subroutine close_all

    subroutine test_register_and_errors(error)
        !! `register`, `modify`, `get_key`, `get_keys` and `unregister`, and
        !! the errors for bad arguments.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: a
        type(socket_type) :: b
        type(socket_type) :: closed
        type(selector_type) :: sel
        type(selector_key_type) :: key
        type(selector_key_type), allocatable :: keys(:)
        type(socket_error_type) :: err

        call socket(a, AF_INET, SOCK_STREAM, err=err)
        call require_ok(error, err, "socket a")
        if (.not. allocated(error)) then
            call socket(b, AF_INET, SOCK_DGRAM, err=err)
            call require_ok(error, err, "socket b")
        end if
        if (.not. allocated(error)) then
            call sel%register(a, EVENT_READ, 7, err)
            call require_ok(error, err, "register a")
        end if
        if (.not. allocated(error)) then
            call sel%register(b, ior(EVENT_READ, EVENT_WRITE), err=err)
            call require_ok(error, err, "register b")
        end if
        if (.not. allocated(error)) call check(error, sel%count(), 2, "count")
        if (.not. allocated(error)) then
            call sel%register(a, EVENT_WRITE, err=err)
            call check(error, err%code, SF_EINVAL, "duplicate register: "//error_text(err))
        end if
        if (.not. allocated(error)) then
            call sel%register(closed, EVENT_READ, err=err)
            call check(error, err%code, SF_ECLOSED, "register closed: "//error_text(err))
        end if
        if (.not. allocated(error)) then
            call sel%modify(a, 0, err=err)
            call check(error, err%code, SF_EINVAL, "modify with no events: "//error_text(err))
        end if
        if (.not. allocated(error)) then
            call sel%modify(a, 4, err=err)
            call check(error, err%code, SF_EINVAL, "modify with a bad event: "//error_text(err))
        end if
        if (.not. allocated(error)) then
            call sel%modify(a, EVENT_WRITE, err=err)
            call require_ok(error, err, "modify")
        end if
        if (.not. allocated(error)) then
            call sel%get_key(a, key, err)
            call require_ok(error, err, "get_key")
        end if
        if (.not. allocated(error)) call check(error, key%events, EVENT_WRITE, "events after modify")
        if (.not. allocated(error)) call check(error, key%data, 7, "modify without data keeps it")
        if (.not. allocated(error)) then
            keys = sel%get_keys()
            call check(error, size(keys), 2, "get_keys size")
        end if
        if (.not. allocated(error)) call check(error, keys(1)%sock%fileno() == a%fileno(), "get_keys order")
        if (.not. allocated(error)) call check(error, keys(2)%data, 0, "default data")
        if (.not. allocated(error)) then
            call sel%unregister(a, err)
            call require_ok(error, err, "unregister")
        end if
        if (.not. allocated(error)) call check(error, sel%count(), 1, "count after unregister")
        if (.not. allocated(error)) then
            call sel%unregister(a, err)
            call check(error, err%code, SF_EINVAL, "unregister twice: "//error_text(err))
        end if
        if (.not. allocated(error)) then
            call sel%get_key(a, key, err)
            call check(error, err%code, SF_EINVAL, "get_key of an unregistered socket: "//error_text(err))
        end if
        if (.not. allocated(error)) then
            call sel%close()
            call check(error, sel%count(), 0, "count after close")
        end if
        if (.not. allocated(error)) then
            ! the sockets stay open, and the selector can be used again
            call sel%register(b, EVENT_READ, err=err)
            call require_ok(error, err, "register after close")
        end if
        call sel%close()
        call a%close()
        call b%close()
    end subroutine test_register_and_errors

    subroutine test_write_ready(error)
        !! A connected socket with room to send is writable.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: srv
        type(socket_type) :: cli
        type(socket_type) :: conn
        type(selector_type) :: sel
        type(selector_key_type), allocatable :: ready(:)
        type(socket_error_type) :: err

        call tcp_pair(error, srv, cli, conn)
        if (.not. allocated(error)) then
            call sel%register(cli, EVENT_WRITE, 42, err)
            call require_ok(error, err, "register")
        end if
        if (.not. allocated(error)) then
            call sel%select(ready, 2.0_dp, err)
            call require_ok(error, err, "select")
        end if
        if (.not. allocated(error)) call check(error, size(ready), 1, "ready count")
        if (.not. allocated(error)) call check(error, ready(1)%ready, EVENT_WRITE, "ready events")
        if (.not. allocated(error)) call check(error, ready(1)%data, 42, "data")
        call sel%close()
        call close_all(srv, cli, conn)
    end subroutine test_write_ready

    subroutine test_read_ready(error)
        !! A socket is readable only once data has arrived.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: srv
        type(socket_type) :: cli
        type(socket_type) :: conn
        type(selector_type) :: sel
        type(selector_key_type), allocatable :: ready(:)
        type(socket_error_type) :: err
        character(len=:), allocatable :: data

        call tcp_pair(error, srv, cli, conn)
        if (.not. allocated(error)) then
            call sel%register(conn, ior(EVENT_READ, EVENT_WRITE), err=err)
            call require_ok(error, err, "register")
        end if
        if (.not. allocated(error)) then
            call sel%select(ready, 0.0_dp, err)
            call require_ok(error, err, "select")
        end if
        if (.not. allocated(error)) call check(error, size(ready), 1, "writable only: count")
        if (.not. allocated(error)) call check(error, ready(1)%ready, EVENT_WRITE, "writable only")
        if (.not. allocated(error)) then
            call sel%modify(conn, EVENT_READ, err=err)
            call require_ok(error, err, "modify")
        end if
        if (.not. allocated(error)) then
            call sel%select(ready, 0.0_dp, err)
            call require_ok(error, err, "select")
        end if
        if (.not. allocated(error)) call check(error, size(ready), 0, "readable before data")
        if (.not. allocated(error)) then
            call cli%sendall("hello", err=err)
            call require_ok(error, err, "sendall")
        end if
        if (.not. allocated(error)) then
            call sel%select(ready, 2.0_dp, err)
            call require_ok(error, err, "select")
        end if
        if (.not. allocated(error)) call check(error, size(ready), 1, "not readable after data")
        if (.not. allocated(error)) call check(error, ready(1)%ready, EVENT_READ, "ready events")
        if (.not. allocated(error)) then
            call ready(1)%sock%recv(data, 100, err=err)
            call require_ok(error, err, "recv")
        end if
        if (.not. allocated(error)) call check(error, data, "hello", "data")
        call sel%close()
        call close_all(srv, cli, conn)
    end subroutine test_read_ready

    subroutine test_listener_readable(error)
        !! A listener is readable when a connection is waiting to be accepted.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: srv
        type(socket_type) :: cli
        type(socket_type) :: conn
        type(selector_type) :: sel
        type(selector_key_type), allocatable :: ready(:)
        type(socket_error_type) :: err
        integer :: port

        call listener(error, srv, port)
        if (.not. allocated(error)) then
            call sel%register(srv, EVENT_READ, err=err)
            call require_ok(error, err, "register")
        end if
        if (.not. allocated(error)) then
            call sel%select(ready, 0.0_dp, err)
            call require_ok(error, err, "select")
        end if
        if (.not. allocated(error)) call check(error, size(ready), 0, "readable with no client")
        if (.not. allocated(error)) then
            call create_connection(cli, "127.0.0.1", port, err=err)
            call require_ok(error, err, "create_connection")
        end if
        if (.not. allocated(error)) then
            call sel%select(ready, 2.0_dp, err)
            call require_ok(error, err, "select")
        end if
        if (.not. allocated(error)) call check(error, size(ready), 1, "not readable with a client")
        if (.not. allocated(error)) then
            call srv%accept(conn, err=err)
            call require_ok(error, err, "accept")
        end if
        call sel%close()
        call close_all(srv, cli, conn)
    end subroutine test_listener_readable

    subroutine test_select_timeout(error)
        !! `select` returns no keys after the timeout.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: srv
        type(socket_type) :: cli
        type(socket_type) :: conn
        type(selector_type) :: sel
        type(selector_key_type), allocatable :: ready(:)
        type(socket_error_type) :: err
        real(dp) :: start
        real(dp) :: elapsed

        call tcp_pair(error, srv, cli, conn)
        if (.not. allocated(error)) then
            call sel%register(conn, EVENT_READ, err=err)
            call require_ok(error, err, "register")
        end if
        if (.not. allocated(error)) then
            start = now()
            call sel%select(ready, 0.25_dp, err)
            elapsed = now() - start
            call require_ok(error, err, "select")
        end if
        if (.not. allocated(error)) call check(error, size(ready), 0, "ready count")
        if (.not. allocated(error)) call check(error, elapsed >= 0.2_dp, "select returned too early")
        if (.not. allocated(error)) call check(error, elapsed < 2.0_dp, "select returned too late")
        call sel%close()
        call close_all(srv, cli, conn)
    end subroutine test_select_timeout

    subroutine test_empty_selector(error)
        !! An empty selector sleeps for the timeout; without one it is an
        !! error (it would wait forever).
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(selector_type) :: sel
        type(selector_key_type), allocatable :: ready(:)
        type(socket_error_type) :: err
        real(dp) :: start
        real(dp) :: elapsed

        call sel%select(ready, err=err)
        call check(error, err%code, SF_EINVAL, "select with no sockets and no timeout: "//error_text(err))
        if (allocated(error)) return
        start = now()
        call sel%select(ready, 0.1_dp, err)
        elapsed = now() - start
        call require_ok(error, err, "select with a timeout")
        if (allocated(error)) return
        call check(error, size(ready), 0, "ready count")
        if (allocated(error)) return
        call check(error, elapsed >= 0.05_dp, "empty select returned too early")
    end subroutine test_empty_selector

    subroutine test_eof_readable(error)
        !! A socket whose peer closed is readable, and `recv` returns "".
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: srv
        type(socket_type) :: cli
        type(socket_type) :: conn
        type(selector_type) :: sel
        type(selector_key_type), allocatable :: ready(:)
        type(socket_error_type) :: err
        character(len=:), allocatable :: data

        call tcp_pair(error, srv, cli, conn)
        if (.not. allocated(error)) then
            call sel%register(conn, EVENT_READ, err=err)
            call require_ok(error, err, "register")
        end if
        if (.not. allocated(error)) then
            call cli%close()
            call sel%select(ready, 2.0_dp, err)
            call require_ok(error, err, "select")
        end if
        if (.not. allocated(error)) call check(error, size(ready), 1, "not readable at end of stream")
        if (.not. allocated(error)) then
            call conn%recv(data, 100, err=err)
            call require_ok(error, err, "recv")
        end if
        if (.not. allocated(error)) call check(error, len(data), 0, "recv at end of stream")
        call sel%close()
        call close_all(srv, cli, conn)
    end subroutine test_eof_readable

    subroutine test_many_connections(error)
        !! A selector serves many connections at once: the listener and every
        !! accepted socket are registered, and each client's message arrives
        !! on the accepted socket with that client's data value.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: srv
        type(socket_type) :: clients(NUM_CLIENTS)
        type(socket_type) :: conns(NUM_CLIENTS)
        type(socket_type) :: conn
        type(selector_type) :: sel
        type(selector_key_type), allocatable :: ready(:)
        type(socket_error_type) :: err
        character(len=:), allocatable :: data
        character(len=16) :: expected
        logical :: received(NUM_CLIENTS)
        integer :: port
        integer :: naccepted
        integer :: i
        integer :: k
        integer :: rounds

        received = .false.
        naccepted = 0
        call listener(error, srv, port)
        if (.not. allocated(error)) then
            call sel%register(srv, EVENT_READ, 0, err)
            call require_ok(error, err, "register listener")
        end if
        do i = 1, NUM_CLIENTS
            if (allocated(error)) exit
            call create_connection(clients(i), "127.0.0.1", port, err=err)
            call require_ok(error, err, "create_connection")
        end do

        ! accept every client, then each sends "client <i>"
        rounds = 0
        do while (.not. allocated(error))
            if (naccepted == NUM_CLIENTS) exit
            rounds = rounds + 1
            if (rounds > 10*NUM_CLIENTS) then
                call check(error, .false., "accepting took too many rounds")
                exit
            end if
            call sel%select(ready, 5.0_dp, err)
            call require_ok(error, err, "select (accept)")
            if (allocated(error)) exit
            call check(error, size(ready) > 0, "select timed out while accepting")
            if (allocated(error)) exit
            call srv%accept(conn, err=err)
            call require_ok(error, err, "accept")
            if (allocated(error)) exit
            naccepted = naccepted + 1
            conns(naccepted) = conn
        end do
        do i = 1, naccepted
            if (allocated(error)) exit
            call sel%register(conns(i), EVENT_READ, i, err)
            call require_ok(error, err, "register connection")
        end do
        if (.not. allocated(error)) then
            call sel%unregister(srv, err)
            call require_ok(error, err, "unregister listener")
        end if
        do i = 1, NUM_CLIENTS
            if (allocated(error)) exit
            write (expected, '("client ", i0)') i
            call clients(i)%sendall(trim(expected), err=err)
            call require_ok(error, err, "sendall")
        end do

        ! read until every connection has delivered a message
        rounds = 0
        do while (.not. allocated(error))
            if (all(received(1:naccepted))) exit
            rounds = rounds + 1
            if (rounds > 10*NUM_CLIENTS) then
                call check(error, .false., "reading took too many rounds")
                exit
            end if
            call sel%select(ready, 5.0_dp, err)
            call require_ok(error, err, "select (read)")
            if (allocated(error)) exit
            call check(error, size(ready) > 0, "select timed out while reading")
            if (allocated(error)) exit
            do k = 1, size(ready)
                call ready(k)%sock%recv(data, 100, err=err)
                call require_ok(error, err, "recv")
                if (allocated(error)) exit
                call check(error, len(data) > 0, "unexpected end of stream")
                if (allocated(error)) exit
                ! accepted sockets need not match the clients' order: check
                ! the message is from some client not yet seen
                read (data(8:), *) i
                call check(error, .not. received(i), "message received twice")
                if (allocated(error)) exit
                received(i) = .true.
                call sel%unregister(ready(k)%sock, err)
                call require_ok(error, err, "unregister")
                if (allocated(error)) exit
            end do
        end do
        if (.not. allocated(error)) call check(error, naccepted, NUM_CLIENTS, "accepted")
        if (.not. allocated(error)) call check(error, count(received), NUM_CLIENTS, "messages")
        if (.not. allocated(error)) call check(error, sel%count(), 0, "keys left")

        call sel%close()
        do i = 1, NUM_CLIENTS
            call clients(i)%close()
            call conns(i)%close()
        end do
        call srv%close()
    end subroutine test_many_connections

    subroutine test_large_transfer(error)
        !! 8 MiB through a pair of non-blocking sockets, driven by a selector:
        !! partial sends and receives are handled as they come.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        integer, parameter :: TOTAL = 8*1024*1024
        integer, parameter :: CHUNK = 65536

        type(socket_type) :: srv
        type(socket_type) :: cli
        type(socket_type) :: conn
        type(selector_type) :: sel
        type(selector_key_type), allocatable :: ready(:)
        type(socket_error_type) :: err
        character(len=:), allocatable :: payload
        character(len=CHUNK) :: buf
        integer :: nsent
        integer :: nrecv
        integer :: n
        integer :: i
        integer :: k
        integer :: rounds
        logical :: sending

        call tcp_pair(error, srv, cli, conn)
        if (.not. allocated(error)) then
            call cli%setblocking(.false., err)
            call require_ok(error, err, "setblocking client")
        end if
        if (.not. allocated(error)) then
            call conn%setblocking(.false., err)
            call require_ok(error, err, "setblocking server")
        end if
        if (.not. allocated(error)) then
            call sel%register(cli, EVENT_WRITE, 1, err)
            call require_ok(error, err, "register client")
        end if
        if (.not. allocated(error)) then
            call sel%register(conn, EVENT_READ, 2, err)
            call require_ok(error, err, "register server")
        end if
        if (.not. allocated(error)) then
            allocate (character(len=TOTAL) :: payload)
            do i = 1, TOTAL
                payload(i:i) = achar(mod(i, 251))
            end do
        end if

        nsent = 0
        nrecv = 0
        sending = .true.
        rounds = 0
        do while (.not. allocated(error))
            if (nrecv >= TOTAL) exit
            rounds = rounds + 1
            if (rounds > 1000000) then
                call check(error, .false., "transfer took too many rounds")
                exit
            end if
            call sel%select(ready, 5.0_dp, err)
            call require_ok(error, err, "select")
            if (allocated(error)) exit
            call check(error, size(ready) > 0, "select timed out during the transfer")
            if (allocated(error)) exit
            do k = 1, size(ready)
                if (ready(k)%data == 1) then
                    call cli%send(payload(nsent + 1:min(nsent + CHUNK, TOTAL)), n, err=err)
                    if (err%is_would_block()) cycle
                    call require_ok(error, err, "send")
                    if (allocated(error)) exit
                    nsent = nsent + n
                    if (nsent >= TOTAL) then
                        call sel%unregister(cli, err)
                        call require_ok(error, err, "unregister client")
                        if (allocated(error)) exit
                        sending = .false.
                    end if
                else
                    call conn%recv_into(buf, n, err=err)
                    if (err%is_would_block()) cycle
                    call require_ok(error, err, "recv_into")
                    if (allocated(error)) exit
                    call check(error, n > 0, "unexpected end of stream")
                    if (allocated(error)) exit
                    call check(error, buf(1:n) == payload(nrecv + 1:nrecv + n), "data mismatch")
                    if (allocated(error)) exit
                    nrecv = nrecv + n
                end if
            end do
        end do
        if (.not. allocated(error)) call check(error, .not. sending, "sender not finished")
        if (.not. allocated(error)) call check(error, nrecv, TOTAL, "bytes received")
        call sel%close()
        call close_all(srv, cli, conn)
    end subroutine test_large_transfer

end module test_selector
