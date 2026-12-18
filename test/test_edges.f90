module test_edges
    !! Edge cases across the API: argument checks, error paths that the
    !! other suites do not reach, and the less used overloads (`int8` data,
    !! empty buffers, a source address for `create_connection`). Everything
    !! runs over loopback; parts that need IPv6 or Unix sockets are left out
    !! where those are not available.

    use testdrive, only: new_unittest, unittest_type, error_type, check
    use socket_fortran
    use test_util, only: error_text, ipv6_loopback_available

    implicit none

    private

    public :: collect_edges

contains

    subroutine collect_edges(testsuite)
        !! Register the edge-case tests with test-drive.
        type(unittest_type), allocatable, intent(out) :: testsuite(:) !! the tests in this suite

        testsuite = [ &
                    new_unittest("create_connection_source", test_create_connection_source), &
                    new_unittest("helper_arguments", test_helper_arguments), &
                    new_unittest("tcp_bytes_and_empty", test_tcp_bytes_and_empty), &
                    new_unittest("udp_bytes_and_empty", test_udp_bytes_and_empty), &
                    new_unittest("interface_arguments", test_interface_arguments), &
                    new_unittest("resolver_arguments", test_resolver_arguments), &
                    new_unittest("address_arguments", test_address_arguments), &
                    new_unittest("stream_and_selector", test_stream_and_selector) &
                    ]
    end subroutine collect_edges

    subroutine expect_code(error, err, code, what)
        !! Fail the test unless `err` holds the error `code`.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        type(socket_error_type), intent(in) :: err !! status of the call
        integer, intent(in) :: code !! the expected `SF_*` code
        character(len=*), intent(in) :: what !! the call, for the failure message

        call check(error, err%code, code, what//": "//error_text(err))
    end subroutine expect_code

    subroutine expect_failure(error, err, what)
        !! Fail the test unless `err` holds an error (any code: the OS chooses it).
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        type(socket_error_type), intent(in) :: err !! status of the call
        character(len=*), intent(in) :: what !! the call, for the failure message

        call check(error, .not. err%ok(), what//" should fail")
    end subroutine expect_failure

    subroutine require_ok(error, err, what)
        !! Fail the test if `err` holds an error.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        type(socket_error_type), intent(in) :: err !! status of the call
        character(len=*), intent(in) :: what !! the call, for the failure message

        call check(error, err%ok(), what//": "//error_text(err))
    end subroutine require_ok

    subroutine tcp_pair(error, first, second)
        !! Two connected TCP sockets over IPv4 loopback, each with a 5 s timeout.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        type(socket_type), intent(out) :: first !! one end
        type(socket_type), intent(out) :: second !! the other end

        type(socket_error_type) :: err

        call socketpair(first, second, AF_INET, err=err)
        if (err%ok()) call first%settimeout(5.0_dp, err)
        if (err%ok()) call second%settimeout(5.0_dp, err)
        call require_ok(error, err, "socketpair")
    end subroutine tcp_pair

    subroutine test_create_connection_source(error)
        !! `create_connection` binds to a source address first when asked,
        !! and reports a source address it cannot bind and a bad port.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: server
        type(socket_type) :: client
        type(sockaddr_type) :: addr
        type(socket_error_type) :: err
        integer :: port

        call create_server(server, "127.0.0.1", 0, err=err)
        if (err%ok()) call server%getsockname(addr, err)
        call require_ok(error, err, "create_server")
        if (allocated(error)) return
        port = addr%port()

        call create_connection(client, "127.0.0.1", port, timeout=5.0_dp, source_host="127.0.0.1", &
                               source_port=0, err=err)
        if (err%ok()) call client%getsockname(addr, err)
        call require_ok(error, err, "create_connection with source_host")
        if (allocated(error)) return
        call check(error, addr%host(), "127.0.0.1")
        if (allocated(error)) return
        call client%close()

        call create_connection(client, "127.0.0.1", port, timeout=5.0_dp, source_port=0, err=err)
        call require_ok(error, err, "create_connection with source_port")
        if (allocated(error)) return
        call client%close()

        ! 192.0.2.1 (TEST-NET-1) is not an address of this machine
        call create_connection(client, "127.0.0.1", port, timeout=5.0_dp, source_host="192.0.2.1", err=err)
        call expect_failure(error, err, "create_connection from 192.0.2.1")
        if (allocated(error)) return
        call check(error, .not. client%is_open(), "the socket is closed after a failure")
        if (allocated(error)) return

        call create_connection(client, "127.0.0.1", -1, err=err)
        call expect_code(error, err, SF_EINVAL, "create_connection to port -1")
        call server%close()
    end subroutine test_create_connection_source

    subroutine test_helper_arguments(error)
        !! Argument checks of `create_server`, `remove_socket_file` and
        !! `socketpair`, and `socket_init`/`socket_cleanup`.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: server
        type(socket_type) :: first
        type(socket_type) :: second
        type(socket_error_type) :: err

        call create_server(server, "127.0.0.1", 0, family=AF_INET, dualstack_ipv6=.true., err=err)
        call expect_code(error, err, SF_EINVAL, "create_server: dual-stack AF_INET")
        if (allocated(error)) return

        call remove_socket_file("", err)
        call expect_code(error, err, SF_EINVAL, "remove_socket_file('')")
        if (allocated(error)) return

        call socketpair(first, second, AF_INET, proto=999, err=err)
        call expect_failure(error, err, "socketpair(AF_INET, proto=999)")
        if (allocated(error)) return
        if (.not. SF_IS_WINDOWS) then
            call socketpair(first, second, AF_UNIX, proto=999, err=err)
            call expect_failure(error, err, "socketpair(AF_UNIX, proto=999)")
            if (allocated(error)) return
        end if

        ! initialization is counted (WSAStartup/WSACleanup on Windows): a
        ! balanced pair leaves the library working
        call socket_init(err)
        if (err%ok()) call socket_cleanup(err)
        call require_ok(error, err, "socket_init and socket_cleanup")
        if (allocated(error)) return
        call socket(first, AF_INET, SOCK_STREAM, err=err)
        call require_ok(error, err, "socket after socket_cleanup")
        call first%close()
    end subroutine test_helper_arguments

    subroutine test_tcp_bytes_and_empty(error)
        !! The `int8` forms of `send` and `recv`, empty sends and receive
        !! buffers, and the checks of `recv`, `shutdown` and `getsockopt`.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: a
        type(socket_type) :: b
        type(socket_error_type) :: err
        integer(int8), allocatable :: bytes(:)
        integer(int8) :: no_bytes(0)
        character(len=:), allocatable :: text
        character(len=0) :: no_text
        integer :: n

        call tcp_pair(error, a, b)
        if (allocated(error)) return

        call a%send([1_int8, 2_int8, 3_int8], n, err=err)
        call require_ok(error, err, "send int8")
        if (allocated(error)) return
        call check(error, n, 3)
        if (allocated(error)) return
        call b%recv(bytes, 10, err=err)
        call require_ok(error, err, "recv int8")
        if (allocated(error)) return
        call check(error, size(bytes) == 3, "three bytes received")
        if (allocated(error)) return
        call check(error, all(bytes == [1_int8, 2_int8, 3_int8]), "the bytes sent")
        if (allocated(error)) return

        call a%send("", n, err=err)
        call require_ok(error, err, "send ''")
        if (allocated(error)) return
        call check(error, n, 0)
        if (allocated(error)) return
        call a%send(no_bytes, n, err=err)
        call require_ok(error, err, "send of no bytes")
        if (allocated(error)) return
        call check(error, n, 0)
        if (allocated(error)) return

        ! with data waiting, an empty receive buffer returns at once and takes nothing
        call a%sendall("x", err=err)
        call require_ok(error, err, "sendall")
        if (allocated(error)) return
        call b%recv(text, 1, flags=MSG_PEEK, err=err)
        call require_ok(error, err, "recv MSG_PEEK")
        if (allocated(error)) return
        call b%recv_into(no_text, n, err=err)
        call require_ok(error, err, "recv_into an empty character buffer")
        if (allocated(error)) return
        call check(error, n, 0)
        if (allocated(error)) return
        call b%recv_into(no_bytes, n, err=err)
        call require_ok(error, err, "recv_into an empty int8 buffer")
        if (allocated(error)) return
        call check(error, n, 0)
        if (allocated(error)) return
        call b%recv(text, 10, err=err)
        call require_ok(error, err, "recv")
        if (allocated(error)) return
        call check(error, text, "x")
        if (allocated(error)) return

        call b%recv(text, -1, err=err)
        call expect_code(error, err, SF_EINVAL, "recv(bufsize=-1)")
        if (allocated(error)) return
        call b%recv(bytes, -1, err=err)
        call expect_code(error, err, SF_EINVAL, "recv int8 (bufsize=-1)")
        if (allocated(error)) return
        call check(error, size(bytes), 0)
        if (allocated(error)) return
        call a%shutdown(42, err)
        call expect_code(error, err, SF_EINVAL, "shutdown(42)")
        if (allocated(error)) return
        call a%getsockopt(SOL_SOCKET, SO_TYPE, bytes, 0, err)
        call expect_code(error, err, SF_EINVAL, "getsockopt bytes (buflen=0)")
        if (allocated(error)) return
        call a%getsockopt(SOL_SOCKET, SO_TYPE, bytes, 2000, err)
        call expect_code(error, err, SF_EINVAL, "getsockopt bytes (buflen=2000)")
        call a%close()
        call b%close()
    end subroutine test_tcp_bytes_and_empty

    subroutine test_udp_bytes_and_empty(error)
        !! The `int8` forms of `sendto` (to a host) and `recvfrom`, an empty
        !! datagram, and the `bufsize` checks of `recvfrom`.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: sender
        type(socket_type) :: receiver
        type(sockaddr_type) :: to
        type(sockaddr_type) :: from
        type(socket_error_type) :: err
        integer(int8), allocatable :: bytes(:)
        integer(int8) :: no_bytes(0)
        character(len=:), allocatable :: text
        integer :: n

        call socket(sender, AF_INET, SOCK_DGRAM, err=err)
        if (err%ok()) call socket(receiver, AF_INET, SOCK_DGRAM, err=err)
        if (err%ok()) call receiver%bind("127.0.0.1", 0, err)
        if (err%ok()) call receiver%settimeout(5.0_dp, err)
        if (err%ok()) call receiver%getsockname(to, err)
        call require_ok(error, err, "UDP sockets")
        if (allocated(error)) return

        call sender%sendto([7_int8, 8_int8], "127.0.0.1", to%port(), nsent=n, err=err)
        call require_ok(error, err, "sendto int8 to a host")
        if (allocated(error)) return
        call check(error, n, 2)
        if (allocated(error)) return
        call receiver%recvfrom(bytes, 100, from, err=err)
        call require_ok(error, err, "recvfrom int8")
        if (allocated(error)) return
        call check(error, size(bytes) == 2, "two bytes received")
        if (allocated(error)) return
        call check(error, all(bytes == [7_int8, 8_int8]), "the bytes sent")
        if (allocated(error)) return
        call check(error, from%host(), "127.0.0.1")
        if (allocated(error)) return

        call sender%sendto("", to, nsent=n, err=err)
        call require_ok(error, err, "sendto of an empty datagram")
        if (allocated(error)) return
        call check(error, n, 0)
        if (allocated(error)) return
        call receiver%recvfrom(text, 100, from, err=err)
        call require_ok(error, err, "recvfrom of an empty datagram")
        if (allocated(error)) return
        call check(error, len(text), 0)
        if (allocated(error)) return
        call sender%sendto(no_bytes, to, nsent=n, err=err)
        call require_ok(error, err, "sendto of an empty int8 datagram")
        if (allocated(error)) return
        call receiver%recvfrom(bytes, 100, from, err=err)
        call require_ok(error, err, "recvfrom of an empty int8 datagram")
        if (allocated(error)) return
        call check(error, size(bytes), 0)
        if (allocated(error)) return

        call receiver%recvfrom(text, -1, from, err=err)
        call expect_code(error, err, SF_EINVAL, "recvfrom(bufsize=-1)")
        if (allocated(error)) return
        call receiver%recvfrom(bytes, -1, from, err=err)
        call expect_code(error, err, SF_EINVAL, "recvfrom int8 (bufsize=-1)")
        call sender%close()
        call receiver%close()
    end subroutine test_udp_bytes_and_empty

    subroutine test_interface_arguments(error)
        !! Interface lookups and multicast requests with bad arguments.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: s
        type(socket_error_type) :: err
        integer(int8), allocatable :: mreq(:)
        character(len=:), allocatable :: name

        name = if_indextoname(huge(1), err)
        call expect_failure(error, err, "if_indextoname(huge(1))")
        if (allocated(error)) return
        call check(error, name, "")
        if (allocated(error)) return

        call make_ip_mreq(mreq, "239.255.0.1", iface="not-an-address", err=err)
        call expect_code(error, err, SF_EINVAL, "make_ip_mreq with a bad interface")
        if (allocated(error)) return
        call make_ipv6_mreq(mreq, "ff02::1", iface=-1, err=err)
        call expect_code(error, err, SF_EINVAL, "make_ipv6_mreq(iface=-1)")
        if (allocated(error)) return
        call make_ipv6_mreq(mreq, "not-an-address", err=err)
        call expect_code(error, err, SF_EINVAL, "make_ipv6_mreq with a bad group")
        if (allocated(error)) return

        if (ipv6_loopback_available()) then
            call socket(s, AF_INET6, SOCK_DGRAM, err=err)
            call require_ok(error, err, "IPv6 UDP socket")
            if (allocated(error)) return
            call s%set_multicast_interface("99999999999", err)
            call expect_code(error, err, SF_EINVAL, "set_multicast_interface with a too large index")
            if (allocated(error)) return
            call s%close()
        end if

        call socket(s, AF_UNIX, SOCK_STREAM, err=err)
        if (err%ok()) then
            call s%set_multicast_interface("", err)
            call expect_code(error, err, SF_EINVAL, "set_multicast_interface on a Unix socket")
            call s%close()
        end if
    end subroutine test_interface_arguments

    subroutine test_resolver_arguments(error)
        !! Ports out of range with a host name, and `<broadcast>` on IPv6.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: s
        type(addrinfo_type), allocatable :: results(:)
        type(socket_error_type) :: err

        call getaddrinfo(results, "localhost", -1, err=err)
        call expect_code(error, err, SF_EINVAL, "getaddrinfo(port=-1)")
        if (allocated(error)) return
        call check(error, size(results), 0)
        if (allocated(error)) return

        call socket(s, AF_INET, SOCK_DGRAM, err=err)
        call require_ok(error, err, "UDP socket")
        if (allocated(error)) return
        call s%bind("localhost", -1, err)
        call expect_code(error, err, SF_EINVAL, "bind('localhost', -1)")
        if (allocated(error)) return
        call s%bind("localhost", 70000, err)
        call expect_code(error, err, SF_EINVAL, "bind('localhost', 70000)")
        if (allocated(error)) return
        call s%close()

        if (ipv6_loopback_available()) then
            call socket(s, AF_INET6, SOCK_DGRAM, err=err)
            call require_ok(error, err, "IPv6 UDP socket")
            if (allocated(error)) return
            call s%sendto("x", "<broadcast>", 9, err=err)
            call expect_code(error, err, SF_EAFNOSUPPORT, "sendto '<broadcast>' on IPv6")
            call s%close()
        end if
    end subroutine test_resolver_arguments

    subroutine test_address_arguments(error)
        !! Address checks: IPv6 scope id and flow information ranges,
        !! malformed numeric addresses, NUL in a Unix path, `inet_pton` of
        !! another family; the text of unnamed Unix addresses and unknown
        !! error codes.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(sockaddr_type) :: addr
        type(socket_type) :: first
        type(socket_type) :: second
        type(socket_error_type) :: err
        integer(int8), allocatable :: packed(:)

        call make_sockaddr(addr, "::1", 0, scope_id=-1_int64, err=err)
        call expect_code(error, err, SF_EINVAL, "scope_id -1")
        if (allocated(error)) return
        call make_sockaddr(addr, "::1", 0, scope_id=4294967296_int64, err=err)
        call expect_code(error, err, SF_EINVAL, "scope_id 2**32")
        if (allocated(error)) return
        call make_sockaddr(addr, "::1", 0, flowinfo=-1, err=err)
        call expect_code(error, err, SF_EINVAL, "flowinfo -1")
        if (allocated(error)) return
        call make_sockaddr(addr, "::1", 0, flowinfo=1048576, err=err)
        call expect_code(error, err, SF_EINVAL, "flowinfo 2**20")
        if (allocated(error)) return
        call make_sockaddr(addr, "gg::1", 0, err=err)
        call expect_code(error, err, SF_EINVAL, "'gg::1'")
        if (allocated(error)) return
        call make_sockaddr(addr, "fe80::1%", 0, err=err)
        call expect_code(error, err, SF_EINVAL, "'fe80::1%' (empty scope)")
        if (allocated(error)) return
        call make_unix_sockaddr(addr, "a"//achar(0)//"b", err)
        call expect_code(error, err, SF_EINVAL, "Unix path with NUL")
        if (allocated(error)) return
        call inet_pton(AF_UNIX, "1.2.3.4", packed, err)
        call expect_code(error, err, SF_EAFNOSUPPORT, "inet_pton(AF_UNIX)")
        if (allocated(error)) return
        call check(error, size(packed), 0)
        if (allocated(error)) return

        call make_sockaddr(addr, "127.0.0.1", 80, err=err)
        call require_ok(error, err, "make_sockaddr")
        if (allocated(error)) return
        call check(error, addr%flowinfo(), 0)
        if (allocated(error)) return

        if (.not. SF_IS_WINDOWS) then
            call socketpair(first, second, AF_UNIX, err=err)
            if (err%ok()) call first%getsockname(addr, err)
            call require_ok(error, err, "Unix socketpair")
            if (allocated(error)) return
            call check(error, addr%to_string(), "(unnamed)")
            if (allocated(error)) return
            call first%close()
            call second%close()
        end if

        call check(error, socket_error_text(-1), "Unknown error")
        if (allocated(error)) return
        call check(error, socket_error_text(SF_LAST_CODE + 1), "Unknown error")
    end subroutine test_address_arguments

    subroutine test_stream_and_selector(error)
        !! `read_available` refuses a negative `max_bytes`; a selector
        !! without sockets has no keys, and `select` without a timeout
        !! returns once a socket is ready.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: a
        type(socket_type) :: b
        type(socket_stream_type) :: stream
        type(selector_type) :: sel
        type(selector_key_type), allocatable :: ready(:)
        type(socket_error_type) :: err
        character(len=:), allocatable :: text

        call check(error, size(sel%get_keys()), 0)
        if (allocated(error)) return

        call tcp_pair(error, a, b)
        if (allocated(error)) return
        call sel%register(b, EVENT_READ, err=err)
        if (err%ok()) call a%sendall("ready", err=err)
        if (err%ok()) call sel%select(ready, err=err)
        call require_ok(error, err, "select without a timeout")
        if (allocated(error)) return
        call check(error, size(ready), 1)
        if (allocated(error)) return
        call sel%close()

        call socket_stream(stream, b, err=err)
        call require_ok(error, err, "socket_stream")
        if (allocated(error)) return
        call stream%read_available(text, max_bytes=-1, err=err)
        call expect_code(error, err, SF_EINVAL, "read_available(max_bytes=-1)")
        call stream%close()
        call a%close()
    end subroutine test_stream_and_selector

end module test_edges
