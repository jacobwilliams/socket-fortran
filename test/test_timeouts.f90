module test_timeouts
    !! Timeouts and non-blocking mode: `settimeout`, `setblocking`, the
    !! default timeout, and timeouts of `recv`, `accept`, `connect` and
    !! `sendall`, over loopback in one process.

    use testdrive, only: new_unittest, unittest_type, error_type, check
    use socket_fortran
    use sf_kinds, only: int64
    use test_util, only: error_text

    implicit none

    private

    public :: collect_timeouts

contains

    subroutine collect_timeouts(testsuite)
        !! Register the timeout tests with test-drive.
        type(unittest_type), allocatable, intent(out) :: testsuite(:) !! the tests in this suite

        testsuite = [ &
                    new_unittest("settimeout_roundtrip", test_settimeout_roundtrip), &
                    new_unittest("recv_timeout", test_recv_timeout), &
                    new_unittest("accept_timeout", test_accept_timeout), &
                    new_unittest("nonblocking_would_block", test_nonblocking_would_block), &
                    new_unittest("nonblocking_connect", test_nonblocking_connect), &
                    new_unittest("connect_with_timeout", test_connect_with_timeout), &
                    new_unittest("connect_ex_refused_timeout", test_connect_ex_refused_timeout), &
                    new_unittest("sendall_timeout", test_sendall_timeout), &
                    new_unittest("default_timeout", test_default_timeout), &
                    new_unittest("accepted_socket_blocking", test_accepted_socket_blocking), &
                    new_unittest("create_connection_timeout", test_create_connection_timeout) &
                    ]
    end subroutine collect_timeouts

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
        !! A blocking TCP listener on 127.0.0.1 (port chosen by the OS).
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        type(socket_type), intent(out) :: srv !! the listening socket
        integer, intent(out) :: port !! its port

        type(sockaddr_type) :: addr
        type(socket_error_type) :: err

        port = 0
        call create_server(srv, "127.0.0.1", 0, err=err)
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

    subroutine test_settimeout_roundtrip(error)
        !! `settimeout`, `gettimeout`, `setblocking` and `getblocking` agree,
        !! as in Python.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: s
        type(socket_error_type) :: err

        call socket(s, AF_INET, SOCK_STREAM, err=err)
        call require_ok(error, err, "socket")
        if (allocated(error)) return
        call check(error, s%gettimeout() == SF_BLOCKING, "new socket is not blocking")
        if (allocated(error)) return
        call check(error, s%getblocking(), "getblocking of a new socket")
        if (allocated(error)) return
        call s%settimeout(0.5_dp, err)
        call require_ok(error, err, "settimeout(0.5)")
        if (allocated(error)) return
        call check(error, s%gettimeout() == 0.5_dp, "gettimeout after settimeout(0.5)")
        if (allocated(error)) return
        call check(error, s%getblocking(), "a socket with a timeout is blocking")
        if (allocated(error)) return
        call s%setblocking(.false., err)
        call require_ok(error, err, "setblocking(.false.)")
        if (allocated(error)) return
        call check(error, s%gettimeout() == 0.0_dp, "setblocking(.false.) sets timeout 0")
        if (allocated(error)) return
        call check(error, .not. s%getblocking(), "getblocking after setblocking(.false.)")
        if (allocated(error)) return
        call s%settimeout(-3.0_dp, err)
        call require_ok(error, err, "settimeout(-3)")
        if (allocated(error)) return
        call check(error, s%gettimeout() == SF_BLOCKING, "a negative timeout means blocking")
        if (allocated(error)) return
        call s%close()
        call s%settimeout(1.0_dp, err)
        call check(error, err%is_closed(), "settimeout on a closed socket: "//error_text(err))
    end subroutine test_settimeout_roundtrip

    subroutine test_recv_timeout(error)
        !! `recv` with nothing to read times out after about the timeout.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: srv
        type(socket_type) :: cli
        type(socket_type) :: conn
        type(socket_error_type) :: err
        character(len=:), allocatable :: data
        real(dp) :: start
        real(dp) :: elapsed

        call tcp_pair(error, srv, cli, conn)
        if (allocated(error)) then
            call close_all(srv, cli, conn)
            return
        end if
        call conn%settimeout(0.3_dp, err)
        call require_ok(error, err, "settimeout")
        if (.not. allocated(error)) then
            start = now()
            call conn%recv(data, 100, err=err)
            elapsed = now() - start
            call check(error, err%is_timeout(), "recv did not time out: "//error_text(err))
        end if
        if (.not. allocated(error)) call check(error, err%code, SF_ETIMEDOUT, "timeout code")
        if (.not. allocated(error)) then
            call check(error, elapsed >= 0.2_dp, "recv returned too early")
        end if
        if (.not. allocated(error)) call check(error, elapsed < 2.0_dp, "recv returned too late")
        if (.not. allocated(error)) then
            ! the socket still works after a timeout
            call cli%sendall("hi", err=err)
            call require_ok(error, err, "sendall")
        end if
        if (.not. allocated(error)) then
            call conn%recv(data, 100, err=err)
            call require_ok(error, err, "recv after timeout")
        end if
        if (.not. allocated(error)) call check(error, data, "hi", "data after timeout")
        call close_all(srv, cli, conn)
    end subroutine test_recv_timeout

    subroutine test_accept_timeout(error)
        !! `accept` with no client times out.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: srv
        type(socket_type) :: conn
        type(socket_error_type) :: err
        integer :: port

        call listener(error, srv, port)
        if (allocated(error)) then
            call srv%close()
            return
        end if
        call srv%settimeout(0.2_dp, err)
        call require_ok(error, err, "settimeout")
        if (.not. allocated(error)) then
            call srv%accept(conn, err=err)
            call check(error, err%is_timeout(), "accept did not time out: "//error_text(err))
        end if
        if (.not. allocated(error)) call check(error, .not. conn%is_open(), "accept left a socket open")
        call srv%close()
    end subroutine test_accept_timeout

    subroutine test_nonblocking_would_block(error)
        !! Non-blocking `recv` and `accept` fail at once with `SF_EWOULDBLOCK`.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: srv
        type(socket_type) :: cli
        type(socket_type) :: conn
        type(socket_type) :: other
        type(socket_error_type) :: err
        character(len=:), allocatable :: data

        call tcp_pair(error, srv, cli, conn)
        if (allocated(error)) then
            call close_all(srv, cli, conn)
            return
        end if
        call conn%setblocking(.false., err)
        call require_ok(error, err, "setblocking")
        if (.not. allocated(error)) then
            call conn%recv(data, 100, err=err)
            call check(error, err%is_would_block(), "recv: "//error_text(err))
        end if
        if (.not. allocated(error)) call check(error, err%code, SF_EWOULDBLOCK, "recv code")
        if (.not. allocated(error)) then
            call srv%setblocking(.false., err)
            call require_ok(error, err, "listener setblocking")
        end if
        if (.not. allocated(error)) then
            call srv%accept(other, err=err)
            call check(error, err%is_would_block(), "accept: "//error_text(err))
        end if
        call close_all(srv, cli, conn)
    end subroutine test_nonblocking_would_block

    subroutine test_nonblocking_connect(error)
        !! A non-blocking `connect` reports `SF_EINPROGRESS` (or succeeds at
        !! once); the socket becomes writable when connected, with `SO_ERROR`
        !! 0, and data then flows.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: srv
        type(socket_type) :: cli
        type(socket_type) :: conn
        type(selector_type) :: sel
        type(selector_key_type), allocatable :: ready(:)
        type(socket_error_type) :: err
        character(len=:), allocatable :: data
        integer :: port
        integer :: pending_error

        call listener(error, srv, port)
        if (allocated(error)) then
            call srv%close()
            return
        end if
        call socket(cli, AF_INET, SOCK_STREAM, err=err)
        call require_ok(error, err, "socket")
        if (.not. allocated(error)) then
            call cli%setblocking(.false., err)
            call require_ok(error, err, "setblocking")
        end if
        if (.not. allocated(error)) then
            call cli%connect("127.0.0.1", port, err)
            if (.not. err%ok()) call check(error, err%code, SF_EINPROGRESS, "connect: "//error_text(err))
        end if
        if (.not. allocated(error)) then
            call sel%register(cli, EVENT_WRITE, err=err)
            call require_ok(error, err, "register")
        end if
        if (.not. allocated(error)) then
            call sel%select(ready, 5.0_dp, err)
            call require_ok(error, err, "select")
        end if
        if (.not. allocated(error)) call check(error, size(ready), 1, "connect never finished")
        if (.not. allocated(error)) then
            call cli%getsockopt(SOL_SOCKET, SO_ERROR, pending_error, err)
            call require_ok(error, err, "getsockopt(SO_ERROR)")
        end if
        if (.not. allocated(error)) call check(error, pending_error, 0, "SO_ERROR")
        if (.not. allocated(error)) then
            call srv%accept(conn, err=err)
            call require_ok(error, err, "accept")
        end if
        if (.not. allocated(error)) then
            call cli%setblocking(.true., err)
            call require_ok(error, err, "setblocking(.true.)")
        end if
        if (.not. allocated(error)) then
            call cli%sendall("ping", err=err)
            call require_ok(error, err, "sendall")
        end if
        if (.not. allocated(error)) then
            call conn%recv(data, 100, err=err)
            call require_ok(error, err, "recv")
        end if
        if (.not. allocated(error)) call check(error, data, "ping", "data")
        call sel%close()
        call close_all(srv, cli, conn)
    end subroutine test_nonblocking_connect

    subroutine test_connect_with_timeout(error)
        !! `connect` on a socket with a timeout waits for the connection.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: srv
        type(socket_type) :: cli
        type(socket_type) :: conn
        type(socket_error_type) :: err
        character(len=:), allocatable :: data
        integer :: port

        call listener(error, srv, port)
        if (allocated(error)) then
            call srv%close()
            return
        end if
        call socket(cli, AF_INET, SOCK_STREAM, err=err)
        call require_ok(error, err, "socket")
        if (.not. allocated(error)) then
            call cli%settimeout(5.0_dp, err)
            call require_ok(error, err, "settimeout")
        end if
        if (.not. allocated(error)) then
            call cli%connect("127.0.0.1", port, err)
            call require_ok(error, err, "connect")
        end if
        if (.not. allocated(error)) then
            call srv%accept(conn, err=err)
            call require_ok(error, err, "accept")
        end if
        if (.not. allocated(error)) then
            call cli%sendall("x", err=err)
            call require_ok(error, err, "sendall")
        end if
        if (.not. allocated(error)) then
            call conn%recv(data, 10, err=err)
            call require_ok(error, err, "recv")
        end if
        if (.not. allocated(error)) call check(error, data, "x", "data")
        call close_all(srv, cli, conn)
    end subroutine test_connect_with_timeout

    subroutine test_connect_ex_refused_timeout(error)
        !! A refused connection is reported as `SF_ECONNREFUSED`, not as a
        !! timeout, on a socket with a timeout. (Windows retries a refused
        !! loopback connection for about 2 s, hence the long timeout.)
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: srv
        type(socket_type) :: cli
        type(socket_error_type) :: err
        integer :: port
        integer :: code

        call listener(error, srv, port)
        call srv%close() ! nothing listens on `port` any more
        if (allocated(error)) return
        call socket(cli, AF_INET, SOCK_STREAM, err=err)
        call require_ok(error, err, "socket")
        if (.not. allocated(error)) then
            call cli%settimeout(20.0_dp, err)
            call require_ok(error, err, "settimeout")
        end if
        if (.not. allocated(error)) then
            code = cli%connect_ex("127.0.0.1", port)
            call check(error, code, SF_ECONNREFUSED, "connect_ex: "//socket_error_name(code))
        end if
        call cli%close()
    end subroutine test_connect_ex_refused_timeout

    subroutine test_sendall_timeout(error)
        !! `sendall` to a peer that never reads times out: the timeout
        !! limits the whole call.
        !!
        !! Windows takes a single `send` of any size while its send buffer is
        !! not yet full (F26), so one call may succeed: `sendall` is repeated
        !! until it times out, a bounded number of times.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        integer, parameter :: MAX_CALLS = 8

        type(socket_type) :: srv
        type(socket_type) :: cli
        type(socket_type) :: conn
        type(socket_error_type) :: err
        character(len=:), allocatable :: payload
        real(dp) :: start
        real(dp) :: elapsed
        integer :: calls

        call tcp_pair(error, srv, cli, conn)
        if (allocated(error)) then
            call close_all(srv, cli, conn)
            return
        end if
        call cli%settimeout(0.5_dp, err)
        call require_ok(error, err, "settimeout")
        if (.not. allocated(error)) then
            ! allocate, then blank-fill: `repeat` would build a 64 MiB stack
            ! temporary with ifx (Windows stacks are 1 MiB)
            allocate (character(len=64*1024*1024) :: payload)
            payload(:) = ""
            elapsed = 0.0_dp
            do calls = 1, MAX_CALLS
                start = now()
                call cli%sendall(payload, err=err)
                elapsed = now() - start
                if (.not. err%ok()) exit
            end do
            call check(error, err%is_timeout(), "sendall did not time out: "//error_text(err))
        end if
        if (.not. allocated(error)) call check(error, elapsed >= 0.4_dp, "sendall returned too early")
        if (.not. allocated(error)) call check(error, elapsed < 10.0_dp, "sendall returned too late")
        call close_all(srv, cli, conn)
    end subroutine test_sendall_timeout

    subroutine test_default_timeout(error)
        !! `setdefaulttimeout` applies to new sockets from `socket` and
        !! `accept`. The default is always reset to `SF_BLOCKING`.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: srv
        type(socket_type) :: cli
        type(socket_type) :: conn
        type(socket_error_type) :: err
        real(dp) :: new_timeout
        real(dp) :: accepted_timeout
        integer :: port

        call check(error, getdefaulttimeout() == SF_BLOCKING, "initial default timeout")
        if (allocated(error)) return

        new_timeout = 0.0_dp
        accepted_timeout = 0.0_dp
        call setdefaulttimeout(1.5_dp)
        call listener(error, srv, port)
        if (.not. allocated(error)) then
            new_timeout = srv%gettimeout()
            call create_connection(cli, "127.0.0.1", port, err=err)
            call require_ok(error, err, "create_connection")
        end if
        if (.not. allocated(error)) then
            call srv%accept(conn, err=err)
            call require_ok(error, err, "accept")
        end if
        if (.not. allocated(error)) accepted_timeout = conn%gettimeout()
        call setdefaulttimeout(SF_BLOCKING)
        call close_all(srv, cli, conn)
        if (allocated(error)) return

        call check(error, new_timeout == 1.5_dp, "socket did not get the default timeout")
        if (allocated(error)) return
        call check(error, accepted_timeout == 1.5_dp, "accept did not give the default timeout")
        if (allocated(error)) return
        call setdefaulttimeout(-7.0_dp)
        call check(error, getdefaulttimeout() == SF_BLOCKING, "a negative default means blocking")
        call setdefaulttimeout(SF_BLOCKING)
    end subroutine test_default_timeout

    subroutine test_accepted_socket_blocking(error)
        !! A socket accepted from a listener with a timeout is blocking (the
        !! default timeout), as in Python.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: srv
        type(socket_type) :: cli
        type(socket_type) :: conn
        type(socket_error_type) :: err
        character(len=:), allocatable :: data
        integer :: port

        call listener(error, srv, port)
        if (allocated(error)) then
            call srv%close()
            return
        end if
        call srv%settimeout(2.0_dp, err)
        call require_ok(error, err, "settimeout")
        if (.not. allocated(error)) then
            call create_connection(cli, "127.0.0.1", port, err=err)
            call require_ok(error, err, "create_connection")
        end if
        if (.not. allocated(error)) then
            call srv%accept(conn, err=err)
            call require_ok(error, err, "accept")
        end if
        if (.not. allocated(error)) call check(error, conn%gettimeout() == SF_BLOCKING, "accepted timeout")
        if (.not. allocated(error)) then
            ! with data waiting, a blocking recv returns it (no would-block)
            call cli%sendall("abc", err=err)
            call require_ok(error, err, "sendall")
        end if
        if (.not. allocated(error)) then
            call conn%recv(data, 3, err=err)
            call require_ok(error, err, "recv")
        end if
        call close_all(srv, cli, conn)
    end subroutine test_accepted_socket_blocking

    subroutine test_create_connection_timeout(error)
        !! `create_connection` with a timeout gives the socket that timeout.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: srv
        type(socket_type) :: cli
        type(socket_error_type) :: err
        integer :: port

        call listener(error, srv, port)
        if (allocated(error)) then
            call srv%close()
            return
        end if
        call create_connection(cli, "127.0.0.1", port, 2.5_dp, err=err)
        call require_ok(error, err, "create_connection")
        if (.not. allocated(error)) call check(error, cli%gettimeout() == 2.5_dp, "timeout not set")
        call cli%close()
        call srv%close()
    end subroutine test_create_connection_timeout

end module test_timeouts
