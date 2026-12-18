module test_tcp
    !! TCP tests over loopback in one process, with blocking sockets: a
    !! client's `connect` completes from the listen queue before `accept`.

    use testdrive, only: new_unittest, unittest_type, error_type, check, skip_test
    use socket_fortran
    use sf_kinds, only: int8, int64
    use test_util, only: error_text, ipv6_loopback_available, contains_text

    implicit none

    private

    public :: collect_tcp

contains

    subroutine collect_tcp(testsuite)
        !! Register the TCP tests with test-drive.
        type(unittest_type), allocatable, intent(out) :: testsuite(:) !! the tests in this suite

        testsuite = [ &
                    new_unittest("connect_accept_addresses", test_connect_accept_addresses), &
                    new_unittest("echo_text", test_echo_text), &
                    new_unittest("bytes_roundtrip", test_bytes_roundtrip), &
                    new_unittest("peek_and_recv_into", test_peek_and_recv_into), &
                    new_unittest("half_close_and_eof", test_half_close_and_eof), &
                    new_unittest("connect_refused", test_connect_refused), &
                    new_unittest("address_in_use", test_address_in_use), &
                    new_unittest("closed_socket", test_closed_socket), &
                    new_unittest("not_inheritable", test_not_inheritable), &
                    new_unittest("socket_options", test_socket_options), &
                    new_unittest("no_sigpipe", test_no_sigpipe), &
                    new_unittest("ipv6_echo", test_ipv6_echo) &
                    ]
    end subroutine collect_tcp

    subroutine require_ok(error, err, what)
        !! Fail the test if `err` holds an error.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        type(socket_error_type), intent(in) :: err !! status of the last call
        character(len=*), intent(in) :: what !! the call, for the failure message

        call check(error, err%ok(), what//": "//error_text(err))
    end subroutine require_ok

    subroutine connected_pair(error, family, host, srv, cli, conn)
        !! Create a listening socket on `host` (port chosen by the OS), a
        !! client connected to it, and the accepted server-side socket.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        integer, intent(in) :: family !! `AF_INET` or `AF_INET6`
        character(len=*), intent(in) :: host !! loopback address to listen on
        type(socket_type), intent(out) :: srv !! the listening socket
        type(socket_type), intent(out) :: cli !! the client socket
        type(socket_type), intent(out) :: conn !! the accepted socket

        type(sockaddr_type) :: addr
        type(socket_error_type) :: err

        call socket(srv, family, SOCK_STREAM, err=err)
        call require_ok(error, err, "socket")
        if (allocated(error)) return
        call srv%bind(host, 0, err)
        call require_ok(error, err, "bind")
        if (allocated(error)) return
        call srv%listen(err=err)
        call require_ok(error, err, "listen")
        if (allocated(error)) return
        call srv%getsockname(addr, err)
        call require_ok(error, err, "getsockname")
        if (allocated(error)) return
        call socket(cli, family, SOCK_STREAM, err=err)
        call require_ok(error, err, "client socket")
        if (allocated(error)) return
        call cli%connect(addr, err)
        call require_ok(error, err, "connect")
        if (allocated(error)) return
        call srv%accept(conn, err=err)
        call require_ok(error, err, "accept")
    end subroutine connected_pair

    subroutine recv_exactly(error, sock, n, data)
        !! Receive exactly `n` bytes (a stream may deliver them in pieces).
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        type(socket_type), intent(inout) :: sock !! the socket to read from
        integer, intent(in) :: n !! number of bytes to receive
        character(len=:), allocatable, intent(out) :: data !! the received bytes

        character(len=:), allocatable :: piece
        type(socket_error_type) :: err

        data = ""
        do while (len(data) < n)
            call sock%recv(piece, n - len(data), err=err)
            call require_ok(error, err, "recv")
            if (allocated(error)) return
            if (len(piece) == 0) then
                call check(error, .false., "unexpected end of stream")
                return
            end if
            data = data//piece
        end do
    end subroutine recv_exactly

    subroutine close_all(a, b, c)
        !! Close three sockets.
        type(socket_type), intent(inout) :: a !! first socket
        type(socket_type), intent(inout) :: b !! second socket
        type(socket_type), intent(inout) :: c !! third socket

        call a%close()
        call b%close()
        call c%close()
    end subroutine close_all

    subroutine test_connect_accept_addresses(error)
        !! Each end sees the other's address.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: srv
        type(socket_type) :: cli
        type(socket_type) :: conn
        type(sockaddr_type) :: srv_addr
        type(sockaddr_type) :: cli_addr
        type(sockaddr_type) :: peer
        type(socket_error_type) :: err

        call socket(srv, AF_INET, SOCK_STREAM)
        call srv%bind("127.0.0.1", 0)
        call srv%listen()
        call srv%getsockname(srv_addr)
        call check(error, srv_addr%port() > 0, "the OS chose a port")
        if (allocated(error)) return
        call socket(cli, AF_INET, SOCK_STREAM)
        call cli%connect("127.0.0.1", srv_addr%port(), err)
        call require_ok(error, err, "connect by host and port")
        if (allocated(error)) return
        call srv%accept(conn, peer)
        call cli%getsockname(cli_addr)
        call check(error, peer == cli_addr, "accept's peer "//peer%to_string()//" vs client "//cli_addr%to_string())
        if (allocated(error)) return
        call conn%getpeername(peer)
        call check(error, peer == cli_addr, "getpeername on the server side")
        if (allocated(error)) return
        call cli%getpeername(peer)
        call check(error, peer == srv_addr, "getpeername on the client side")
        if (allocated(error)) return
        call check(error, conn%family, AF_INET, "accepted socket's family")
        if (allocated(error)) return
        call check(error, conn%socktype, SOCK_STREAM, "accepted socket's type")
        call close_all(srv, cli, conn)
    end subroutine test_connect_accept_addresses

    subroutine test_echo_text(error)
        !! Text sent with `sendall` arrives intact in both directions.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: srv
        type(socket_type) :: cli
        type(socket_type) :: conn
        character(len=:), allocatable :: data
        character(len=*), parameter :: message = "hello, world"//char(10)

        call connected_pair(error, AF_INET, "127.0.0.1", srv, cli, conn)
        if (allocated(error)) return
        call cli%sendall(message)
        call recv_exactly(error, conn, len(message), data)
        if (allocated(error)) return
        call check(error, data, message, "server received")
        if (allocated(error)) return
        call conn%sendall(data)
        call recv_exactly(error, cli, len(message), data)
        if (allocated(error)) return
        call check(error, data, message, "client received the echo")
        call close_all(srv, cli, conn)
    end subroutine test_echo_text

    subroutine test_bytes_roundtrip(error)
        !! 16 KiB of binary data (every byte value) arrives intact.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        integer, parameter :: n = 16384
        type(socket_type) :: srv
        type(socket_type) :: cli
        type(socket_type) :: conn
        integer(int8) :: sent(n)
        integer(int8) :: received(n)
        integer :: total
        integer :: nbytes
        integer :: i
        type(socket_error_type) :: err

        do i = 1, n
            sent(i) = int(mod(i * 7, 256) - 128, int8)
        end do
        call connected_pair(error, AF_INET, "127.0.0.1", srv, cli, conn)
        if (allocated(error)) return
        call cli%sendall(sent, err=err)
        call require_ok(error, err, "sendall")
        if (allocated(error)) return
        total = 0
        do while (total < n)
            call conn%recv_into(received(total + 1:), nbytes, err=err)
            call require_ok(error, err, "recv_into")
            if (allocated(error)) return
            if (nbytes == 0) exit
            total = total + nbytes
        end do
        call check(error, total, n, "bytes received")
        if (allocated(error)) return
        call check(error, all(received == sent), "data intact")
        call close_all(srv, cli, conn)
    end subroutine test_bytes_roundtrip

    subroutine test_peek_and_recv_into(error)
        !! `MSG_PEEK` leaves the data queued; `recv_into` fills a buffer prefix.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: srv
        type(socket_type) :: cli
        type(socket_type) :: conn
        character(len=:), allocatable :: data
        character(len=32) :: buf
        integer :: n
        integer :: nsent

        call connected_pair(error, AF_INET, "127.0.0.1", srv, cli, conn)
        if (allocated(error)) return
        call cli%send("peekaboo", nsent)
        call check(error, nsent, 8, "send sent everything")
        if (allocated(error)) return
        call conn%recv(data, 4, flags=MSG_PEEK)
        call check(error, data, "peek", "peeked data")
        if (allocated(error)) return
        call recv_exactly(error, conn, 4, data)
        if (allocated(error)) return
        call check(error, data, "peek", "the peeked bytes are still there")
        if (allocated(error)) return
        call conn%recv_into(buf, n)
        call check(error, buf(1:n), "aboo", "recv_into")
        call close_all(srv, cli, conn)
    end subroutine test_peek_and_recv_into

    subroutine test_half_close_and_eof(error)
        !! After `shutdown(SHUT_WR)` the peer reads end of stream but can
        !! still send back; after `close` the other end reads end of stream.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: srv
        type(socket_type) :: cli
        type(socket_type) :: conn
        character(len=:), allocatable :: data

        call connected_pair(error, AF_INET, "127.0.0.1", srv, cli, conn)
        if (allocated(error)) return
        call cli%sendall("last words")
        call cli%shutdown(SHUT_WR)
        call recv_exactly(error, conn, 10, data)
        if (allocated(error)) return
        call conn%recv(data, 100)
        call check(error, len(data), 0, "end of stream after SHUT_WR")
        if (allocated(error)) return
        call conn%sendall("bye")
        call recv_exactly(error, cli, 3, data)
        if (allocated(error)) return
        call check(error, data, "bye", "the half-closed socket still receives")
        if (allocated(error)) return
        call conn%close()
        call cli%recv(data, 100)
        call check(error, len(data), 0, "end of stream after the peer closed")
        call close_all(srv, cli, conn)
    end subroutine test_half_close_and_eof

    subroutine test_connect_refused(error)
        !! Connecting to a port nobody listens on gives `SF_ECONNREFUSED`.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: probe
        type(socket_type) :: cli
        type(sockaddr_type) :: addr
        type(socket_error_type) :: err

        ! find a free port: bind to port 0, then close
        call socket(probe, AF_INET, SOCK_STREAM)
        call probe%bind("127.0.0.1", 0)
        call probe%getsockname(addr)
        call probe%close()

        call socket(cli, AF_INET, SOCK_STREAM)
        call check(error, cli%connect_ex(addr), SF_ECONNREFUSED, "connect_ex to "//addr%to_string())
        if (allocated(error)) return
        call cli%close()

        call socket(cli, AF_INET, SOCK_STREAM)
        call cli%connect(addr, err)
        call check(error, err%code, SF_ECONNREFUSED, "connect: "//error_text(err))
        if (allocated(error)) return
        call check(error, err%kind, SF_KIND_OS, "kind")
        if (allocated(error)) return
        call check(error, contains_text(error_text(err), "connect to "//addr%to_string()//": Connection refused"), &
                   "message: "//error_text(err))
        call cli%close()
    end subroutine test_connect_refused

    subroutine test_address_in_use(error)
        !! Binding a second socket to a listening address gives `SF_EADDRINUSE`.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: first
        type(socket_type) :: second
        type(sockaddr_type) :: addr
        type(socket_error_type) :: err

        call socket(first, AF_INET, SOCK_STREAM)
        call first%bind("127.0.0.1", 0)
        call first%listen()
        call first%getsockname(addr)
        call socket(second, AF_INET, SOCK_STREAM)
        call second%bind(addr, err)
        call check(error, err%code, SF_EADDRINUSE, "second bind: "//error_text(err))
        call first%close()
        call second%close()
    end subroutine test_address_in_use

    subroutine test_closed_socket(error)
        !! Every operation on a closed socket reports `SF_ECLOSED`.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: s
        type(socket_type) :: conn
        type(sockaddr_type) :: addr
        type(socket_error_type) :: err
        character(len=:), allocatable :: data

        call socket(s, AF_INET, SOCK_STREAM)
        call s%close()
        call s%bind("127.0.0.1", 0, err)
        call check(error, err%code, SF_ECLOSED, "bind")
        if (allocated(error)) return
        call s%listen(err=err)
        call check(error, err%code, SF_ECLOSED, "listen")
        if (allocated(error)) return
        call s%accept(conn, err=err)
        call check(error, err%code, SF_ECLOSED, "accept")
        if (allocated(error)) return
        call s%sendall("x", err=err)
        call check(error, err%code, SF_ECLOSED, "sendall")
        if (allocated(error)) return
        call s%recv(data, 10, err=err)
        call check(error, err%code, SF_ECLOSED, "recv")
        if (allocated(error)) return
        call check(error, len(data), 0, "recv data on error")
        if (allocated(error)) return
        call s%getsockname(addr, err)
        call check(error, err%code, SF_ECLOSED, "getsockname")
        if (allocated(error)) return
        call check(error, s%detach(), -1_int64, "detach of a closed socket")
    end subroutine test_closed_socket

    subroutine test_not_inheritable(error)
        !! New and accepted sockets are not inherited by child processes.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: srv
        type(socket_type) :: cli
        type(socket_type) :: conn

        call connected_pair(error, AF_INET, "127.0.0.1", srv, cli, conn)
        if (allocated(error)) return
        call check(error, .not. srv%get_inheritable(), "socket() result is not inheritable")
        if (allocated(error)) return
        call check(error, .not. conn%get_inheritable(), "accept() result is not inheritable")
        if (allocated(error)) return
        call cli%set_inheritable(.true.)
        call check(error, cli%get_inheritable(), "set_inheritable(.true.)")
        if (allocated(error)) return
        call cli%set_inheritable(.false.)
        call check(error, .not. cli%get_inheritable(), "set_inheritable(.false.)")
        call close_all(srv, cli, conn)
    end subroutine test_not_inheritable

    subroutine test_socket_options(error)
        !! Integer options can be set and read back.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: s
        integer :: value

        call socket(s, AF_INET, SOCK_STREAM)
        call s%getsockopt(SOL_SOCKET, SO_TYPE, value)
        call check(error, value, SOCK_STREAM, "SO_TYPE")
        if (allocated(error)) return
        call s%setsockopt(SOL_SOCKET, SO_REUSEADDR, 1)
        call s%getsockopt(SOL_SOCKET, SO_REUSEADDR, value)
        call check(error, value /= 0, "SO_REUSEADDR is on")
        if (allocated(error)) return
        call s%setsockopt(SOL_SOCKET, SO_REUSEADDR, 0)
        call s%getsockopt(SOL_SOCKET, SO_REUSEADDR, value)
        call check(error, value, 0, "SO_REUSEADDR is off")
        call s%close()
    end subroutine test_socket_options

    subroutine test_no_sigpipe(error)
        !! Writing to a connection the peer has closed reports an error
        !! instead of killing the process with `SIGPIPE`.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: srv
        type(socket_type) :: cli
        type(socket_type) :: conn
        type(socket_error_type) :: err
        integer(int8) :: chunk(65536)
        integer :: attempt

        call connected_pair(error, AF_INET, "127.0.0.1", srv, cli, conn)
        if (allocated(error)) return
        call conn%close()
        chunk = 0
        do attempt = 1, 100
            call cli%sendall(chunk, err=err)
            if (.not. err%ok()) exit
        end do
        call check(error, .not. err%ok(), "sending to a closed peer never failed")
        if (allocated(error)) return
        select case (err%code)
        case (SF_EPIPE, SF_ECONNRESET, SF_ECONNABORTED)
        case default
            call check(error, .false., "unexpected error: "//error_text(err))
        end select
        call close_all(srv, cli, conn)
    end subroutine test_no_sigpipe

    subroutine test_ipv6_echo(error)
        !! Echo over the IPv6 loopback address.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: srv
        type(socket_type) :: cli
        type(socket_type) :: conn
        type(sockaddr_type) :: peer
        character(len=:), allocatable :: data

        if (.not. ipv6_loopback_available()) then
            call skip_test(error, "IPv6 loopback is not available")
            return
        end if
        call connected_pair(error, AF_INET6, "::1", srv, cli, conn)
        if (allocated(error)) return
        call conn%getpeername(peer)
        call check(error, peer%host(), "::1", "peer host")
        if (allocated(error)) return
        call cli%sendall("over IPv6")
        call recv_exactly(error, conn, 9, data)
        if (allocated(error)) return
        call check(error, data, "over IPv6")
        call close_all(srv, cli, conn)
    end subroutine test_ipv6_echo

end module test_tcp
