program timeout_demo
    !! Timeouts and non-blocking mode, on a connection to itself.
    !!
    !! Usage: `timeout_demo [seconds]` (default 0.5)
    !!
    !! Connects a client to a loopback listener, then shows three ways to
    !! wait for data that has not arrived: a `recv` with a timeout (which
    !! fails with a timeout error after about `seconds`), a non-blocking
    !! `recv` (which fails at once with "would block"), and a selector
    !! `select` with a timeout (which returns no ready sockets).

    use, intrinsic :: iso_fortran_env, only: output_unit, int64
    use socket_fortran

    implicit none

    type(socket_type) :: server
    type(socket_type) :: client
    type(socket_type) :: conn
    type(sockaddr_type) :: addr
    type(selector_type) :: sel
    type(selector_key_type), allocatable :: ready(:)
    type(socket_error_type) :: err
    character(len=:), allocatable :: data
    character(len=64) :: arg
    real(dp) :: seconds
    real(dp) :: start

    seconds = 0.5_dp
    if (command_argument_count() >= 1) then
        call get_command_argument(1, arg)
        read (arg, *) seconds
    end if

    call create_server(server, "127.0.0.1", 0)
    call server%getsockname(addr)
    call create_connection(client, "127.0.0.1", addr%port(), timeout=seconds)
    call server%accept(conn)

    ! 1. a timeout: recv waits at most `seconds`
    call conn%settimeout(seconds)
    start = now()
    call conn%recv(data, 100, err=err)
    if (err%is_timeout()) then
        write (output_unit, "(a, f5.2, a)") "recv with a timeout: timed out after ", now() - start, " s"
    else
        write (output_unit, "(a)") "recv with a timeout: unexpected result"
    end if

    ! 2. non-blocking: recv fails at once
    call conn%setblocking(.false.)
    call conn%recv(data, 100, err=err)
    if (err%is_would_block()) then
        write (output_unit, "(a)") "non-blocking recv: would block ("//socket_error_name(err%code)//")"
    else
        write (output_unit, "(a)") "non-blocking recv: unexpected result"
    end if

    ! 3. a selector: wait for readiness, then recv without blocking
    call sel%register(conn, EVENT_READ)
    call sel%select(ready, seconds)
    write (output_unit, "(a, i0, a)") "select before data: ", size(ready), " ready"
    call client%sendall("hello")
    call sel%select(ready, seconds)
    write (output_unit, "(a, i0, a)") "select after data: ", size(ready), " ready"
    call conn%recv(data, 100)
    write (output_unit, "(a)") "received: "//data

    call sel%unregister(conn)
    call conn%close()
    call client%close()
    call server%close()

contains

    function now() result(t)
        !! Monotonic wall-clock time in seconds.
        real(dp) :: t !! seconds since an arbitrary start

        integer(int64) :: count
        integer(int64) :: rate

        call system_clock(count, rate)
        t = real(count, dp)/real(rate, dp)
    end function now

end program timeout_demo
