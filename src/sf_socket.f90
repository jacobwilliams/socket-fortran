module sf_socket
    !! The `socket_type` derived type and its operations (Python's `socket`
    !! object), with Python's blocking, non-blocking and timeout modes.
    !!
    !! Data arguments are either `character(len=*)` or `integer(int8)` arrays;
    !! each operation is a generic with one specific per type. Addresses are
    !! given either as a `sockaddr_type` or as a `host` and `port`; a host
    !! name is resolved with `getaddrinfo` and its first address is used, as
    !! in Python. `AF_UNIX` sockets take a path instead.
    !!
    !! Timeouts work as in CPython: a socket with a timeout is non-blocking
    !! at the OS level. Each operation is tried; if it would block, the
    !! socket is waited on (`poll`, or `select` on Windows) for the time left
    !! and the operation is tried again. Expiry is reported with
    !! `SF_KIND_TIMEOUT` (`err%is_timeout()`).

    use iso_c_binding, only: c_int, c_int64_t, c_ptr, c_loc, c_null_ptr, c_f_pointer
    use sf_kinds, only: dp, int8, int32, int64, real32, real64
    use sf_platform, only: sock_handle_kind, INVALID_HANDLE, AF_UNIX, AF_INET, AF_INET6, SHUT_RD, SHUT_WR, SHUT_RDWR, &
                           SOL_SOCKET, SO_ERROR, SO_LINGER, SF_IS_WINDOWS, SF_UNSUPPORTED, OS_EINTR, OS_EWOULDBLOCK, &
                           OS_EINPROGRESS, IPPROTO_IP, IPPROTO_IPV6, IP_ADD_MEMBERSHIP, IP_DROP_MEMBERSHIP, &
                           IP_MULTICAST_IF, IPV6_JOIN_GROUP, IPV6_LEAVE_GROUP, IPV6_MULTICAST_IF
    use sf_c_api, only: sf_os_init, sf_os_cleanup, sf_os_socket, sf_os_close, sf_os_bind, sf_os_listen, &
                        sf_os_accept, sf_os_connect, sf_os_shutdown, sf_os_getsockname, sf_os_getpeername, &
                        sf_os_send, sf_os_recv, sf_os_sendto, sf_os_recvfrom, sf_os_getsockopt_int, &
                        sf_os_setsockopt_int, sf_os_set_inheritable, sf_os_get_inheritable, &
                        sf_os_set_nonblocking, sf_os_wait, sf_os_monotonic, SF_EVENT_READ, SF_EVENT_WRITE, &
                        sf_os_getsockopt_bytes, sf_os_setsockopt_bytes
    use sf_errors, only: socket_error_type, sf_raise, sf_raise_os, sf_forward, SF_EINVAL, &
                         SF_ECLOSED, SF_ETIMEDOUT, SF_ENOTSUP, SF_KIND_INVALID_ARG, SF_KIND_CLOSED, SF_KIND_TIMEOUT
    use sf_sockaddr, only: sockaddr_type, SOCKADDR_STORAGE_SIZE, make_unix_sockaddr, inet_pton
    use sf_options, only: linger_type, sf_pack_linger, sf_unpack_linger, make_ip_mreq, make_ipv6_mreq, &
                          sf_interface_index
    use sf_resolver, only: sf_resolve_address

    implicit none

    private

    real(dp), parameter, public :: SF_BLOCKING = -1.0_dp !! timeout value meaning "block forever" (Python `None`)
    integer, parameter :: DEFAULT_BACKLOG = 128 !! `listen` backlog when none is given (as in Python)
    real(dp), parameter :: NO_DEADLINE = -1.0_dp !! deadline meaning "wait forever"
    real(dp), parameter :: MAX_WAIT = 1.0e6_dp !! longest single wait in seconds (longer waits loop)

    !> Timeout given to new sockets (`setdefaulttimeout`). A process-wide
    !> setting: set it before starting threads.
    real(dp), save :: default_timeout = SF_BLOCKING

    type, public :: socket_type
        !! An OS socket. Copying a `socket_type` copies the handle, so both
        !! copies refer to the same OS socket: call `close` on only one of
        !! them. `close` is idempotent. There is no finalizer, so a socket
        !! stays open until `close` is called or the program ends.
        integer(sock_handle_kind) :: fd = INVALID_HANDLE !! OS handle (`int` on POSIX, `SOCKET` on Windows)
        integer :: family = 0 !! address family, e.g. `AF_INET6`
        integer :: socktype = 0 !! socket type, e.g. `SOCK_STREAM`
        integer :: proto = 0 !! protocol number, usually 0
        real(dp) :: timeout = SF_BLOCKING !! <0 blocking, 0 non-blocking, >0 timeout in seconds
    contains
        procedure :: close => socket_close !! close the socket (idempotent)
        procedure :: is_open => socket_is_open !! true if the socket is open
        procedure :: fileno => socket_fileno !! the OS handle as a 64-bit integer
        procedure :: detach => socket_detach !! give up ownership of the OS handle
        procedure :: listen => socket_listen !! start accepting connections
        procedure :: accept => socket_accept !! accept a connection
        procedure :: shutdown => socket_shutdown !! shut down reading, writing or both
        procedure :: getsockname => socket_getsockname !! the socket's own address
        procedure :: getpeername => socket_getpeername !! the address of the connected peer
        procedure :: get_inheritable => socket_get_inheritable !! true if child processes inherit the socket
        procedure :: set_inheritable => socket_set_inheritable !! let child processes inherit the socket or not
        procedure :: settimeout => socket_settimeout !! set the timeout: blocking, non-blocking or seconds
        procedure :: gettimeout => socket_gettimeout !! the timeout (`SF_BLOCKING`, 0 or seconds)
        procedure :: setblocking => socket_setblocking !! blocking (no timeout) or non-blocking mode
        procedure :: getblocking => socket_getblocking !! false only in non-blocking mode (timeout 0)
        procedure, private :: bind_addr => socket_bind_addr !! `bind` to a `sockaddr_type`
        procedure, private :: bind_host => socket_bind_host !! `bind` to a host and a port
        procedure, private :: bind_path => socket_bind_path !! `bind` to a Unix socket path
        generic :: bind => bind_addr, bind_host, bind_path !! bind the socket to a local address
        procedure, private :: connect_addr => socket_connect_addr !! `connect` to a `sockaddr_type`
        procedure, private :: connect_host => socket_connect_host !! `connect` to a host and a port
        procedure, private :: connect_path => socket_connect_path !! `connect` to a Unix socket path
        generic :: connect => connect_addr, connect_host, connect_path !! connect to a remote address
        procedure, private :: connect_ex_addr => socket_connect_ex_addr !! `connect_ex` to a `sockaddr_type`
        procedure, private :: connect_ex_host => socket_connect_ex_host !! `connect_ex` to a host and a port
        procedure, private :: connect_ex_path => socket_connect_ex_path !! `connect_ex` to a Unix socket path
        generic :: connect_ex => connect_ex_addr, connect_ex_host, connect_ex_path !! connect, returning the error code
        procedure, private :: send_char => socket_send_char !! `send` of a character string
        procedure, private :: send_bytes => socket_send_bytes !! `send` of a byte array
        generic :: send => send_char, send_bytes !! send data once; may send less than all of it
        procedure, private :: sendall_char => socket_sendall_char !! `sendall` of a character string
        procedure, private :: sendall_bytes => socket_sendall_bytes !! `sendall` of a byte array
        procedure, private :: sendall_int32 => socket_sendall_int32 !! `sendall` of an `int32` array of any rank
        procedure, private :: sendall_int64 => socket_sendall_int64 !! `sendall` of an `int64` array of any rank
        procedure, private :: sendall_real32 => socket_sendall_real32 !! `sendall` of a `real32` array of any rank
        procedure, private :: sendall_real64 => socket_sendall_real64 !! `sendall` of a `real64` array of any rank
        generic :: sendall => sendall_char, sendall_bytes, sendall_int32, sendall_int64, sendall_real32, &
            sendall_real64 !! send all of the data
        procedure, private :: sendto_char_addr => socket_sendto_char_addr !! `sendto` of a string to a `sockaddr_type`
        procedure, private :: sendto_bytes_addr => socket_sendto_bytes_addr !! `sendto` of bytes to a `sockaddr_type`
        procedure, private :: sendto_char_host => socket_sendto_char_host !! `sendto` of a string to a host and port
        procedure, private :: sendto_bytes_host => socket_sendto_bytes_host !! `sendto` of bytes to a host and port
        generic :: sendto => sendto_char_addr, sendto_bytes_addr, sendto_char_host, sendto_bytes_host !! send a datagram
        procedure, private :: recv_char => socket_recv_char !! `recv` into a new string
        procedure, private :: recv_bytes => socket_recv_bytes !! `recv` into a new byte array
        generic :: recv => recv_char, recv_bytes !! receive up to `bufsize` bytes
        procedure, private :: recv_into_char => socket_recv_into_char !! `recv_into` a string buffer
        procedure, private :: recv_into_bytes => socket_recv_into_bytes !! `recv_into` a byte buffer
        generic :: recv_into => recv_into_char, recv_into_bytes !! receive into an existing buffer
        procedure, private :: recvfrom_char => socket_recvfrom_char !! `recvfrom` into a new string
        procedure, private :: recvfrom_bytes => socket_recvfrom_bytes !! `recvfrom` into a new byte array
        generic :: recvfrom => recvfrom_char, recvfrom_bytes !! receive a datagram and its sender
        procedure, private :: recvfrom_into_char => socket_recvfrom_into_char !! `recvfrom_into` a string buffer
        procedure, private :: recvfrom_into_bytes => socket_recvfrom_into_bytes !! `recvfrom_into` a byte buffer
        generic :: recvfrom_into => recvfrom_into_char, recvfrom_into_bytes !! receive a datagram into a buffer
        procedure, private :: getsockopt_int => socket_getsockopt_int !! `getsockopt` of an integer option
        procedure, private :: getsockopt_logical => socket_getsockopt_logical !! `getsockopt` of an on/off option
        procedure, private :: getsockopt_linger => socket_getsockopt_linger !! `getsockopt` of `SO_LINGER`
        procedure, private :: getsockopt_bytes => socket_getsockopt_bytes !! `getsockopt` of raw bytes
        generic :: getsockopt => getsockopt_int, getsockopt_logical, getsockopt_linger, getsockopt_bytes !! read an option
        procedure, private :: setsockopt_int => socket_setsockopt_int !! `setsockopt` of an integer option
        procedure, private :: setsockopt_logical => socket_setsockopt_logical !! `setsockopt` of an on/off option
        procedure, private :: setsockopt_linger => socket_setsockopt_linger !! `setsockopt` of `SO_LINGER`
        procedure, private :: setsockopt_bytes => socket_setsockopt_bytes !! `setsockopt` of raw bytes
        generic :: setsockopt => setsockopt_int, setsockopt_logical, setsockopt_linger, setsockopt_bytes !! set an option
        procedure :: join_group => socket_join_group !! join a multicast group
        procedure :: leave_group => socket_leave_group !! leave a multicast group
        procedure :: set_multicast_interface => socket_set_multicast_interface !! interface for outgoing multicast
    end type socket_type

    public :: socket
    public :: socket_init
    public :: socket_cleanup
    public :: getdefaulttimeout
    public :: setdefaulttimeout

contains

    ! ------------------------------------------------------------------
    ! creation, library setup, closing
    ! ------------------------------------------------------------------

    subroutine socket(sock, family, socktype, proto, err)
        !! Create a new socket (Python `socket.socket(family, type, proto)`).
        !! It gets the default timeout (`setdefaulttimeout`; blocking unless
        !! changed) and is not inherited by child processes.
        !!
        !! `sock` is reset first: if it held an open socket, that socket is
        !! not closed, so close it before reusing the variable.
        type(socket_type), intent(out) :: sock !! the new socket
        integer, intent(in) :: family !! address family: `AF_INET`, `AF_INET6` or `AF_UNIX`
        integer, intent(in) :: socktype !! socket type: `SOCK_STREAM`, `SOCK_DGRAM` or `SOCK_RAW`
        integer, intent(in), optional :: proto !! protocol number (default 0: chosen by the OS)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(c_int) :: rc
        integer :: protocol

        protocol = 0
        if (present(proto)) protocol = proto
        if (protocol < 0) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "socket: protocol number must not be negative")
            return
        end if

        call sf_os_socket(int(family, c_int), int(socktype, c_int), int(protocol, c_int), sock%fd, rc)
        if (rc /= 0) then
            call sf_raise_os(err, rc, "socket")
            return
        end if

        sock%family = family
        sock%socktype = socktype
        sock%proto = protocol
        call apply_default_timeout(sock, "socket", err)
    end subroutine socket

    subroutine apply_default_timeout(sock, context, err)
        !! Give a new socket the default timeout and set its OS blocking mode
        !! to match. Always set explicitly: macOS, FreeBSD and Windows copy
        !! the listening socket's mode to accepted sockets. On failure the
        !! socket is closed.
        type(socket_type), intent(inout) :: sock !! the new socket
        character(len=*), intent(in) :: context !! the operation, for the error message
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(c_int) :: rc
        integer(c_int) :: ignored

        sock%timeout = default_timeout
        call sf_os_set_nonblocking(sock%fd, default_timeout >= 0.0_dp, rc)
        if (rc /= 0) then
            call sf_os_close(sock%fd, ignored)
            sock%fd = INVALID_HANDLE
            call sf_raise_os(err, rc, context)
        end if
    end subroutine apply_default_timeout

    function getdefaulttimeout() result(timeout)
        !! The timeout given to new sockets (Python `socket.getdefaulttimeout()`):
        !! `SF_BLOCKING` (the initial value), 0, or seconds.
        real(dp) :: timeout !! the default timeout

        timeout = default_timeout
    end function getdefaulttimeout

    subroutine setdefaulttimeout(timeout)
        !! Set the timeout given to sockets created from now on, by `socket`,
        !! `accept`, `create_connection` and the others (Python
        !! `socket.setdefaulttimeout()`). A process-wide setting: set it
        !! before starting threads.
        real(dp), intent(in) :: timeout !! `SF_BLOCKING` (any negative value), 0 for non-blocking, or seconds

        if (timeout < 0.0_dp) then
            default_timeout = SF_BLOCKING
        else
            default_timeout = timeout
        end if
    end subroutine setdefaulttimeout

    subroutine socket_init(err)
        !! Initialize the OS socket layer (`WSAStartup` on Windows; nothing on
        !! POSIX). Optional: it happens automatically when the first socket
        !! is created. Not thread-safe: call it before starting threads.
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(c_int) :: rc

        call sf_os_init(rc)
        if (rc /= 0) call sf_raise_os(err, rc, "socket_init")
    end subroutine socket_init

    subroutine socket_cleanup(err)
        !! Release the OS socket layer (`WSACleanup` on Windows; nothing on
        !! POSIX). Optional: call it at the end of a program after closing
        !! every socket.
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(c_int) :: rc

        call sf_os_cleanup(rc)
        if (rc /= 0) call sf_raise_os(err, rc, "socket_cleanup")
    end subroutine socket_cleanup

    subroutine socket_close(me, err)
        !! Close the socket (Python `socket.close()`). Closing a socket that
        !! is already closed does nothing. The handle is released even if the
        !! OS reports an error.
        class(socket_type), intent(inout) :: me !! the socket to close
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(c_int) :: rc

        if (me%fd == INVALID_HANDLE) return
        call sf_os_close(me%fd, rc)
        me%fd = INVALID_HANDLE
        if (rc /= 0) call sf_raise_os(err, rc, "close")
    end subroutine socket_close

    pure function socket_is_open(me) result(is_open)
        !! True if the socket holds an open OS handle.
        class(socket_type), intent(in) :: me !! the socket
        logical :: is_open !! true if the socket is open

        is_open = me%fd /= INVALID_HANDLE
    end function socket_is_open

    pure function socket_fileno(me) result(fd)
        !! The OS handle as a 64-bit integer, or -1 if the socket is closed
        !! (Python `socket.fileno()`).
        class(socket_type), intent(in) :: me !! the socket
        integer(int64) :: fd !! the OS handle

        fd = int(me%fd, int64)
    end function socket_fileno

    function socket_detach(me) result(fd)
        !! Give up ownership of the OS handle without closing it (Python
        !! `socket.detach()`). The socket object is marked closed; the caller
        !! becomes responsible for the returned handle.
        class(socket_type), intent(inout) :: me !! the socket
        integer(int64) :: fd !! the OS handle, or -1 if the socket was closed

        fd = int(me%fd, int64)
        me%fd = INVALID_HANDLE
    end function socket_detach

    subroutine require_open(me, context, ok, err)
        !! Check that the socket is open. If not, report `SF_ECLOSED` and
        !! return `ok = .false.`.
        class(socket_type), intent(in) :: me !! the socket
        character(len=*), intent(in) :: context !! the operation, for the error message
        logical, intent(out) :: ok !! true if the socket is open
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        ok = me%fd /= INVALID_HANDLE
        if (.not. ok) call sf_raise(err, SF_ECLOSED, SF_KIND_CLOSED, context//": socket is closed")
    end subroutine require_open

    subroutine host_address(me, host, port, addr, ok, err)
        !! Build the address for `host`:`port` in the socket's own family,
        !! resolving a host name (see `sf_resolve_address`).
        class(socket_type), intent(in) :: me !! the socket (its family selects IPv4 or IPv6)
        character(len=*), intent(in) :: host !! host name or numeric address, or `""` for any address
        integer, intent(in) :: port !! port number, 0-65535
        type(sockaddr_type), intent(out) :: addr !! the address
        logical, intent(out) :: ok !! true on success
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        type(socket_error_type) :: local

        ok = .false.
        if (me%family /= AF_INET) then
            if (me%family /= AF_INET6) then
                call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, &
                              "a host and port can only be used with AF_INET or AF_INET6 sockets")
                return
            end if
        end if
        call sf_resolve_address(addr, host, port, me%family, local)
        if (.not. local%ok()) then
            call sf_forward(err, local)
            return
        end if
        ok = .true.
    end subroutine host_address

    ! ------------------------------------------------------------------
    ! addresses and connections
    ! ------------------------------------------------------------------

    subroutine socket_bind_addr(me, addr, err)
        !! Bind the socket to a local address (Python `socket.bind(address)`).
        class(socket_type), intent(inout) :: me !! the socket
        type(sockaddr_type), intent(in) :: addr !! the local address
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(c_int) :: rc
        logical :: ok

        call require_open(me, "bind", ok, err)
        if (.not. ok) return
        call sf_os_bind(me%fd, addr%raw, addr%len, rc)
        if (rc /= 0) call sf_raise_os(err, rc, "bind to "//addr%to_string())
    end subroutine socket_bind_addr

    subroutine socket_bind_host(me, host, port, err)
        !! Bind the socket to a host and a port (Python
        !! `socket.bind((host, port))`). `host = ""` means any address and
        !! `"<broadcast>"` the IPv4 broadcast address; a name is resolved.
        !! Port 0 lets the OS choose a free port (see `getsockname`).
        class(socket_type), intent(inout) :: me !! the socket
        character(len=*), intent(in) :: host !! host name or numeric address, or `""` for any address
        integer, intent(in) :: port !! port number, 0-65535
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        type(sockaddr_type) :: addr
        logical :: ok

        call require_open(me, "bind", ok, err)
        if (.not. ok) return
        call host_address(me, host, port, addr, ok, err)
        if (.not. ok) return
        call socket_bind_addr(me, addr, err)
    end subroutine socket_bind_host

    subroutine socket_listen(me, backlog, err)
        !! Start accepting connections (Python `socket.listen(backlog)`).
        class(socket_type), intent(inout) :: me !! the socket
        integer, intent(in), optional :: backlog !! maximum number of pending connections (default 128)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(c_int) :: rc
        integer :: queue
        logical :: ok

        call require_open(me, "listen", ok, err)
        if (.not. ok) return
        queue = DEFAULT_BACKLOG
        if (present(backlog)) queue = max(backlog, 0)
        call sf_os_listen(me%fd, int(queue, c_int), rc)
        if (rc /= 0) call sf_raise_os(err, rc, "listen")
    end subroutine socket_listen

    subroutine socket_accept(me, conn, peer, err)
        !! Accept a connection (Python `socket.accept()`). Waits for a client
        !! according to the listening socket's timeout. As in Python, the new
        !! socket gets the default timeout (`setdefaulttimeout`), not the
        !! listening socket's, and is not inherited by child processes.
        class(socket_type), intent(inout) :: me !! the listening socket
        type(socket_type), intent(out) :: conn !! the new connected socket
        type(sockaddr_type), intent(out), optional :: peer !! the client's address
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        type(sockaddr_type) :: addr
        type(socket_error_type) :: local
        integer(c_int) :: rc
        real(dp) :: deadline
        logical :: ok

        call require_open(me, "accept", ok, err)
        if (.not. ok) return
        deadline = start_deadline(me)
        do
            addr%len = SOCKADDR_STORAGE_SIZE
            call sf_os_accept(me%fd, addr%raw, addr%len, conn%fd, rc)
            if (rc == 0) exit
            if (must_wait(me, rc)) then
                call wait_ready(me, SF_EVENT_READ, deadline, "accept", ok, err)
                if (.not. ok) return
                cycle
            end if
            call sf_raise_os(err, rc, "accept")
            return
        end do
        addr%len = min(addr%len, int(SOCKADDR_STORAGE_SIZE, c_int))
        conn%family = me%family
        conn%socktype = me%socktype
        conn%proto = me%proto
        call apply_default_timeout(conn, "accept", local)
        if (.not. local%ok()) then
            call sf_forward(err, local)
            return
        end if
        if (present(peer)) peer = addr
    end subroutine socket_accept

    subroutine socket_connect_addr(me, addr, err)
        !! Connect to a remote address (Python `socket.connect(address)`).
        !! Waits for the result according to the socket's timeout. A
        !! non-blocking socket (timeout 0) reports `SF_EINPROGRESS` on every
        !! OS: wait for `EVENT_WRITE` with a selector, then read `SO_ERROR`.
        class(socket_type), intent(inout) :: me !! the socket
        type(sockaddr_type), intent(in) :: addr !! the remote address
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(c_int) :: rc
        integer(c_int) :: pending_error
        logical :: ok
        logical :: pending

        call require_open(me, "connect", ok, err)
        if (.not. ok) return
        call sf_os_connect(me%fd, addr%raw, addr%len, rc)
        if (rc == 0) return

        ! the connection is still being made: after a signal, or (non-blocking
        ! socket) EINPROGRESS on POSIX, WSAEWOULDBLOCK on Windows
        pending = rc == OS_EINTR
        if (SF_IS_WINDOWS) then
            if (rc == OS_EWOULDBLOCK) pending = .true.
        else
            if (rc == OS_EINPROGRESS) pending = .true.
        end if
        if (.not. pending) then
            call sf_raise_os(err, rc, "connect to "//addr%to_string())
            return
        end if
        if (me%timeout == 0.0_dp) then
            if (rc /= OS_EINTR) rc = OS_EINPROGRESS ! one portable code for "in progress"
            call sf_raise_os(err, rc, "connect to "//addr%to_string())
            return
        end if

        call wait_ready(me, SF_EVENT_WRITE, start_deadline(me), "connect to "//addr%to_string(), ok, err)
        if (.not. ok) return
        call sf_os_getsockopt_int(me%fd, SOL_SOCKET, SO_ERROR, pending_error, rc)
        if (rc /= 0) then
            call sf_raise_os(err, rc, "connect to "//addr%to_string())
        else if (pending_error /= 0) then
            call sf_raise_os(err, pending_error, "connect to "//addr%to_string())
        end if
    end subroutine socket_connect_addr

    subroutine socket_connect_host(me, host, port, err)
        !! Connect to a host and a port (Python `socket.connect((host, port))`).
        !! A host name is resolved in the socket's family and the first
        !! address is used; `create_connection` tries every address instead.
        class(socket_type), intent(inout) :: me !! the socket
        character(len=*), intent(in) :: host !! host name or numeric address
        integer, intent(in) :: port !! port number, 0-65535
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        type(sockaddr_type) :: addr
        logical :: ok

        call require_open(me, "connect", ok, err)
        if (.not. ok) return
        call host_address(me, host, port, addr, ok, err)
        if (.not. ok) return
        call socket_connect_addr(me, addr, err)
    end subroutine socket_connect_host

    function socket_connect_ex_addr(me, addr) result(code)
        !! Connect like `connect`, but return the portable error code instead
        !! of reporting an error (Python `socket.connect_ex(address)`).
        class(socket_type), intent(inout) :: me !! the socket
        type(sockaddr_type), intent(in) :: addr !! the remote address
        integer :: code !! `SF_OK` on success, otherwise an `SF_E*` code

        type(socket_error_type) :: local

        call socket_connect_addr(me, addr, local)
        code = local%code
    end function socket_connect_ex_addr

    function socket_connect_ex_host(me, host, port) result(code)
        !! Connect like `connect`, but return the portable error code instead
        !! of reporting an error (Python `socket.connect_ex((host, port))`).
        !! A failed name lookup also returns its code (`SF_EAI_*`).
        class(socket_type), intent(inout) :: me !! the socket
        character(len=*), intent(in) :: host !! host name or numeric address
        integer, intent(in) :: port !! port number, 0-65535
        integer :: code !! `SF_OK` on success, otherwise an `SF_E*` code

        type(socket_error_type) :: local

        call socket_connect_host(me, host, port, local)
        code = local%code
    end function socket_connect_ex_host

    subroutine unix_address(me, path, addr, ok, err)
        !! Build the address for a Unix socket path, checking that the
        !! socket is an `AF_UNIX` socket.
        class(socket_type), intent(in) :: me !! the socket
        character(len=*), intent(in) :: path !! the socket path
        type(sockaddr_type), intent(out) :: addr !! the address
        logical, intent(out) :: ok !! true on success
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        type(socket_error_type) :: local

        ok = .false.
        if (me%family /= AF_UNIX) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, &
                          "a path can only be used with AF_UNIX sockets (give a host and a port)")
            return
        end if
        call make_unix_sockaddr(addr, path, local)
        if (.not. local%ok()) then
            call sf_forward(err, local)
            return
        end if
        ok = .true.
    end subroutine unix_address

    subroutine socket_bind_path(me, path, err)
        !! Bind an `AF_UNIX` socket to a path (Python `socket.bind(path)`).
        !! This creates the socket file (except for a Linux abstract name,
        !! starting with `achar(0)`); it must not exist yet. Remove it with
        !! `remove_socket_file` when done.
        class(socket_type), intent(inout) :: me !! the socket
        character(len=*), intent(in) :: path !! the socket path
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        type(sockaddr_type) :: addr
        logical :: ok

        call require_open(me, "bind", ok, err)
        if (.not. ok) return
        call unix_address(me, path, addr, ok, err)
        if (.not. ok) return
        call socket_bind_addr(me, addr, err)
    end subroutine socket_bind_path

    subroutine socket_connect_path(me, path, err)
        !! Connect an `AF_UNIX` socket to a path (Python
        !! `socket.connect(path)`).
        class(socket_type), intent(inout) :: me !! the socket
        character(len=*), intent(in) :: path !! the socket path
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        type(sockaddr_type) :: addr
        logical :: ok

        call require_open(me, "connect", ok, err)
        if (.not. ok) return
        call unix_address(me, path, addr, ok, err)
        if (.not. ok) return
        call socket_connect_addr(me, addr, err)
    end subroutine socket_connect_path

    function socket_connect_ex_path(me, path) result(code)
        !! Connect an `AF_UNIX` socket like `connect`, but return the portable
        !! error code instead of reporting an error (Python
        !! `socket.connect_ex(path)`).
        class(socket_type), intent(inout) :: me !! the socket
        character(len=*), intent(in) :: path !! the socket path
        integer :: code !! `SF_OK` on success, otherwise an `SF_E*` code

        type(socket_error_type) :: local

        call socket_connect_path(me, path, local)
        code = local%code
    end function socket_connect_ex_path

    subroutine socket_shutdown(me, how, err)
        !! Shut down one or both directions of a connection (Python
        !! `socket.shutdown(how)`). After `SHUT_WR` the peer reads end of
        !! stream; the socket must still be closed with `close`.
        class(socket_type), intent(inout) :: me !! the socket
        integer, intent(in) :: how !! `SHUT_RD`, `SHUT_WR` or `SHUT_RDWR`
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(c_int) :: rc
        logical :: ok

        call require_open(me, "shutdown", ok, err)
        if (.not. ok) return
        if (how /= SHUT_RD) then
            if (how /= SHUT_WR) then
                if (how /= SHUT_RDWR) then
                    call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "shutdown: how must be SHUT_RD, SHUT_WR or SHUT_RDWR")
                    return
                end if
            end if
        end if
        call sf_os_shutdown(me%fd, int(how, c_int), rc)
        if (rc /= 0) call sf_raise_os(err, rc, "shutdown")
    end subroutine socket_shutdown

    subroutine socket_getsockname(me, addr, err)
        !! The socket's own address (Python `socket.getsockname()`), e.g. to
        !! find the port the OS chose after binding to port 0.
        class(socket_type), intent(in) :: me !! the socket
        type(sockaddr_type), intent(out) :: addr !! the local address
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(c_int) :: rc
        logical :: ok

        call require_open(me, "getsockname", ok, err)
        if (.not. ok) return
        addr%len = SOCKADDR_STORAGE_SIZE
        call sf_os_getsockname(me%fd, addr%raw, addr%len, rc)
        if (rc /= 0) then
            addr%len = 0
            call sf_raise_os(err, rc, "getsockname")
            return
        end if
        addr%len = min(addr%len, int(SOCKADDR_STORAGE_SIZE, c_int))
    end subroutine socket_getsockname

    subroutine socket_getpeername(me, addr, err)
        !! The address of the connected peer (Python `socket.getpeername()`).
        class(socket_type), intent(in) :: me !! the socket
        type(sockaddr_type), intent(out) :: addr !! the remote address
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(c_int) :: rc
        logical :: ok

        call require_open(me, "getpeername", ok, err)
        if (.not. ok) return
        addr%len = SOCKADDR_STORAGE_SIZE
        call sf_os_getpeername(me%fd, addr%raw, addr%len, rc)
        if (rc /= 0) then
            addr%len = 0
            call sf_raise_os(err, rc, "getpeername")
            return
        end if
        addr%len = min(addr%len, int(SOCKADDR_STORAGE_SIZE, c_int))
    end subroutine socket_getpeername

    function socket_get_inheritable(me, err) result(inheritable)
        !! True if child processes would inherit the socket (Python
        !! `socket.get_inheritable()`). Sockets are created non-inheritable.
        class(socket_type), intent(in) :: me !! the socket
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`
        logical :: inheritable !! true if the socket is inheritable

        integer(c_int) :: rc
        logical :: ok

        inheritable = .false.
        call require_open(me, "get_inheritable", ok, err)
        if (.not. ok) return
        call sf_os_get_inheritable(me%fd, inheritable, rc)
        if (rc /= 0) call sf_raise_os(err, rc, "get_inheritable")
    end function socket_get_inheritable

    subroutine socket_set_inheritable(me, inheritable, err)
        !! Let child processes inherit the socket or not (Python
        !! `socket.set_inheritable()`).
        class(socket_type), intent(inout) :: me !! the socket
        logical, intent(in) :: inheritable !! true to make the socket inheritable
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(c_int) :: rc
        logical :: ok

        call require_open(me, "set_inheritable", ok, err)
        if (.not. ok) return
        call sf_os_set_inheritable(me%fd, inheritable, rc)
        if (rc /= 0) call sf_raise_os(err, rc, "set_inheritable")
    end subroutine socket_set_inheritable

    subroutine check_option(me, level, optname, context, ok, err)
        !! Check that the socket is open and the option exists on this OS
        !! (an option the OS lacks is `SF_UNSUPPORTED`: `SF_ENOTSUP`).
        class(socket_type), intent(in) :: me !! the socket
        integer, intent(in) :: level !! option level
        integer, intent(in) :: optname !! option name
        character(len=*), intent(in) :: context !! the operation, for the error message
        logical, intent(out) :: ok !! true if the option can be used
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        call require_open(me, context, ok, err)
        if (.not. ok) return
        ok = level /= SF_UNSUPPORTED
        if (ok) ok = optname /= SF_UNSUPPORTED
        if (.not. ok) call sf_raise(err, SF_ENOTSUP, SF_KIND_INVALID_ARG, &
                                    context//": this option is not supported on this platform")
    end subroutine check_option

    subroutine socket_getsockopt_int(me, level, optname, value, err)
        !! Read an integer socket option (Python `socket.getsockopt(level,
        !! optname)`), e.g. `SO_TYPE` or `SO_ERROR`.
        class(socket_type), intent(in) :: me !! the socket
        integer, intent(in) :: level !! option level, e.g. `SOL_SOCKET`
        integer, intent(in) :: optname !! option name, e.g. `SO_REUSEADDR`
        integer, intent(out) :: value !! the option value
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(c_int) :: rc
        integer(c_int) :: raw
        logical :: ok

        value = 0
        call check_option(me, level, optname, "getsockopt", ok, err)
        if (.not. ok) return
        call sf_os_getsockopt_int(me%fd, int(level, c_int), int(optname, c_int), raw, rc)
        if (rc /= 0) then
            call sf_raise_os(err, rc, "getsockopt")
            return
        end if
        value = raw
    end subroutine socket_getsockopt_int

    subroutine socket_setsockopt_int(me, level, optname, value, err)
        !! Set an integer socket option (Python `socket.setsockopt(level,
        !! optname, value)`), e.g. `SO_REUSEADDR` to 1.
        class(socket_type), intent(inout) :: me !! the socket
        integer, intent(in) :: level !! option level, e.g. `SOL_SOCKET`
        integer, intent(in) :: optname !! option name, e.g. `SO_REUSEADDR`
        integer, intent(in) :: value !! the new value
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(c_int) :: rc
        logical :: ok

        call check_option(me, level, optname, "setsockopt", ok, err)
        if (.not. ok) return
        call sf_os_setsockopt_int(me%fd, int(level, c_int), int(optname, c_int), int(value, c_int), rc)
        if (rc /= 0) call sf_raise_os(err, rc, "setsockopt")
    end subroutine socket_setsockopt_int

    subroutine socket_getsockopt_logical(me, level, optname, value, err)
        !! Read an on/off socket option, e.g. `SO_REUSEADDR`, `SO_KEEPALIVE`,
        !! `TCP_NODELAY` or `IP_MULTICAST_LOOP` (Python `getsockopt` gives an
        !! integer; any nonzero value is true).
        class(socket_type), intent(in) :: me !! the socket
        integer, intent(in) :: level !! option level, e.g. `SOL_SOCKET`
        integer, intent(in) :: optname !! option name, e.g. `SO_KEEPALIVE`
        logical, intent(out) :: value !! true if the option is on
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer :: number

        call socket_getsockopt_int(me, level, optname, number, err)
        value = number /= 0
    end subroutine socket_getsockopt_logical

    subroutine socket_setsockopt_logical(me, level, optname, value, err)
        !! Turn an on/off socket option on or off, e.g.
        !! `call s%setsockopt(SOL_SOCKET, SO_REUSEADDR, .true.)`.
        class(socket_type), intent(inout) :: me !! the socket
        integer, intent(in) :: level !! option level, e.g. `SOL_SOCKET`
        integer, intent(in) :: optname !! option name, e.g. `SO_REUSEADDR`
        logical, intent(in) :: value !! true to turn the option on
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        call socket_setsockopt_int(me, level, optname, merge(1, 0, value), err)
    end subroutine socket_setsockopt_logical

    subroutine socket_getsockopt_linger(me, level, optname, value, err)
        !! Read the `SO_LINGER` option (`level` `SOL_SOCKET`).
        class(socket_type), intent(in) :: me !! the socket
        integer, intent(in) :: level !! `SOL_SOCKET`
        integer, intent(in) :: optname !! `SO_LINGER`
        type(linger_type), intent(out) :: value !! the linger setting
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(int8), allocatable :: bytes(:)
        type(linger_type) :: mold
        integer :: nbytes
        logical :: ok

        call check_linger(level, optname, "getsockopt", ok, err)
        if (.not. ok) return
        call sf_pack_linger(mold, bytes, ok)
        nbytes = size(bytes) ! the size of the OS structure
        call socket_getsockopt_bytes(me, level, optname, bytes, nbytes, err)
        if (size(bytes) /= nbytes) return
        value = sf_unpack_linger(bytes)
    end subroutine socket_getsockopt_linger

    subroutine socket_setsockopt_linger(me, level, optname, value, err)
        !! Set the `SO_LINGER` option (`level` `SOL_SOCKET`), e.g.
        !! `call s%setsockopt(SOL_SOCKET, SO_LINGER, linger_type(.true., 5))`.
        class(socket_type), intent(inout) :: me !! the socket
        integer, intent(in) :: level !! `SOL_SOCKET`
        integer, intent(in) :: optname !! `SO_LINGER`
        type(linger_type), intent(in) :: value !! the linger setting
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(int8), allocatable :: bytes(:)
        logical :: ok

        call check_linger(level, optname, "setsockopt", ok, err)
        if (.not. ok) return
        call sf_pack_linger(value, bytes, ok)
        if (.not. ok) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, &
                          "setsockopt: linger seconds must be 0 or more (at most 65535 on Windows)")
            return
        end if
        call socket_setsockopt_bytes(me, level, optname, bytes, err)
    end subroutine socket_setsockopt_linger

    subroutine check_linger(level, optname, context, ok, err)
        !! Check that a `linger_type` value is used with `SO_LINGER`.
        integer, intent(in) :: level !! option level
        integer, intent(in) :: optname !! option name
        character(len=*), intent(in) :: context !! the operation, for the error message
        logical, intent(out) :: ok !! true for `SOL_SOCKET`, `SO_LINGER`
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        ok = level == SOL_SOCKET
        if (ok) ok = optname == SO_LINGER
        if (.not. ok) call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, &
                                    context//": a linger_type value is only for SOL_SOCKET, SO_LINGER")
    end subroutine check_linger

    subroutine socket_getsockopt_bytes(me, level, optname, value, buflen, err)
        !! Read a socket option as raw bytes (Python `socket.getsockopt(level,
        !! optname, buflen)`), for options whose value is a C structure.
        class(socket_type), intent(in) :: me !! the socket
        integer, intent(in) :: level !! option level
        integer, intent(in) :: optname !! option name
        integer(int8), allocatable, intent(out) :: value(:) !! the bytes the OS returned (size 0 on error)
        integer, intent(in) :: buflen !! the most bytes to read, 1-1024
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(int8), allocatable :: buffer(:)
        integer(c_int) :: length
        integer(c_int) :: rc
        logical :: ok

        allocate (value(0))
        call check_option(me, level, optname, "getsockopt", ok, err)
        if (.not. ok) return
        if (buflen < 1) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "getsockopt: buflen must be 1-1024")
            return
        else if (buflen > 1024) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "getsockopt: buflen must be 1-1024")
            return
        end if
        allocate (buffer(buflen))
        buffer = 0_int8
        call sf_os_getsockopt_bytes(me%fd, int(level, c_int), int(optname, c_int), buffer, length, rc)
        if (rc /= 0) then
            call sf_raise_os(err, rc, "getsockopt")
            return
        end if
        value = buffer(1:length)
    end subroutine socket_getsockopt_bytes

    subroutine socket_setsockopt_bytes(me, level, optname, value, err)
        !! Set a socket option from raw bytes (Python `socket.setsockopt(level,
        !! optname, bytes)`), for options whose value is a C structure, e.g.
        !! `IP_ADD_MEMBERSHIP` with the bytes from `make_ip_mreq`.
        class(socket_type), intent(inout) :: me !! the socket
        integer, intent(in) :: level !! option level
        integer, intent(in) :: optname !! option name
        integer(int8), intent(in) :: value(:) !! the value, as the C structure's bytes
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(int8), allocatable :: buffer(:)
        integer(c_int) :: rc
        logical :: ok

        call check_option(me, level, optname, "setsockopt", ok, err)
        if (.not. ok) return
        buffer = value
        call sf_os_setsockopt_bytes(me%fd, int(level, c_int), int(optname, c_int), buffer, rc)
        if (rc /= 0) call sf_raise_os(err, rc, "setsockopt")
    end subroutine socket_setsockopt_bytes

    subroutine socket_join_group(me, group, iface, err)
        !! Join a multicast group (`IP_ADD_MEMBERSHIP` or `IPV6_JOIN_GROUP`).
        !! Datagrams sent to the group and the socket's bound port are then
        !! received. For an IPv4 group, `iface` is the numeric IPv4
        !! address of the local interface; for an IPv6 group, its name or
        !! index. By default the OS chooses (the interface of the route to the
        !! group).
        class(socket_type), intent(inout) :: me !! a datagram socket of the group's family
        character(len=*), intent(in) :: group !! numeric multicast address, e.g. `"239.255.0.1"` or `"ff02::1:3"`
        character(len=*), intent(in), optional :: iface !! local interface (default `""`: let the OS choose)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        call change_membership(me, group, iface, .true., err)
    end subroutine socket_join_group

    subroutine socket_leave_group(me, group, iface, err)
        !! Leave a multicast group joined with `join_group`, on the same
        !! interface (`IP_DROP_MEMBERSHIP` or `IPV6_LEAVE_GROUP`).
        class(socket_type), intent(inout) :: me !! the socket
        character(len=*), intent(in) :: group !! numeric multicast address
        character(len=*), intent(in), optional :: iface !! local interface given to `join_group` (default `""`)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        call change_membership(me, group, iface, .false., err)
    end subroutine socket_leave_group

    subroutine change_membership(me, group, iface, join, err)
        !! Join or leave a multicast group: the shared body of `join_group`
        !! and `leave_group`. The family comes from the group address.
        class(socket_type), intent(inout) :: me !! the socket
        character(len=*), intent(in) :: group !! numeric multicast address
        character(len=*), intent(in), optional :: iface !! local interface, or `""`
        logical, intent(in) :: join !! true to join, false to leave
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(int8), allocatable :: mreq(:)
        type(socket_error_type) :: local
        character(len=:), allocatable :: where
        integer :: index

        where = ""
        if (present(iface)) where = iface
        if (index_of_colon(group)) then
            call sf_interface_index(where, index, local)
            if (local%ok()) call make_ipv6_mreq(mreq, group, index, local)
            if (local%ok()) then
                if (join) then
                    call socket_setsockopt_bytes(me, IPPROTO_IPV6, IPV6_JOIN_GROUP, mreq, local)
                else
                    call socket_setsockopt_bytes(me, IPPROTO_IPV6, IPV6_LEAVE_GROUP, mreq, local)
                end if
            end if
        else
            call make_ip_mreq(mreq, group, where, local)
            if (local%ok()) then
                if (join) then
                    call socket_setsockopt_bytes(me, IPPROTO_IP, IP_ADD_MEMBERSHIP, mreq, local)
                else
                    call socket_setsockopt_bytes(me, IPPROTO_IP, IP_DROP_MEMBERSHIP, mreq, local)
                end if
            end if
        end if
        if (.not. local%ok()) then
            if (join) then
                local%message = "join_group "//trim(group)//": "//local%message
            else
                local%message = "leave_group "//trim(group)//": "//local%message
            end if
            call sf_forward(err, local)
        end if
    end subroutine change_membership

    pure function index_of_colon(text) result(found)
        !! True if `text` contains a colon (an IPv6 address).
        character(len=*), intent(in) :: text !! the text
        logical :: found !! true if there is a colon

        found = index(text, ":") > 0
    end function index_of_colon

    subroutine socket_set_multicast_interface(me, iface, err)
        !! Choose the interface for outgoing multicast datagrams
        !! (`IP_MULTICAST_IF` or `IPV6_MULTICAST_IF`, by the socket's family).
        !! For IPv4, `iface` is the numeric IPv4 address of a local
        !! interface (e.g. `"127.0.0.1"`); for IPv6, its name or index.
        !! `""` returns to the default (the route to the group).
        class(socket_type), intent(inout) :: me !! an `AF_INET` or `AF_INET6` datagram socket
        character(len=*), intent(in) :: iface !! local interface, or `""` for the default
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(int8), allocatable :: packed(:)
        type(socket_error_type) :: local
        integer :: index

        if (me%family == AF_INET6) then
            call sf_interface_index(iface, index, local)
            if (local%ok()) call socket_setsockopt_int(me, IPPROTO_IPV6, IPV6_MULTICAST_IF, index, local)
        else if (me%family == AF_INET) then
            if (len_trim(iface) == 0) then
                call inet_pton(AF_INET, "0.0.0.0", packed, local)
            else
                call inet_pton(AF_INET, trim(adjustl(iface)), packed, local)
            end if
            if (local%ok()) call socket_setsockopt_bytes(me, IPPROTO_IP, IP_MULTICAST_IF, packed, local)
        else
            call sf_raise(local, SF_EINVAL, SF_KIND_INVALID_ARG, &
                          "set_multicast_interface: the socket must be AF_INET or AF_INET6")
        end if
        if (.not. local%ok()) call sf_forward(err, local)
    end subroutine socket_set_multicast_interface

    ! ------------------------------------------------------------------
    ! timeouts
    ! ------------------------------------------------------------------

    subroutine socket_settimeout(me, timeout, err)
        !! Set the socket's timeout (Python `socket.settimeout(value)`):
        !! `SF_BLOCKING` (any negative value; Python `None`) blocks forever, 0
        !! makes the socket non-blocking (operations that cannot complete at
        !! once fail with `SF_EWOULDBLOCK`), and a positive number of seconds
        !! makes each operation fail with a timeout error after that long.
        class(socket_type), intent(inout) :: me !! the socket
        real(dp), intent(in) :: timeout !! `SF_BLOCKING`, 0, or seconds
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(c_int) :: rc
        logical :: ok

        call require_open(me, "settimeout", ok, err)
        if (.not. ok) return
        call sf_os_set_nonblocking(me%fd, timeout >= 0.0_dp, rc)
        if (rc /= 0) then
            call sf_raise_os(err, rc, "settimeout")
            return
        end if
        if (timeout < 0.0_dp) then
            me%timeout = SF_BLOCKING
        else
            me%timeout = timeout
        end if
    end subroutine socket_settimeout

    pure function socket_gettimeout(me) result(timeout)
        !! The socket's timeout (Python `socket.gettimeout()`): `SF_BLOCKING`,
        !! 0 (non-blocking), or seconds.
        class(socket_type), intent(in) :: me !! the socket
        real(dp) :: timeout !! the timeout

        timeout = me%timeout
    end function socket_gettimeout

    subroutine socket_setblocking(me, flag, err)
        !! Blocking or non-blocking mode (Python `socket.setblocking(flag)`):
        !! the same as `settimeout(SF_BLOCKING)` or `settimeout(0)`.
        class(socket_type), intent(inout) :: me !! the socket
        logical, intent(in) :: flag !! true for blocking, false for non-blocking
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        if (flag) then
            call socket_settimeout(me, SF_BLOCKING, err)
        else
            call socket_settimeout(me, 0.0_dp, err)
        end if
    end subroutine socket_setblocking

    pure function socket_getblocking(me) result(blocking)
        !! False if the socket is non-blocking (timeout 0), true otherwise,
        !! including with a positive timeout (Python `socket.getblocking()`).
        class(socket_type), intent(in) :: me !! the socket
        logical :: blocking !! true unless the timeout is 0

        blocking = me%timeout /= 0.0_dp
    end function socket_getblocking

    function start_deadline(me) result(deadline)
        !! The deadline of an operation starting now: the monotonic time when
        !! the socket's timeout expires, or `NO_DEADLINE` if it has none.
        class(socket_type), intent(in) :: me !! the socket
        real(dp) :: deadline !! deadline in `sf_os_monotonic` seconds, or `NO_DEADLINE`

        deadline = NO_DEADLINE
        if (me%timeout > 0.0_dp) deadline = sf_os_monotonic() + me%timeout
    end function start_deadline

    pure function wait_milliseconds(seconds) result(ms)
        !! Seconds left, as whole milliseconds for `sf_os_wait`, rounded up
        !! (so a wait never ends just before the deadline) and capped.
        real(dp), intent(in) :: seconds !! time left; may be negative
        integer :: ms !! milliseconds, at least 0

        if (seconds <= 0.0_dp) then
            ms = 0
        else
            ms = int(ceiling(min(seconds, MAX_WAIT) * 1000.0_dp, int64))
        end if
    end function wait_milliseconds

    subroutine wait_ready(me, event, deadline, context, ok, err)
        !! Wait until the socket is ready for `event`, retrying after a
        !! signal with the time that is left. Reaching the deadline is a
        !! timeout error (`SF_KIND_TIMEOUT`).
        class(socket_type), intent(in) :: me !! the socket
        integer, intent(in) :: event !! `SF_EVENT_READ` or `SF_EVENT_WRITE`
        real(dp), intent(in) :: deadline !! deadline from `start_deadline`, or `NO_DEADLINE`
        character(len=*), intent(in) :: context !! the operation, for the error message
        logical, intent(out) :: ok !! true if the socket is ready
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer :: revents(1)
        integer :: nready
        integer :: ms
        integer(c_int) :: rc

        ok = .false.
        do
            if (deadline < 0.0_dp) then
                ms = -1
            else
                ms = wait_milliseconds(deadline - sf_os_monotonic())
            end if
            call sf_os_wait([me%fd], [event], revents, ms, nready, rc)
            if (rc == OS_EINTR) cycle
            if (rc /= 0) then
                call sf_raise_os(err, rc, context)
                return
            end if
            if (nready > 0) then
                ok = .true.
                return
            end if
            if (deadline >= 0.0_dp) then
                if (sf_os_monotonic() >= deadline) then
                    call sf_raise(err, SF_ETIMEDOUT, SF_KIND_TIMEOUT, context//": timed out")
                    return
                end if
            end if
        end do
    end subroutine wait_ready

    function must_wait(me, rc) result(wait)
        !! True if a failed operation should wait and be tried again: the
        !! socket has a timeout and the OS said the operation would block.
        class(socket_type), intent(in) :: me !! the socket
        integer(c_int), intent(in) :: rc !! the OS error code of the failed operation
        logical :: wait !! true to wait for readiness and retry

        wait = me%timeout > 0.0_dp
        if (wait) wait = rc == OS_EWOULDBLOCK
    end function must_wait

    ! ------------------------------------------------------------------
    ! data transfer: common pointer-based helpers
    ! ------------------------------------------------------------------

    subroutine send_ptr(me, buf, nbytes, flags, nsent, err, deadline)
        !! Send once from a C pointer: the shared body of every `send`.
        !! With a timeout, waits until the socket is writable.
        class(socket_type), intent(inout) :: me !! the socket
        type(c_ptr), intent(in) :: buf !! the data
        integer(int64), intent(in) :: nbytes !! number of bytes to send
        integer, intent(in), optional :: flags !! `MSG_*` flags (default 0)
        integer(int64), intent(out) :: nsent !! bytes sent (0 on error)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`
        real(dp), intent(in), optional :: deadline !! deadline (`sendall` passes one for the whole call)

        integer(c_int) :: rc
        integer(c_int) :: msg_flags
        integer(c_int64_t) :: count
        real(dp) :: until
        logical :: ok

        nsent = 0
        call require_open(me, "send", ok, err)
        if (.not. ok) return
        msg_flags = 0
        if (present(flags)) msg_flags = int(flags, c_int)
        if (present(deadline)) then
            until = deadline
        else
            until = start_deadline(me)
        end if
        do
            call sf_os_send(me%fd, buf, int(nbytes, c_int64_t), msg_flags, count, rc)
            if (rc == 0) exit
            if (must_wait(me, rc)) then
                call wait_ready(me, SF_EVENT_WRITE, until, "send", ok, err)
                if (.not. ok) return
                cycle
            end if
            call sf_raise_os(err, rc, "send")
            return
        end do
        nsent = int(count, int64)
    end subroutine send_ptr

    subroutine recv_ptr(me, buf, nbytes, flags, nread, err)
        !! Receive once into a C pointer: the shared body of every `recv`.
        !! With a timeout, waits until the socket is readable.
        class(socket_type), intent(inout) :: me !! the socket
        type(c_ptr), intent(in) :: buf !! buffer that receives the data
        integer(int64), intent(in) :: nbytes !! size of the buffer in bytes
        integer, intent(in), optional :: flags !! `MSG_*` flags (default 0)
        integer(int64), intent(out) :: nread !! bytes received (0 at end of stream or on error)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(c_int) :: rc
        integer(c_int) :: msg_flags
        integer(c_int64_t) :: count
        real(dp) :: until
        logical :: ok

        nread = 0
        call require_open(me, "recv", ok, err)
        if (.not. ok) return
        msg_flags = 0
        if (present(flags)) msg_flags = int(flags, c_int)
        until = start_deadline(me)
        do
            call sf_os_recv(me%fd, buf, int(nbytes, c_int64_t), msg_flags, count, rc)
            if (rc == 0) exit
            if (must_wait(me, rc)) then
                call wait_ready(me, SF_EVENT_READ, until, "recv", ok, err)
                if (.not. ok) return
                cycle
            end if
            call sf_raise_os(err, rc, "recv")
            return
        end do
        nread = int(count, int64)
    end subroutine recv_ptr

    subroutine sendto_ptr(me, buf, nbytes, addr, flags, nsent, err)
        !! Send a datagram from a C pointer: the shared body of every `sendto`.
        !! With a timeout, waits until the socket is writable.
        class(socket_type), intent(inout) :: me !! the socket
        type(c_ptr), intent(in) :: buf !! the data
        integer(int64), intent(in) :: nbytes !! number of bytes to send
        type(sockaddr_type), intent(in) :: addr !! the destination
        integer, intent(in), optional :: flags !! `MSG_*` flags (default 0)
        integer(int64), intent(out) :: nsent !! bytes sent (0 on error)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(c_int) :: rc
        integer(c_int) :: msg_flags
        integer(c_int64_t) :: count
        real(dp) :: until
        logical :: ok

        nsent = 0
        call require_open(me, "sendto", ok, err)
        if (.not. ok) return
        msg_flags = 0
        if (present(flags)) msg_flags = int(flags, c_int)
        until = start_deadline(me)
        do
            call sf_os_sendto(me%fd, buf, int(nbytes, c_int64_t), msg_flags, addr%raw, addr%len, count, rc)
            if (rc == 0) exit
            if (must_wait(me, rc)) then
                call wait_ready(me, SF_EVENT_WRITE, until, "sendto "//addr%to_string(), ok, err)
                if (.not. ok) return
                cycle
            end if
            call sf_raise_os(err, rc, "sendto "//addr%to_string())
            return
        end do
        nsent = int(count, int64)
    end subroutine sendto_ptr

    subroutine recvfrom_ptr(me, buf, nbytes, flags, nread, addr, err)
        !! Receive a datagram into a C pointer: the shared body of every
        !! `recvfrom`. With a timeout, waits until the socket is readable.
        class(socket_type), intent(inout) :: me !! the socket
        type(c_ptr), intent(in) :: buf !! buffer that receives the data
        integer(int64), intent(in) :: nbytes !! size of the buffer in bytes
        integer, intent(in), optional :: flags !! `MSG_*` flags (default 0)
        integer(int64), intent(out) :: nread !! bytes received (0 on error)
        type(sockaddr_type), intent(out) :: addr !! the sender's address (unset for a connected stream)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(c_int) :: rc
        integer(c_int) :: msg_flags
        integer(c_int64_t) :: count
        real(dp) :: until
        logical :: ok

        nread = 0
        call require_open(me, "recvfrom", ok, err)
        if (.not. ok) return
        msg_flags = 0
        if (present(flags)) msg_flags = int(flags, c_int)
        until = start_deadline(me)
        do
            addr%len = SOCKADDR_STORAGE_SIZE
            call sf_os_recvfrom(me%fd, buf, int(nbytes, c_int64_t), msg_flags, addr%raw, addr%len, count, rc)
            if (rc == 0) exit
            addr%len = 0
            if (must_wait(me, rc)) then
                call wait_ready(me, SF_EVENT_READ, until, "recvfrom", ok, err)
                if (.not. ok) return
                cycle
            end if
            call sf_raise_os(err, rc, "recvfrom")
            return
        end do
        addr%len = min(addr%len, int(SOCKADDR_STORAGE_SIZE, c_int))
        nread = int(count, int64)
    end subroutine recvfrom_ptr

    ! ------------------------------------------------------------------
    ! send / sendall
    ! ------------------------------------------------------------------

    subroutine socket_send_char(me, data, nsent, flags, err)
        !! Send a string once (Python `socket.send(data)`). May send only
        !! part of it: `nsent` says how much. Use `sendall` to send all.
        class(socket_type), intent(inout) :: me !! the socket
        character(len=*), intent(in), target :: data !! the data
        integer, intent(out) :: nsent !! number of bytes sent
        integer, intent(in), optional :: flags !! `MSG_*` flags (default 0)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(int64) :: count

        nsent = 0
        if (len(data) == 0) then
            call send_ptr(me, c_null_ptr, 0_int64, flags, count, err)
            return
        end if
        call send_ptr(me, c_loc(data), int(len(data), int64), flags, count, err)
        nsent = int(count)
    end subroutine socket_send_char

    subroutine socket_send_bytes(me, data, nsent, flags, err)
        !! Send a byte array once (Python `socket.send(data)`). May send only
        !! part of it: `nsent` says how much. Use `sendall` to send all.
        class(socket_type), intent(inout) :: me !! the socket
        integer(int8), intent(in), target, contiguous :: data(:) !! the data
        integer, intent(out) :: nsent !! number of bytes sent
        integer, intent(in), optional :: flags !! `MSG_*` flags (default 0)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(int64) :: count

        nsent = 0
        if (size(data) == 0) then
            call send_ptr(me, c_null_ptr, 0_int64, flags, count, err)
            return
        end if
        call send_ptr(me, c_loc(data), int(size(data), int64), flags, count, err)
        nsent = int(count)
    end subroutine socket_send_bytes

    subroutine socket_sendall_char(me, data, flags, err)
        !! Send all of a string, calling `send` as often as needed (Python
        !! `socket.sendall(data)`). The socket's timeout limits the whole
        !! call, not each `send`. On error, an unknown amount was sent.
        class(socket_type), intent(inout) :: me !! the socket
        character(len=*), intent(in), target :: data !! the data
        integer, intent(in), optional :: flags !! `MSG_*` flags (default 0)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        type(socket_error_type) :: local
        integer(int64) :: total
        integer(int64) :: count
        real(dp) :: deadline

        total = 0
        deadline = start_deadline(me)
        do while (total < len(data))
            call send_ptr(me, c_loc(data(total + 1:)), len(data) - total, flags, count, local, deadline)
            if (.not. local%ok()) then
                call sf_forward(err, local)
                return
            end if
            total = total + count
        end do
        if (len(data) == 0) call send_ptr(me, c_null_ptr, 0_int64, flags, count, err)
    end subroutine socket_sendall_char

    subroutine socket_sendall_bytes(me, data, flags, err)
        !! Send all of a byte array, calling `send` as often as needed (Python
        !! `socket.sendall(data)`). The socket's timeout limits the whole
        !! call, not each `send`. On error, an unknown amount was sent.
        class(socket_type), intent(inout) :: me !! the socket
        integer(int8), intent(in), target, contiguous :: data(:) !! the data
        integer, intent(in), optional :: flags !! `MSG_*` flags (default 0)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        type(socket_error_type) :: local
        integer(int64) :: total
        integer(int64) :: count
        real(dp) :: deadline

        total = 0
        deadline = start_deadline(me)
        do while (total < size(data, kind=int64))
            call send_ptr(me, c_loc(data(total + 1)), size(data, kind=int64) - total, flags, count, local, deadline)
            if (.not. local%ok()) then
                call sf_forward(err, local)
                return
            end if
            total = total + count
        end do
        if (size(data) == 0) call send_ptr(me, c_null_ptr, 0_int64, flags, count, err)
    end subroutine socket_sendall_bytes

    ! Typed arrays go out as their bytes in memory, without a copy: the
    ! machine's byte order and number formats (`pack_network` gives network
    ! byte order). The array must be contiguous: a whole array, or a section
    ! such as `a(:, j)` or `a(i:k)`.

    subroutine socket_sendall_int32(me, data, flags, err)
        !! Send all of an `int32` array of any rank, or a scalar, as its bytes
        !! in memory (native byte order, no copy). The array must be
        !! contiguous (`SF_EINVAL` otherwise). See the `int8` form for the rest.
        class(socket_type), intent(inout) :: me !! the socket
        integer(int32), intent(in), target :: data(..) !! the data (contiguous)
        integer, intent(in), optional :: flags !! `MSG_*` flags (default 0)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        logical :: contiguous

        contiguous = .true.
        if (rank(data) > 0) contiguous = is_contiguous(data)
        if (.not. contiguous) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "sendall: the array must be contiguous")
        else if (size(data, kind=int64) == 0) then
            call sendall_memory(me, c_null_ptr, 0_int64, flags, err)
        else
            call sendall_memory(me, c_loc(data), size(data, kind=int64) * (storage_size(data) / 8), flags, err)
        end if
    end subroutine socket_sendall_int32

    subroutine socket_sendall_int64(me, data, flags, err)
        !! Send all of an `int64` array of any rank, or a scalar, as its bytes
        !! in memory (native byte order, no copy). The array must be
        !! contiguous (`SF_EINVAL` otherwise). See the `int8` form for the rest.
        class(socket_type), intent(inout) :: me !! the socket
        integer(int64), intent(in), target :: data(..) !! the data (contiguous)
        integer, intent(in), optional :: flags !! `MSG_*` flags (default 0)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        logical :: contiguous

        contiguous = .true.
        if (rank(data) > 0) contiguous = is_contiguous(data)
        if (.not. contiguous) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "sendall: the array must be contiguous")
        else if (size(data, kind=int64) == 0) then
            call sendall_memory(me, c_null_ptr, 0_int64, flags, err)
        else
            call sendall_memory(me, c_loc(data), size(data, kind=int64) * (storage_size(data) / 8), flags, err)
        end if
    end subroutine socket_sendall_int64

    subroutine socket_sendall_real32(me, data, flags, err)
        !! Send all of a `real32` array of any rank, or a scalar, as its bytes
        !! in memory (native byte order, no copy). The array must be
        !! contiguous (`SF_EINVAL` otherwise). See the `int8` form for the rest.
        class(socket_type), intent(inout) :: me !! the socket
        real(real32), intent(in), target :: data(..) !! the data (contiguous)
        integer, intent(in), optional :: flags !! `MSG_*` flags (default 0)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        logical :: contiguous

        contiguous = .true.
        if (rank(data) > 0) contiguous = is_contiguous(data)
        if (.not. contiguous) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "sendall: the array must be contiguous")
        else if (size(data, kind=int64) == 0) then
            call sendall_memory(me, c_null_ptr, 0_int64, flags, err)
        else
            call sendall_memory(me, c_loc(data), size(data, kind=int64) * (storage_size(data) / 8), flags, err)
        end if
    end subroutine socket_sendall_real32

    subroutine socket_sendall_real64(me, data, flags, err)
        !! Send all of a `real64` array of any rank, or a scalar, as its bytes
        !! in memory (native byte order, no copy). The array must be
        !! contiguous (`SF_EINVAL` otherwise). See the `int8` form for the rest.
        class(socket_type), intent(inout) :: me !! the socket
        real(real64), intent(in), target :: data(..) !! the data (contiguous)
        integer, intent(in), optional :: flags !! `MSG_*` flags (default 0)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        logical :: contiguous

        contiguous = .true.
        if (rank(data) > 0) contiguous = is_contiguous(data)
        if (.not. contiguous) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "sendall: the array must be contiguous")
        else if (size(data, kind=int64) == 0) then
            call sendall_memory(me, c_null_ptr, 0_int64, flags, err)
        else
            call sendall_memory(me, c_loc(data), size(data, kind=int64) * (storage_size(data) / 8), flags, err)
        end if
    end subroutine socket_sendall_real64

    subroutine sendall_memory(me, address, nbytes, flags, err)
        !! `sendall` of `nbytes` bytes of memory at `address`, through a byte
        !! view of it (no copy).
        class(socket_type), intent(inout) :: me !! the socket
        type(c_ptr), intent(in) :: address !! the first byte (unused if `nbytes` is 0)
        integer(int64), intent(in) :: nbytes !! number of bytes, 0 or more
        integer, intent(in), optional :: flags !! `MSG_*` flags (default 0)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(int8), pointer :: bytes(:)
        integer(int8) :: none(0)

        if (nbytes == 0) then
            call socket_sendall_bytes(me, none, flags, err)
        else
            call c_f_pointer(address, bytes, [nbytes])
            call socket_sendall_bytes(me, bytes, flags, err)
        end if
    end subroutine sendall_memory

    ! ------------------------------------------------------------------
    ! sendto
    ! ------------------------------------------------------------------

    subroutine socket_sendto_char_addr(me, data, addr, nsent, flags, err)
        !! Send a string as one datagram to `addr` (Python
        !! `socket.sendto(data, address)`).
        class(socket_type), intent(inout) :: me !! the socket
        character(len=*), intent(in), target :: data !! the data
        type(sockaddr_type), intent(in) :: addr !! the destination
        integer, intent(out), optional :: nsent !! number of bytes sent
        integer, intent(in), optional :: flags !! `MSG_*` flags (default 0)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(int64) :: count

        if (len(data) == 0) then
            call sendto_ptr(me, c_null_ptr, 0_int64, addr, flags, count, err)
        else
            call sendto_ptr(me, c_loc(data), int(len(data), int64), addr, flags, count, err)
        end if
        if (present(nsent)) nsent = int(count)
    end subroutine socket_sendto_char_addr

    subroutine socket_sendto_bytes_addr(me, data, addr, nsent, flags, err)
        !! Send a byte array as one datagram to `addr` (Python
        !! `socket.sendto(data, address)`).
        class(socket_type), intent(inout) :: me !! the socket
        integer(int8), intent(in), target, contiguous :: data(:) !! the data
        type(sockaddr_type), intent(in) :: addr !! the destination
        integer, intent(out), optional :: nsent !! number of bytes sent
        integer, intent(in), optional :: flags !! `MSG_*` flags (default 0)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(int64) :: count

        if (size(data) == 0) then
            call sendto_ptr(me, c_null_ptr, 0_int64, addr, flags, count, err)
        else
            call sendto_ptr(me, c_loc(data), int(size(data), int64), addr, flags, count, err)
        end if
        if (present(nsent)) nsent = int(count)
    end subroutine socket_sendto_bytes_addr

    subroutine socket_sendto_char_host(me, data, host, port, nsent, flags, err)
        !! Send a string as one datagram to a host and a port (Python
        !! `socket.sendto(data, (host, port))`). A host name is resolved.
        class(socket_type), intent(inout) :: me !! the socket
        character(len=*), intent(in), target :: data !! the data
        character(len=*), intent(in) :: host !! host name or numeric address
        integer, intent(in) :: port !! port number, 0-65535
        integer, intent(out), optional :: nsent !! number of bytes sent
        integer, intent(in), optional :: flags !! `MSG_*` flags (default 0)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        type(sockaddr_type) :: addr
        logical :: ok

        if (present(nsent)) nsent = 0
        call require_open(me, "sendto", ok, err)
        if (.not. ok) return
        call host_address(me, host, port, addr, ok, err)
        if (.not. ok) return
        call socket_sendto_char_addr(me, data, addr, nsent, flags, err)
    end subroutine socket_sendto_char_host

    subroutine socket_sendto_bytes_host(me, data, host, port, nsent, flags, err)
        !! Send a byte array as one datagram to a host and a port (Python
        !! `socket.sendto(data, (host, port))`). A host name is resolved.
        class(socket_type), intent(inout) :: me !! the socket
        integer(int8), intent(in), target, contiguous :: data(:) !! the data
        character(len=*), intent(in) :: host !! host name or numeric address
        integer, intent(in) :: port !! port number, 0-65535
        integer, intent(out), optional :: nsent !! number of bytes sent
        integer, intent(in), optional :: flags !! `MSG_*` flags (default 0)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        type(sockaddr_type) :: addr
        logical :: ok

        if (present(nsent)) nsent = 0
        call require_open(me, "sendto", ok, err)
        if (.not. ok) return
        call host_address(me, host, port, addr, ok, err)
        if (.not. ok) return
        call socket_sendto_bytes_addr(me, data, addr, nsent, flags, err)
    end subroutine socket_sendto_bytes_host

    ! ------------------------------------------------------------------
    ! recv / recv_into
    ! ------------------------------------------------------------------

    subroutine socket_recv_char(me, data, bufsize, flags, err)
        !! Receive up to `bufsize` bytes into a new string (Python
        !! `socket.recv(bufsize)`). An empty result means the peer closed the
        !! connection (end of stream).
        class(socket_type), intent(inout) :: me !! the socket
        character(len=:), allocatable, intent(out) :: data !! the received data (empty at end of stream or on error)
        integer, intent(in) :: bufsize !! maximum number of bytes to receive
        integer, intent(in), optional :: flags !! `MSG_*` flags, e.g. `MSG_PEEK` (default 0)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        character(len=:), allocatable, target :: buffer
        integer(int64) :: count

        data = ""
        if (bufsize < 0) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "recv: bufsize must not be negative")
            return
        end if
        allocate (character(len=max(bufsize, 1)) :: buffer)
        call recv_ptr(me, c_loc(buffer), int(bufsize, int64), flags, count, err)
        data = buffer(1:count)
    end subroutine socket_recv_char

    subroutine socket_recv_bytes(me, data, bufsize, flags, err)
        !! Receive up to `bufsize` bytes into a new byte array (Python
        !! `socket.recv(bufsize)`). An empty result means the peer closed the
        !! connection (end of stream).
        class(socket_type), intent(inout) :: me !! the socket
        integer(int8), allocatable, intent(out) :: data(:) !! the received data (empty at end of stream or on error)
        integer, intent(in) :: bufsize !! maximum number of bytes to receive
        integer, intent(in), optional :: flags !! `MSG_*` flags, e.g. `MSG_PEEK` (default 0)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(int8), allocatable, target :: buffer(:)
        integer(int64) :: count

        if (bufsize < 0) then
            allocate (data(0))
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "recv: bufsize must not be negative")
            return
        end if
        allocate (buffer(max(bufsize, 1)))
        call recv_ptr(me, c_loc(buffer), int(bufsize, int64), flags, count, err)
        data = buffer(1:count)
    end subroutine socket_recv_bytes

    subroutine socket_recv_into_char(me, buf, nbytes, flags, err)
        !! Receive into an existing string buffer, without allocating
        !! (Python `socket.recv_into(buffer)`). `nbytes = 0` means end of
        !! stream (for a non-empty buffer).
        class(socket_type), intent(inout) :: me !! the socket
        character(len=*), intent(inout), target :: buf !! the buffer; `buf(1:nbytes)` receives the data
        integer, intent(out) :: nbytes !! number of bytes received
        integer, intent(in), optional :: flags !! `MSG_*` flags, e.g. `MSG_PEEK` (default 0)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(int64) :: count

        nbytes = 0
        if (len(buf) == 0) then
            call recv_ptr(me, c_null_ptr, 0_int64, flags, count, err)
            return
        end if
        call recv_ptr(me, c_loc(buf), int(len(buf), int64), flags, count, err)
        nbytes = int(count)
    end subroutine socket_recv_into_char

    subroutine socket_recv_into_bytes(me, buf, nbytes, flags, err)
        !! Receive into an existing byte buffer, without allocating (Python
        !! `socket.recv_into(buffer)`). `nbytes = 0` means end of stream (for
        !! a non-empty buffer).
        class(socket_type), intent(inout) :: me !! the socket
        integer(int8), intent(inout), target, contiguous :: buf(:) !! the buffer; `buf(1:nbytes)` receives the data
        integer, intent(out) :: nbytes !! number of bytes received
        integer, intent(in), optional :: flags !! `MSG_*` flags, e.g. `MSG_PEEK` (default 0)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(int64) :: count

        nbytes = 0
        if (size(buf) == 0) then
            call recv_ptr(me, c_null_ptr, 0_int64, flags, count, err)
            return
        end if
        call recv_ptr(me, c_loc(buf), int(size(buf), int64), flags, count, err)
        nbytes = int(count)
    end subroutine socket_recv_into_bytes

    ! ------------------------------------------------------------------
    ! recvfrom / recvfrom_into
    ! ------------------------------------------------------------------

    subroutine socket_recvfrom_char(me, data, bufsize, addr, flags, err)
        !! Receive a datagram of up to `bufsize` bytes into a new string,
        !! and the sender's address (Python `socket.recvfrom(bufsize)`).
        class(socket_type), intent(inout) :: me !! the socket
        character(len=:), allocatable, intent(out) :: data !! the received data (empty on error)
        integer, intent(in) :: bufsize !! maximum number of bytes to receive
        type(sockaddr_type), intent(out) :: addr !! the sender's address
        integer, intent(in), optional :: flags !! `MSG_*` flags, e.g. `MSG_PEEK` (default 0)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        character(len=:), allocatable, target :: buffer
        integer(int64) :: count

        data = ""
        if (bufsize < 0) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "recvfrom: bufsize must not be negative")
            return
        end if
        allocate (character(len=max(bufsize, 1)) :: buffer)
        call recvfrom_ptr(me, c_loc(buffer), int(bufsize, int64), flags, count, addr, err)
        data = buffer(1:count)
    end subroutine socket_recvfrom_char

    subroutine socket_recvfrom_bytes(me, data, bufsize, addr, flags, err)
        !! Receive a datagram of up to `bufsize` bytes into a new byte array,
        !! and the sender's address (Python `socket.recvfrom(bufsize)`).
        class(socket_type), intent(inout) :: me !! the socket
        integer(int8), allocatable, intent(out) :: data(:) !! the received data (empty on error)
        integer, intent(in) :: bufsize !! maximum number of bytes to receive
        type(sockaddr_type), intent(out) :: addr !! the sender's address
        integer, intent(in), optional :: flags !! `MSG_*` flags, e.g. `MSG_PEEK` (default 0)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(int8), allocatable, target :: buffer(:)
        integer(int64) :: count

        if (bufsize < 0) then
            allocate (data(0))
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "recvfrom: bufsize must not be negative")
            return
        end if
        allocate (buffer(max(bufsize, 1)))
        call recvfrom_ptr(me, c_loc(buffer), int(bufsize, int64), flags, count, addr, err)
        data = buffer(1:count)
    end subroutine socket_recvfrom_bytes

    subroutine socket_recvfrom_into_char(me, buf, nbytes, addr, flags, err)
        !! Receive a datagram into an existing string buffer, and the
        !! sender's address (Python `socket.recvfrom_into(buffer)`).
        class(socket_type), intent(inout) :: me !! the socket
        character(len=*), intent(inout), target :: buf !! the buffer; `buf(1:nbytes)` receives the data
        integer, intent(out) :: nbytes !! number of bytes received
        type(sockaddr_type), intent(out) :: addr !! the sender's address
        integer, intent(in), optional :: flags !! `MSG_*` flags, e.g. `MSG_PEEK` (default 0)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(int64) :: count

        nbytes = 0
        if (len(buf) == 0) then
            call recvfrom_ptr(me, c_null_ptr, 0_int64, flags, count, addr, err)
            return
        end if
        call recvfrom_ptr(me, c_loc(buf), int(len(buf), int64), flags, count, addr, err)
        nbytes = int(count)
    end subroutine socket_recvfrom_into_char

    subroutine socket_recvfrom_into_bytes(me, buf, nbytes, addr, flags, err)
        !! Receive a datagram into an existing byte buffer, and the sender's
        !! address (Python `socket.recvfrom_into(buffer)`).
        class(socket_type), intent(inout) :: me !! the socket
        integer(int8), intent(inout), target, contiguous :: buf(:) !! the buffer; `buf(1:nbytes)` receives the data
        integer, intent(out) :: nbytes !! number of bytes received
        type(sockaddr_type), intent(out) :: addr !! the sender's address
        integer, intent(in), optional :: flags !! `MSG_*` flags, e.g. `MSG_PEEK` (default 0)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(int64) :: count

        nbytes = 0
        if (size(buf) == 0) then
            call recvfrom_ptr(me, c_null_ptr, 0_int64, flags, count, addr, err)
            return
        end if
        call recvfrom_ptr(me, c_loc(buf), int(size(buf), int64), flags, count, addr, err)
        nbytes = int(count)
    end subroutine socket_recvfrom_into_bytes

end module sf_socket
