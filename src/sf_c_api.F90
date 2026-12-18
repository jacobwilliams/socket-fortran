module sf_c_api
    !! Raw C interfaces to the OS socket API, plus thin portable wrappers.
    !!
    !! This is one of only two preprocessed Fortran files in socket-fortran
    !! (the other is `sf_platform.F90`). It hides the POSIX/Winsock
    !! differences in function names, handle types, length types and error
    !! reporting. The `sf_os_*` wrappers return the raw OS error code in `rc`,
    !! or 0 on success. Mapping to portable codes is done in `sf_errors`.
    !!
    !! Policies applied here, so the layers above never see them:
    !!
    !! * calls interrupted by a signal (`EINTR`) are retried (PEP 475);
    !! * new sockets (from `socket` and `accept`) are non-inheritable
    !!   (close-on-exec), as in Python (PEP 446);
    !! * writing to a closed stream never raises `SIGPIPE`: `MSG_NOSIGNAL` on
    !!   every send (Linux, FreeBSD) or `SO_NOSIGPIPE` on every socket (macOS);
    !! * Winsock is initialized on first use (also before name resolution).

    use iso_c_binding, only: c_int, c_long, c_short, c_double, c_int16_t, c_int8_t, c_int64_t, c_intptr_t, &
                             c_size_t, c_ptr, c_loc, c_char, c_null_ptr, c_associated
    use sf_platform

    implicit none

    private

    public :: sf_os_init
    public :: sf_os_cleanup
    public :: sf_os_last_error
    public :: sf_os_socket
    public :: sf_os_close
    public :: sf_os_set_nonblocking
    public :: sf_os_query_nonblocking
    public :: sf_os_set_inheritable
    public :: sf_os_get_inheritable
    public :: sf_os_getsockopt_int
    public :: sf_os_setsockopt_int
    public :: sf_os_bind
    public :: sf_os_listen
    public :: sf_os_accept
    public :: sf_os_connect
    public :: sf_os_shutdown
    public :: sf_os_getsockname
    public :: sf_os_getpeername
    public :: sf_os_send
    public :: sf_os_recv
    public :: sf_os_sendto
    public :: sf_os_recvfrom
    public :: sf_os_getaddrinfo
    public :: sf_os_freeaddrinfo
    public :: sf_os_getnameinfo
    public :: sf_os_gethostname
    public :: sf_os_wait
    public :: sf_os_monotonic
    public :: sf_os_socketpair
    public :: sf_os_getsockopt_bytes
    public :: sf_os_setsockopt_bytes
    public :: sf_os_if_nametoindex
    public :: sf_os_if_indextoname
    public :: sf_os_unlink

    integer, parameter, public :: SF_EVENT_READ = 1 !! `sf_os_wait` event: readable (or a connection to accept)
    integer, parameter, public :: SF_EVENT_WRITE = 2 !! `sf_os_wait` event: writable (or a connect has finished)

#if defined(SF_WINDOWS)
    logical, save :: winsock_started = .false. !! true once `WSAStartup` has succeeded
    integer(c_int16_t), parameter :: WINSOCK_VERSION_2_2 = 514_c_int16_t !! `MAKEWORD(2, 2)`
    integer, parameter :: WSADATA_BYTES = 512 !! room for a `WSADATA` (408 bytes on x64)
    integer, parameter :: io_len_kind = c_int !! kind of the length argument of `send`/`recv` (`int`)
    integer, parameter :: io_ret_kind = c_int !! kind of the result of `send`/`recv` (`int`)
    integer, parameter :: hostname_len_kind = c_int !! kind of the length argument of `gethostname` (`int`)
#else
    integer, parameter :: io_len_kind = c_size_t !! kind of the length argument of `send`/`recv` (`size_t`)
    integer, parameter :: io_ret_kind = c_intptr_t !! kind of the result of `send`/`recv` (`ssize_t`)
    integer, parameter :: hostname_len_kind = c_size_t !! kind of the length argument of `gethostname` (`size_t`)
#endif

    !> Largest byte count passed to one `send`/`recv` call. Larger requests are
    !> cut to this size; the OS may transfer less anyway, so callers loop.
    integer(c_int64_t), parameter :: MAX_IO_BYTES = int(huge(0_c_int), c_int64_t)

    interface
        !! C functions of the OS socket API (libc on POSIX, `ws2_32` on Windows)
        !! and of the C shim `sf_shim.c`.

        function c_socket(domain, socktype, protocol) result(handle) bind(c, name="socket")
            !! C `socket()`: create an endpoint for communication.
            import :: c_int, sock_handle_kind
            implicit none
            integer(c_int), value :: domain !! address family, e.g. `AF_INET`
            integer(c_int), value :: socktype !! socket type, e.g. `SOCK_STREAM`
            integer(c_int), value :: protocol !! protocol number, usually 0
            integer(sock_handle_kind) :: handle !! the new socket, or `INVALID_HANDLE` on error
        end function c_socket

        function c_getsockopt(handle, level, optname, optval, optlen) result(rc) bind(c, name="getsockopt")
            !! C `getsockopt()`: read a socket option.
            import :: c_int, c_ptr, sock_handle_kind
            implicit none
            integer(sock_handle_kind), value :: handle !! the socket
            integer(c_int), value :: level !! option level, e.g. `SOL_SOCKET`
            integer(c_int), value :: optname !! option name, e.g. `SO_TYPE`
            type(c_ptr), value :: optval !! buffer that receives the value
            integer(c_int), intent(inout) :: optlen !! in: buffer size; out: value size (`socklen_t` or `int`)
            integer(c_int) :: rc !! 0 on success, -1 on error
        end function c_getsockopt

        function c_setsockopt(handle, level, optname, optval, optlen) result(rc) bind(c, name="setsockopt")
            !! C `setsockopt()`: set a socket option.
            import :: c_int, c_ptr, sock_handle_kind
            implicit none
            integer(sock_handle_kind), value :: handle !! the socket
            integer(c_int), value :: level !! option level, e.g. `SOL_SOCKET`
            integer(c_int), value :: optname !! option name, e.g. `SO_REUSEADDR`
            type(c_ptr), value :: optval !! buffer holding the new value
            integer(c_int), value :: optlen !! size of the value in bytes (`socklen_t` or `int`)
            integer(c_int) :: rc !! 0 on success, -1 on error
        end function c_setsockopt

        function c_bind(handle, addr, addrlen) result(rc) bind(c, name="bind")
            !! C `bind()`: assign a local address to a socket.
            import :: c_int, c_int8_t, sock_handle_kind
            implicit none
            integer(sock_handle_kind), value :: handle !! the socket
            integer(c_int8_t), dimension(*), intent(in) :: addr !! encoded `sockaddr`
            integer(c_int), value :: addrlen !! size of `addr` in bytes
            integer(c_int) :: rc !! 0 on success, -1 on error
        end function c_bind

        function c_listen(handle, backlog) result(rc) bind(c, name="listen")
            !! C `listen()`: mark a socket as accepting connections.
            import :: c_int, sock_handle_kind
            implicit none
            integer(sock_handle_kind), value :: handle !! the socket
            integer(c_int), value :: backlog !! maximum length of the queue of pending connections
            integer(c_int) :: rc !! 0 on success, -1 on error
        end function c_listen

        function c_accept(handle, addr, addrlen) result(conn) bind(c, name="accept")
            !! C `accept()`: accept a connection on a listening socket.
            import :: c_int, c_int8_t, sock_handle_kind
            implicit none
            integer(sock_handle_kind), value :: handle !! the listening socket
            integer(c_int8_t), dimension(*), intent(inout) :: addr !! receives the peer's `sockaddr`
            integer(c_int), intent(inout) :: addrlen !! in: size of `addr`; out: size of the peer address
            integer(sock_handle_kind) :: conn !! the connected socket, or `INVALID_HANDLE` on error
        end function c_accept

        function c_connect(handle, addr, addrlen) result(rc) bind(c, name="connect")
            !! C `connect()`: connect a socket to a remote address.
            import :: c_int, c_int8_t, sock_handle_kind
            implicit none
            integer(sock_handle_kind), value :: handle !! the socket
            integer(c_int8_t), dimension(*), intent(in) :: addr !! encoded `sockaddr` of the peer
            integer(c_int), value :: addrlen !! size of `addr` in bytes
            integer(c_int) :: rc !! 0 on success, -1 on error
        end function c_connect

        function c_shutdown(handle, how) result(rc) bind(c, name="shutdown")
            !! C `shutdown()`: shut down part of a full-duplex connection.
            import :: c_int, sock_handle_kind
            implicit none
            integer(sock_handle_kind), value :: handle !! the socket
            integer(c_int), value :: how !! `SHUT_RD`, `SHUT_WR` or `SHUT_RDWR`
            integer(c_int) :: rc !! 0 on success, -1 on error
        end function c_shutdown

        function c_getsockname(handle, addr, addrlen) result(rc) bind(c, name="getsockname")
            !! C `getsockname()`: the local address of a socket.
            import :: c_int, c_int8_t, sock_handle_kind
            implicit none
            integer(sock_handle_kind), value :: handle !! the socket
            integer(c_int8_t), dimension(*), intent(inout) :: addr !! receives the local `sockaddr`
            integer(c_int), intent(inout) :: addrlen !! in: size of `addr`; out: size of the address
            integer(c_int) :: rc !! 0 on success, -1 on error
        end function c_getsockname

        function c_getpeername(handle, addr, addrlen) result(rc) bind(c, name="getpeername")
            !! C `getpeername()`: the remote address of a connected socket.
            import :: c_int, c_int8_t, sock_handle_kind
            implicit none
            integer(sock_handle_kind), value :: handle !! the socket
            integer(c_int8_t), dimension(*), intent(inout) :: addr !! receives the peer's `sockaddr`
            integer(c_int), intent(inout) :: addrlen !! in: size of `addr`; out: size of the address
            integer(c_int) :: rc !! 0 on success, -1 on error
        end function c_getpeername

        function c_send(handle, buf, length, flags) result(n) bind(c, name="send")
            !! C `send()`: send data on a connected socket.
            import :: c_int, c_ptr, io_len_kind, io_ret_kind, sock_handle_kind
            implicit none
            integer(sock_handle_kind), value :: handle !! the socket
            type(c_ptr), value :: buf !! the data
            integer(io_len_kind), value :: length !! number of bytes to send
            integer(c_int), value :: flags !! `MSG_*` flags
            integer(io_ret_kind) :: n !! bytes sent, or -1 on error
        end function c_send

        function c_recv(handle, buf, length, flags) result(n) bind(c, name="recv")
            !! C `recv()`: receive data from a socket.
            import :: c_int, c_ptr, io_len_kind, io_ret_kind, sock_handle_kind
            implicit none
            integer(sock_handle_kind), value :: handle !! the socket
            type(c_ptr), value :: buf !! buffer that receives the data
            integer(io_len_kind), value :: length !! size of the buffer in bytes
            integer(c_int), value :: flags !! `MSG_*` flags
            integer(io_ret_kind) :: n !! bytes received (0 at end of stream), or -1 on error
        end function c_recv

        function c_sendto(handle, buf, length, flags, addr, addrlen) result(n) bind(c, name="sendto")
            !! C `sendto()`: send a datagram to an address.
            import :: c_int, c_int8_t, c_ptr, io_len_kind, io_ret_kind, sock_handle_kind
            implicit none
            integer(sock_handle_kind), value :: handle !! the socket
            type(c_ptr), value :: buf !! the data
            integer(io_len_kind), value :: length !! number of bytes to send
            integer(c_int), value :: flags !! `MSG_*` flags
            integer(c_int8_t), dimension(*), intent(in) :: addr !! encoded `sockaddr` of the destination
            integer(c_int), value :: addrlen !! size of `addr` in bytes
            integer(io_ret_kind) :: n !! bytes sent, or -1 on error
        end function c_sendto

        function c_recvfrom(handle, buf, length, flags, addr, addrlen) result(n) bind(c, name="recvfrom")
            !! C `recvfrom()`: receive a datagram and the sender's address.
            import :: c_int, c_int8_t, c_ptr, io_len_kind, io_ret_kind, sock_handle_kind
            implicit none
            integer(sock_handle_kind), value :: handle !! the socket
            type(c_ptr), value :: buf !! buffer that receives the data
            integer(io_len_kind), value :: length !! size of the buffer in bytes
            integer(c_int), value :: flags !! `MSG_*` flags
            integer(c_int8_t), dimension(*), intent(inout) :: addr !! receives the sender's `sockaddr`
            integer(c_int), intent(inout) :: addrlen !! in: size of `addr`; out: size of the address
            integer(io_ret_kind) :: n !! bytes received, or -1 on error
        end function c_recvfrom

        function c_getaddrinfo(node, service, hints, res) result(rc) bind(c, name="getaddrinfo")
            !! C `getaddrinfo()`: resolve a host and a service to socket addresses.
            import :: c_int, c_ptr, c_addrinfo_type
            implicit none
            type(c_ptr), value :: node !! host name or numeric address (C string), or null
            type(c_ptr), value :: service !! service name or port number (C string), or null
            type(c_addrinfo_type), intent(in) :: hints !! family, socket type, protocol and `AI_*` flags wanted
            type(c_ptr), intent(out) :: res !! receives the result list; free it with `freeaddrinfo`
            integer(c_int) :: rc !! 0 on success, otherwise an `EAI_*` (Winsock on Windows) code
        end function c_getaddrinfo

        subroutine c_freeaddrinfo(res) bind(c, name="freeaddrinfo")
            !! C `freeaddrinfo()`: free a list returned by `getaddrinfo`.
            import :: c_ptr
            implicit none
            type(c_ptr), value :: res !! the list to free
        end subroutine c_freeaddrinfo

        function c_getnameinfo(addr, addrlen, host, hostlen, serv, servlen, flags) result(rc) bind(c, name="getnameinfo")
            !! C `getnameinfo()`: the host and service names of a socket address.
            import :: c_int, c_int8_t, c_char
            implicit none
            integer(c_int8_t), dimension(*), intent(in) :: addr !! encoded `sockaddr`
            integer(c_int), value :: addrlen !! size of `addr` in bytes (`socklen_t`)
            character(kind=c_char), dimension(*), intent(out) :: host !! receives the host name (C string)
            integer(c_int), value :: hostlen !! size of `host` (`socklen_t`, `DWORD` on Windows)
            character(kind=c_char), dimension(*), intent(out) :: serv !! receives the service name (C string)
            integer(c_int), value :: servlen !! size of `serv` (`socklen_t`, `DWORD` on Windows)
            integer(c_int), value :: flags !! `NI_*` flags
            integer(c_int) :: rc !! 0 on success, otherwise an `EAI_*` (Winsock on Windows) code
        end function c_getnameinfo

        function c_gethostname(name, namelen) result(rc) bind(c, name="gethostname")
            !! C `gethostname()`: the standard host name of this machine.
            import :: c_int, c_char, hostname_len_kind
            implicit none
            character(kind=c_char), dimension(*), intent(out) :: name !! receives the host name (C string)
            integer(hostname_len_kind), value :: namelen !! size of `name`
            integer(c_int) :: rc !! 0 on success, -1 on error
        end function c_gethostname

#if defined(SF_WINDOWS)

        function c_wsastartup(version, wsadata) result(rc) bind(c, name="WSAStartup")
            !! Winsock `WSAStartup()`: initialize Winsock for this process.
            import :: c_int, c_int16_t, c_ptr
            implicit none
            integer(c_int16_t), value :: version !! requested version, `MAKEWORD(major, minor)`
            type(c_ptr), value :: wsadata !! receives a `WSADATA` structure
            integer(c_int) :: rc !! 0 on success, otherwise a Winsock error code
        end function c_wsastartup

        function c_wsacleanup() result(rc) bind(c, name="WSACleanup")
            !! Winsock `WSACleanup()`: release Winsock for this process.
            import :: c_int
            implicit none
            integer(c_int) :: rc !! 0 on success, -1 on error
        end function c_wsacleanup

        function c_wsagetlasterror() result(code) bind(c, name="WSAGetLastError")
            !! Winsock `WSAGetLastError()`: error code of the last failed call on this thread.
            import :: c_int
            implicit none
            integer(c_int) :: code !! the Winsock error code
        end function c_wsagetlasterror

        function c_getlasterror() result(code) bind(c, name="GetLastError")
            !! Win32 `GetLastError()`: error code of the last failed Win32 call on this thread.
            import :: c_int
            implicit none
            integer(c_int) :: code !! the Win32 error code
        end function c_getlasterror

        function c_select(nfds, readfds, writefds, exceptfds, timeout) result(n) bind(c, name="select")
            !! Winsock `select()`: wait until sockets are ready. Each set is an
            !! `fd_set` (a `u_int` count, padding, then the `SOCKET`s), or null.
            import :: c_int, c_ptr
            implicit none
            integer(c_int), value :: nfds !! ignored by Winsock
            type(c_ptr), value :: readfds !! sockets to check for reading; on return the ready ones
            type(c_ptr), value :: writefds !! sockets to check for writing; on return the ready ones
            type(c_ptr), value :: exceptfds !! sockets to check for errors (failed connects); on return those
            type(c_ptr), value :: timeout !! `struct timeval` (two `long`s), or null to wait forever
            integer(c_int) :: n !! number of ready sockets, 0 on timeout, -1 on error
        end function c_select

        subroutine c_sleep(milliseconds) bind(c, name="Sleep")
            !! Win32 `Sleep()`: suspend the thread.
            import :: c_int
            implicit none
            integer(c_int), value :: milliseconds !! time to sleep (`DWORD`)
        end subroutine c_sleep

        function c_closesocket(handle) result(rc) bind(c, name="closesocket")
            !! Winsock `closesocket()`: close a socket.
            import :: c_int, sock_handle_kind
            implicit none
            integer(sock_handle_kind), value :: handle !! the socket to close
            integer(c_int) :: rc !! 0 on success, -1 on error
        end function c_closesocket

        function c_ioctlsocket(handle, cmd, argp) result(rc) bind(c, name="ioctlsocket")
            !! Winsock `ioctlsocket()`: control the I/O mode of a socket.
            import :: c_int, c_long, sock_handle_kind
            implicit none
            integer(sock_handle_kind), value :: handle !! the socket
            integer(c_long), value :: cmd !! command, e.g. `FIONBIO`
            integer(c_long), intent(inout) :: argp !! command argument (`u_long*`)
            integer(c_int) :: rc !! 0 on success, -1 on error
        end function c_ioctlsocket

        function c_sethandleinformation(handle, mask, flags) result(ok) bind(c, name="SetHandleInformation")
            !! Win32 `SetHandleInformation()`: set properties of a handle (here: inheritance).
            import :: c_int, sock_handle_kind
            implicit none
            integer(sock_handle_kind), value :: handle !! the handle (a `SOCKET` is a `HANDLE`)
            integer(c_int), value :: mask !! flags to change, e.g. `HANDLE_FLAG_INHERIT`
            integer(c_int), value :: flags !! new values of the flags in `mask`
            integer(c_int) :: ok !! nonzero on success, 0 on error (see `GetLastError`)
        end function c_sethandleinformation

        function c_gethandleinformation(handle, flags) result(ok) bind(c, name="GetHandleInformation")
            !! Win32 `GetHandleInformation()`: read properties of a handle.
            import :: c_int, sock_handle_kind
            implicit none
            integer(sock_handle_kind), value :: handle !! the handle (a `SOCKET` is a `HANDLE`)
            integer(c_int), intent(out) :: flags !! receives the handle flags
            integer(c_int) :: ok !! nonzero on success, 0 on error (see `GetLastError`)
        end function c_gethandleinformation

#else

        function c_close(fd) result(rc) bind(c, name="close")
            !! POSIX `close()`: close a file descriptor.
            import :: c_int
            implicit none
            integer(c_int), value :: fd !! the descriptor to close
            integer(c_int) :: rc !! 0 on success, -1 on error
        end function c_close

        function c_fcntl_int(fd, cmd, arg) result(rc) bind(c, name="sf_fcntl_int")
            !! `fcntl(fd, cmd, arg)` with an `int` argument, through the C shim (`fcntl` is variadic).
            import :: c_int
            implicit none
            integer(c_int), value :: fd !! the descriptor
            integer(c_int), value :: cmd !! command, e.g. `F_SETFL`
            integer(c_int), value :: arg !! integer argument for the command
            integer(c_int) :: rc !! the `fcntl` result; -1 on error
        end function c_fcntl_int

        function c_poll(fds, nfds, timeout) result(n) bind(c, name="poll")
            !! POSIX `poll()`: wait until descriptors are ready.
            import :: c_int, c_pollfd_type, nfds_kind
            implicit none
            type(c_pollfd_type), dimension(*), intent(inout) :: fds !! descriptors and events; `revents` is set
            integer(nfds_kind), value :: nfds !! number of entries in `fds`
            integer(c_int), value :: timeout !! milliseconds, -1 to wait forever
            integer(c_int) :: n !! number of ready descriptors, 0 on timeout, -1 on error
        end function c_poll

        function c_socketpair(domain, socktype, protocol, sv) result(rc) bind(c, name="socketpair")
            !! POSIX `socketpair()`: a pair of connected sockets.
            import :: c_int
            implicit none
            integer(c_int), value :: domain !! address family, usually `AF_UNIX`
            integer(c_int), value :: socktype !! socket type, e.g. `SOCK_STREAM`
            integer(c_int), value :: protocol !! protocol number, usually 0
            integer(c_int), dimension(2), intent(out) :: sv !! the two new descriptors
            integer(c_int) :: rc !! 0 on success, -1 on error
        end function c_socketpair

        function c_errno() result(code) bind(c, name="sf_errno")
            !! Current thread's `errno`, through the C shim (`errno` is a C macro).
            import :: c_int
            implicit none
            integer(c_int) :: code !! the `errno` value
        end function c_errno

#endif

    end interface

    interface
        !! Interface names (libc on POSIX, `iphlpapi` on Windows) and file
        !! removal (libc `unlink`; `DeleteFileA` on Windows).

        function c_if_nametoindex(name) result(index) bind(c, name="if_nametoindex")
            !! C `if_nametoindex()`: the index of a network interface.
            import :: c_int, c_char
            implicit none
            character(kind=c_char), dimension(*), intent(in) :: name !! interface name (C string)
            integer(c_int) :: index !! the index (`unsigned int`), or 0 if there is no such interface
        end function c_if_nametoindex

        function c_if_indextoname(index, name) result(found) bind(c, name="if_indextoname")
            !! C `if_indextoname()`: the name of a network interface.
            import :: c_int, c_char, c_ptr
            implicit none
            integer(c_int), value :: index !! interface index (`unsigned int`)
            character(kind=c_char), dimension(*), intent(out) :: name !! receives the name; at least `IF_NAMESIZE` bytes
            type(c_ptr) :: found !! `name`, or null if there is no such interface
        end function c_if_indextoname

#if defined(SF_WINDOWS)
        function c_deletefile(path) result(ok) bind(c, name="DeleteFileA")
            !! Win32 `DeleteFileA()`: delete a file (also a Unix socket file).
            import :: c_int, c_char
            implicit none
            character(kind=c_char), dimension(*), intent(in) :: path !! the file (C string)
            integer(c_int) :: ok !! nonzero on success (`BOOL`); the error is in `GetLastError`
        end function c_deletefile
#else
        function c_unlink(path) result(rc) bind(c, name="unlink")
            !! POSIX `unlink()`: remove a directory entry (also a Unix socket file).
            import :: c_int, c_char
            implicit none
            character(kind=c_char), dimension(*), intent(in) :: path !! the file (C string)
            integer(c_int) :: rc !! 0 on success, -1 on error (see `errno`)
        end function c_unlink
#endif
    end interface

contains

    subroutine sf_os_init(rc)
        !! Initialize the OS socket layer once per process.
        !! Calls `WSAStartup(2.2)` on Windows; does nothing on POSIX.
        !! Called automatically before the first socket is created.
        !! Not thread-safe: call it (or create a socket) before starting threads.
        integer(c_int), intent(out) :: rc !! 0 on success, otherwise an OS error code

#if defined(SF_WINDOWS)
        integer(c_int8_t), dimension(WSADATA_BYTES), target :: wsadata

        rc = 0
        if (winsock_started) return
        rc = c_wsastartup(WINSOCK_VERSION_2_2, c_loc(wsadata))
        if (rc == 0) winsock_started = .true.
#else
        rc = 0
#endif
    end subroutine sf_os_init

    subroutine sf_os_cleanup(rc)
        !! Release the OS socket layer. Calls `WSACleanup` on Windows if
        !! `sf_os_init` succeeded; does nothing on POSIX.
        integer(c_int), intent(out) :: rc !! 0 on success, otherwise an OS error code

#if defined(SF_WINDOWS)
        rc = 0
        if (.not. winsock_started) return
        if (c_wsacleanup() /= 0) then
            rc = c_wsagetlasterror()
        else
            winsock_started = .false.
        end if
#else
        rc = 0
#endif
    end subroutine sf_os_cleanup

    function sf_os_last_error() result(code)
        !! The OS error code of the last failed call on this thread:
        !! `errno` on POSIX, `WSAGetLastError()` on Windows. Call it
        !! immediately after the failing call.
        integer(c_int) :: code !! the raw OS error code

#if defined(SF_WINDOWS)
        code = c_wsagetlasterror()
#else
        code = c_errno()
#endif
    end function sf_os_last_error

    subroutine sf_os_socket(family, socktype, protocol, handle, rc)
        !! Create a socket, initializing the OS socket layer first if needed.
        !! The new socket is non-inheritable and never raises `SIGPIPE`.
        integer(c_int), intent(in) :: family !! address family, e.g. `AF_INET`
        integer(c_int), intent(in) :: socktype !! socket type, e.g. `SOCK_STREAM`
        integer(c_int), intent(in) :: protocol !! protocol number, usually 0
        integer(sock_handle_kind), intent(out) :: handle !! the new socket, or `INVALID_HANDLE` on error
        integer(c_int), intent(out) :: rc !! 0 on success, otherwise an OS error code

        handle = INVALID_HANDLE
        call sf_os_init(rc)
        if (rc /= 0) return

        handle = c_socket(family, socktype, protocol)
        if (handle == INVALID_HANDLE) then
            rc = sf_os_last_error()
            return
        end if
        call prepare_new_socket(handle, rc)
    end subroutine sf_os_socket

    subroutine prepare_new_socket(handle, rc)
        !! Apply the library's policies to a socket just returned by the OS:
        !! make it non-inheritable and, where the OS needs it, set
        !! `SO_NOSIGPIPE`. On failure the socket is closed and `handle` is
        !! set to `INVALID_HANDLE`.
        integer(sock_handle_kind), intent(inout) :: handle !! the new socket
        integer(c_int), intent(out) :: rc !! 0 on success, otherwise an OS error code

        integer(c_int) :: ignored

        call sf_os_set_inheritable(handle, .false., rc)
        if (rc == 0) then
            if (SO_NOSIGPIPE /= SF_UNSUPPORTED) call sf_os_setsockopt_int(handle, SOL_SOCKET, SO_NOSIGPIPE, 1_c_int, rc)
        end if
        if (rc /= 0) then
            call sf_os_close(handle, ignored)
            handle = INVALID_HANDLE
        end if
    end subroutine prepare_new_socket

    subroutine sf_os_close(handle, rc)
        !! Close a socket handle: `close()` on POSIX, `closesocket()` on Windows.
        !! The handle is released even when an error is reported, so this is
        !! never retried (retrying `close` after `EINTR` is unsafe on Linux).
        integer(sock_handle_kind), intent(in) :: handle !! the socket to close
        integer(c_int), intent(out) :: rc !! 0 on success, otherwise an OS error code

        integer(c_int) :: status

#if defined(SF_WINDOWS)
        status = c_closesocket(handle)
#else
        status = c_close(handle)
#endif
        if (status /= 0) then
            rc = sf_os_last_error()
        else
            rc = 0
        end if
    end subroutine sf_os_close

    subroutine sf_os_set_nonblocking(handle, nonblocking, rc)
        !! Put the OS socket into non-blocking or blocking mode:
        !! `fcntl(O_NONBLOCK)` on POSIX, `ioctlsocket(FIONBIO)` on Windows.
        integer(sock_handle_kind), intent(in) :: handle !! the socket
        logical, intent(in) :: nonblocking !! true for non-blocking, false for blocking
        integer(c_int), intent(out) :: rc !! 0 on success, otherwise an OS error code

#if defined(SF_WINDOWS)
        integer(c_long) :: mode

        mode = 0_c_long
        if (nonblocking) mode = 1_c_long
        if (c_ioctlsocket(handle, FIONBIO, mode) /= 0) then
            rc = sf_os_last_error()
        else
            rc = 0
        end if
#else
        integer(c_int) :: flags

        flags = c_fcntl_int(handle, F_GETFL, 0_c_int)
        if (flags == -1) then
            rc = sf_os_last_error()
            return
        end if
        if (nonblocking) then
            flags = ior(flags, O_NONBLOCK)
        else
            flags = iand(flags, not(O_NONBLOCK))
        end if
        if (c_fcntl_int(handle, F_SETFL, flags) == -1) then
            rc = sf_os_last_error()
        else
            rc = 0
        end if
#endif
    end subroutine sf_os_set_nonblocking

    subroutine sf_os_query_nonblocking(handle, nonblocking, supported, rc)
        !! Ask the OS whether a socket is in non-blocking mode. Windows cannot
        !! report this, so there `supported` is false and `nonblocking` is false.
        integer(sock_handle_kind), intent(in) :: handle !! the socket
        logical, intent(out) :: nonblocking !! true if the socket is non-blocking
        logical, intent(out) :: supported !! false if the OS cannot report the mode
        integer(c_int), intent(out) :: rc !! 0 on success, otherwise an OS error code

#if defined(SF_WINDOWS)
        if (handle == INVALID_HANDLE) continue ! the handle is not needed on Windows
        nonblocking = .false.
        supported = .false.
        rc = 0
#else
        integer(c_int) :: flags

        supported = .true.
        nonblocking = .false.
        flags = c_fcntl_int(handle, F_GETFL, 0_c_int)
        if (flags == -1) then
            rc = sf_os_last_error()
        else
            nonblocking = iand(flags, O_NONBLOCK) /= 0
            rc = 0
        end if
#endif
    end subroutine sf_os_query_nonblocking

    subroutine sf_os_set_inheritable(handle, inheritable, rc)
        !! Make a socket inheritable by child processes or not:
        !! `FD_CLOEXEC` on POSIX, `HANDLE_FLAG_INHERIT` on Windows.
        integer(sock_handle_kind), intent(in) :: handle !! the socket
        logical, intent(in) :: inheritable !! true to let child processes inherit the socket
        integer(c_int), intent(out) :: rc !! 0 on success, otherwise an OS error code

#if defined(SF_WINDOWS)
        integer(c_int) :: flags

        flags = 0
        if (inheritable) flags = HANDLE_FLAG_INHERIT
        if (c_sethandleinformation(handle, HANDLE_FLAG_INHERIT, flags) == 0) then
            rc = c_getlasterror()
        else
            rc = 0
        end if
#else
        integer(c_int) :: flags

        flags = c_fcntl_int(handle, F_GETFD, 0_c_int)
        if (flags == -1) then
            rc = sf_os_last_error()
            return
        end if
        if (inheritable) then
            flags = iand(flags, not(FD_CLOEXEC))
        else
            flags = ior(flags, FD_CLOEXEC)
        end if
        if (c_fcntl_int(handle, F_SETFD, flags) == -1) then
            rc = sf_os_last_error()
        else
            rc = 0
        end if
#endif
    end subroutine sf_os_set_inheritable

    subroutine sf_os_get_inheritable(handle, inheritable, rc)
        !! Ask whether child processes would inherit a socket.
        integer(sock_handle_kind), intent(in) :: handle !! the socket
        logical, intent(out) :: inheritable !! true if child processes inherit the socket
        integer(c_int), intent(out) :: rc !! 0 on success, otherwise an OS error code

        integer(c_int) :: flags

        inheritable = .false.
#if defined(SF_WINDOWS)
        if (c_gethandleinformation(handle, flags) == 0) then
            rc = c_getlasterror()
        else
            inheritable = iand(flags, HANDLE_FLAG_INHERIT) /= 0
            rc = 0
        end if
#else
        flags = c_fcntl_int(handle, F_GETFD, 0_c_int)
        if (flags == -1) then
            rc = sf_os_last_error()
        else
            inheritable = iand(flags, FD_CLOEXEC) == 0
            rc = 0
        end if
#endif
    end subroutine sf_os_get_inheritable

    subroutine sf_os_getsockopt_int(handle, level, optname, value, rc)
        !! Read an integer-valued socket option.
        integer(sock_handle_kind), intent(in) :: handle !! the socket
        integer(c_int), intent(in) :: level !! option level, e.g. `SOL_SOCKET`
        integer(c_int), intent(in) :: optname !! option name, e.g. `SO_TYPE`
        integer(c_int), intent(out) :: value !! the option value
        integer(c_int), intent(out) :: rc !! 0 on success, otherwise an OS error code

        integer(c_int), target :: buffer
        integer(c_int) :: length

        buffer = 0
        length = int(storage_size(buffer) / 8, c_int)
        if (c_getsockopt(handle, level, optname, c_loc(buffer), length) /= 0) then
            rc = sf_os_last_error()
            value = 0
        else
            rc = 0
            value = buffer
            ! some BSD options (e.g. IP_MULTICAST_TTL) may answer with one byte
            if (length == 1) value = iand(int(transfer(buffer, 0_c_int8_t), c_int), 255_c_int)
        end if
    end subroutine sf_os_getsockopt_int

    subroutine sf_os_getsockopt_bytes(handle, level, optname, buffer, length, rc)
        !! Read a socket option into a byte buffer (structures such as
        !! `struct linger`).
        integer(sock_handle_kind), intent(in) :: handle !! the socket
        integer(c_int), intent(in) :: level !! option level, e.g. `SOL_SOCKET`
        integer(c_int), intent(in) :: optname !! option name, e.g. `SO_LINGER`
        integer(c_int8_t), intent(inout), target :: buffer(:) !! receives the value
        integer(c_int), intent(out) :: length !! number of bytes the OS wrote (0 on error)
        integer(c_int), intent(out) :: rc !! 0 on success, otherwise an OS error code

        length = int(size(buffer), c_int)
        if (size(buffer) == 0) then
            rc = OS_EINVAL
            length = 0
            return
        end if
        if (c_getsockopt(handle, level, optname, c_loc(buffer), length) /= 0) then
            rc = sf_os_last_error()
            length = 0
        else
            rc = 0
            length = max(0_c_int, min(length, int(size(buffer), c_int)))
        end if
    end subroutine sf_os_getsockopt_bytes

    subroutine sf_os_setsockopt_bytes(handle, level, optname, buffer, rc)
        !! Set a socket option from a byte buffer (structures such as
        !! `struct ip_mreq`).
        integer(sock_handle_kind), intent(in) :: handle !! the socket
        integer(c_int), intent(in) :: level !! option level, e.g. `IPPROTO_IP`
        integer(c_int), intent(in) :: optname !! option name, e.g. `IP_ADD_MEMBERSHIP`
        integer(c_int8_t), intent(in), target :: buffer(:) !! the value, as the C structure's bytes
        integer(c_int), intent(out) :: rc !! 0 on success, otherwise an OS error code

        type(c_ptr) :: value

        value = c_null_ptr
        if (size(buffer) > 0) value = c_loc(buffer)
        if (c_setsockopt(handle, level, optname, value, int(size(buffer), c_int)) /= 0) then
            rc = sf_os_last_error()
        else
            rc = 0
        end if
    end subroutine sf_os_setsockopt_bytes

    subroutine sf_os_if_nametoindex(name, index, rc)
        !! The index of the network interface called `name` (0 if none).
        character(kind=c_char, len=*), intent(in) :: name !! the interface name, NUL-terminated
        integer(c_int64_t), intent(out) :: index !! the index, 0 if there is no such interface
        integer(c_int), intent(out) :: rc !! 0 on success, otherwise an OS error code

        call sf_os_init(rc)
        index = 0
        if (rc /= 0) return
        ! an `unsigned int`: reinterpret the bits as unsigned
        index = iand(int(c_if_nametoindex(name), c_int64_t), 4294967295_c_int64_t)
    end subroutine sf_os_if_nametoindex

    subroutine sf_os_if_indextoname(index, name, found, rc)
        !! The name of the network interface with index `index`.
        integer(c_int64_t), intent(in) :: index !! the index, 1 to 2**32-1
        character(kind=c_char, len=*), intent(out) :: name !! receives the name, NUL-terminated (`IF_NAMESIZE` bytes or more)
        logical, intent(out) :: found !! false if there is no such interface
        integer(c_int), intent(out) :: rc !! 0 on success (even if not found), otherwise an OS error code

        integer(c_int64_t) :: low32

        name = ""
        found = .false.
        call sf_os_init(rc)
        if (rc /= 0) return
        low32 = iand(index, 4294967295_c_int64_t)
        if (low32 > 2147483647_c_int64_t) low32 = low32 - 4294967296_c_int64_t
        found = c_associated(c_if_indextoname(int(low32, c_int), name))
    end subroutine sf_os_if_indextoname

    subroutine sf_os_unlink(path, rc)
        !! Remove a file, such as a Unix socket's path.
        character(kind=c_char, len=*), intent(in) :: path !! the file, NUL-terminated
        integer(c_int), intent(out) :: rc !! 0 on success, otherwise an OS error code (`OS_ENOENT` if missing)

#if defined(SF_WINDOWS)
        if (c_deletefile(path) == 0) then
            rc = c_getlasterror()
            if (rc == 3) rc = OS_ENOENT ! ERROR_PATH_NOT_FOUND
        else
            rc = 0
        end if
#else
        if (c_unlink(path) /= 0) then
            rc = sf_os_last_error()
        else
            rc = 0
        end if
#endif
    end subroutine sf_os_unlink

    subroutine sf_os_setsockopt_int(handle, level, optname, value, rc)
        !! Set an integer-valued socket option.
        integer(sock_handle_kind), intent(in) :: handle !! the socket
        integer(c_int), intent(in) :: level !! option level, e.g. `SOL_SOCKET`
        integer(c_int), intent(in) :: optname !! option name, e.g. `SO_REUSEADDR`
        integer(c_int), intent(in) :: value !! the new option value
        integer(c_int), intent(out) :: rc !! 0 on success, otherwise an OS error code

        integer(c_int), target :: buffer

        buffer = value
        if (c_setsockopt(handle, level, optname, c_loc(buffer), int(storage_size(buffer) / 8, c_int)) /= 0) then
            rc = sf_os_last_error()
        else
            rc = 0
        end if
    end subroutine sf_os_setsockopt_int

    subroutine sf_os_bind(handle, addr, addrlen, rc)
        !! Bind a socket to a local address.
        integer(sock_handle_kind), intent(in) :: handle !! the socket
        integer(c_int8_t), dimension(*), intent(in) :: addr !! encoded `sockaddr`
        integer(c_int), intent(in) :: addrlen !! size of `addr` in bytes
        integer(c_int), intent(out) :: rc !! 0 on success, otherwise an OS error code

        if (c_bind(handle, addr, addrlen) /= 0) then
            rc = sf_os_last_error()
        else
            rc = 0
        end if
    end subroutine sf_os_bind

    subroutine sf_os_listen(handle, backlog, rc)
        !! Start listening for connections.
        integer(sock_handle_kind), intent(in) :: handle !! the socket
        integer(c_int), intent(in) :: backlog !! maximum length of the queue of pending connections
        integer(c_int), intent(out) :: rc !! 0 on success, otherwise an OS error code

        if (c_listen(handle, backlog) /= 0) then
            rc = sf_os_last_error()
        else
            rc = 0
        end if
    end subroutine sf_os_listen

    subroutine sf_os_accept(handle, addr, addrlen, conn, rc)
        !! Accept a connection, retrying after `EINTR`. The new socket is
        !! non-inheritable and never raises `SIGPIPE`.
        integer(sock_handle_kind), intent(in) :: handle !! the listening socket
        integer(c_int8_t), dimension(*), intent(inout) :: addr !! receives the peer's `sockaddr`
        integer(c_int), intent(inout) :: addrlen !! in: size of `addr`; out: size of the peer address
        integer(sock_handle_kind), intent(out) :: conn !! the connected socket, or `INVALID_HANDLE` on error
        integer(c_int), intent(out) :: rc !! 0 on success, otherwise an OS error code

        integer(c_int) :: capacity

        capacity = addrlen
        do
            addrlen = capacity
            conn = c_accept(handle, addr, addrlen)
            if (conn /= INVALID_HANDLE) exit
            rc = sf_os_last_error()
            if (rc /= OS_EINTR) return
        end do
        call prepare_new_socket(conn, rc)
    end subroutine sf_os_accept

    subroutine sf_os_connect(handle, addr, addrlen, rc)
        !! One `connect` attempt. It is not retried here: after `EINTR`, and
        !! for a non-blocking socket (`EINPROGRESS`, or `WSAEWOULDBLOCK` on
        !! Windows), the OS goes on connecting in the background, and the
        !! caller waits for the result with `sf_os_wait` and `SO_ERROR`.
        integer(sock_handle_kind), intent(in) :: handle !! the socket
        integer(c_int8_t), dimension(*), intent(in) :: addr !! encoded `sockaddr` of the peer
        integer(c_int), intent(in) :: addrlen !! size of `addr` in bytes
        integer(c_int), intent(out) :: rc !! 0 on success, otherwise an OS error code

        if (c_connect(handle, addr, addrlen) == 0) then
            rc = 0
        else
            rc = sf_os_last_error()
        end if
    end subroutine sf_os_connect

    subroutine sf_os_shutdown(handle, how, rc)
        !! Shut down the receiving and/or sending side of a connection.
        integer(sock_handle_kind), intent(in) :: handle !! the socket
        integer(c_int), intent(in) :: how !! `SHUT_RD`, `SHUT_WR` or `SHUT_RDWR`
        integer(c_int), intent(out) :: rc !! 0 on success, otherwise an OS error code

        if (c_shutdown(handle, how) /= 0) then
            rc = sf_os_last_error()
        else
            rc = 0
        end if
    end subroutine sf_os_shutdown

    subroutine sf_os_getsockname(handle, addr, addrlen, rc)
        !! The local address of a socket.
        integer(sock_handle_kind), intent(in) :: handle !! the socket
        integer(c_int8_t), dimension(*), intent(inout) :: addr !! receives the local `sockaddr`
        integer(c_int), intent(inout) :: addrlen !! in: size of `addr`; out: size of the address
        integer(c_int), intent(out) :: rc !! 0 on success, otherwise an OS error code

        if (c_getsockname(handle, addr, addrlen) /= 0) then
            rc = sf_os_last_error()
        else
            rc = 0
        end if
    end subroutine sf_os_getsockname

    subroutine sf_os_getpeername(handle, addr, addrlen, rc)
        !! The remote address of a connected socket.
        integer(sock_handle_kind), intent(in) :: handle !! the socket
        integer(c_int8_t), dimension(*), intent(inout) :: addr !! receives the peer's `sockaddr`
        integer(c_int), intent(inout) :: addrlen !! in: size of `addr`; out: size of the address
        integer(c_int), intent(out) :: rc !! 0 on success, otherwise an OS error code

        if (c_getpeername(handle, addr, addrlen) /= 0) then
            rc = sf_os_last_error()
        else
            rc = 0
        end if
    end subroutine sf_os_getpeername

    subroutine sf_os_send(handle, buf, nbytes, flags, nsent, rc)
        !! Send data on a connected socket, retrying after `EINTR`. At most
        !! `MAX_IO_BYTES` are passed to the OS; `nsent` may be less than
        !! `nbytes`.
        integer(sock_handle_kind), intent(in) :: handle !! the socket
        type(c_ptr), intent(in) :: buf !! the data
        integer(c_int64_t), intent(in) :: nbytes !! number of bytes to send
        integer(c_int), intent(in) :: flags !! `MSG_*` flags
        integer(c_int64_t), intent(out) :: nsent !! bytes sent (0 on error)
        integer(c_int), intent(out) :: rc !! 0 on success, otherwise an OS error code

        integer(io_ret_kind) :: n

        nsent = 0
        do
            n = c_send(handle, buf, int(min(nbytes, MAX_IO_BYTES), io_len_kind), ior(flags, SF_SEND_FLAGS))
            if (n >= 0) then
                nsent = int(n, c_int64_t)
                rc = 0
                return
            end if
            rc = sf_os_last_error()
            if (rc /= OS_EINTR) return
        end do
    end subroutine sf_os_send

    subroutine sf_os_recv(handle, buf, nbytes, flags, nread, rc)
        !! Receive data, retrying after `EINTR`. `nread` is 0 at the end of
        !! a stream.
        integer(sock_handle_kind), intent(in) :: handle !! the socket
        type(c_ptr), intent(in) :: buf !! buffer that receives the data
        integer(c_int64_t), intent(in) :: nbytes !! size of the buffer in bytes
        integer(c_int), intent(in) :: flags !! `MSG_*` flags
        integer(c_int64_t), intent(out) :: nread !! bytes received (0 on error or end of stream)
        integer(c_int), intent(out) :: rc !! 0 on success, otherwise an OS error code

        integer(io_ret_kind) :: n

        nread = 0
        do
            n = c_recv(handle, buf, int(min(nbytes, MAX_IO_BYTES), io_len_kind), flags)
            if (n >= 0) then
                nread = int(n, c_int64_t)
                rc = 0
                return
            end if
            rc = sf_os_last_error()
            if (rc /= OS_EINTR) return
        end do
    end subroutine sf_os_recv

    subroutine sf_os_sendto(handle, buf, nbytes, flags, addr, addrlen, nsent, rc)
        !! Send a datagram to an address, retrying after `EINTR`.
        integer(sock_handle_kind), intent(in) :: handle !! the socket
        type(c_ptr), intent(in) :: buf !! the data
        integer(c_int64_t), intent(in) :: nbytes !! number of bytes to send
        integer(c_int), intent(in) :: flags !! `MSG_*` flags
        integer(c_int8_t), dimension(*), intent(in) :: addr !! encoded `sockaddr` of the destination
        integer(c_int), intent(in) :: addrlen !! size of `addr` in bytes
        integer(c_int64_t), intent(out) :: nsent !! bytes sent (0 on error)
        integer(c_int), intent(out) :: rc !! 0 on success, otherwise an OS error code

        integer(io_ret_kind) :: n

        nsent = 0
        do
            n = c_sendto(handle, buf, int(min(nbytes, MAX_IO_BYTES), io_len_kind), ior(flags, SF_SEND_FLAGS), &
                         addr, addrlen)
            if (n >= 0) then
                nsent = int(n, c_int64_t)
                rc = 0
                return
            end if
            rc = sf_os_last_error()
            if (rc /= OS_EINTR) return
        end do
    end subroutine sf_os_sendto

    subroutine sf_os_recvfrom(handle, buf, nbytes, flags, addr, addrlen, nread, rc)
        !! Receive a datagram and the sender's address, retrying after `EINTR`.
        integer(sock_handle_kind), intent(in) :: handle !! the socket
        type(c_ptr), intent(in) :: buf !! buffer that receives the data
        integer(c_int64_t), intent(in) :: nbytes !! size of the buffer in bytes
        integer(c_int), intent(in) :: flags !! `MSG_*` flags
        integer(c_int8_t), dimension(*), intent(inout) :: addr !! receives the sender's `sockaddr`
        integer(c_int), intent(inout) :: addrlen !! in: size of `addr`; out: size of the address
        integer(c_int64_t), intent(out) :: nread !! bytes received (0 on error)
        integer(c_int), intent(out) :: rc !! 0 on success, otherwise an OS error code

        integer(io_ret_kind) :: n
        integer(c_int) :: capacity

        nread = 0
        capacity = addrlen
        do
            addrlen = capacity
            n = c_recvfrom(handle, buf, int(min(nbytes, MAX_IO_BYTES), io_len_kind), flags, addr, addrlen)
            if (n >= 0) then
                nread = int(n, c_int64_t)
                rc = 0
                return
            end if
            rc = sf_os_last_error()
            if (rc /= OS_EINTR) return
        end do
    end subroutine sf_os_recvfrom

    subroutine sf_os_getaddrinfo(node, service, hints, res, rc, system_rc)
        !! Resolve a host and a service (`getaddrinfo`), initializing the OS
        !! socket layer first if needed. On success `res` is the head of a C
        !! list that must be freed with `sf_os_freeaddrinfo`.
        type(c_ptr), intent(in) :: node !! host (C string), or null
        type(c_ptr), intent(in) :: service !! service or port (C string), or null
        type(c_addrinfo_type), intent(in) :: hints !! family, socket type, protocol and flags wanted
        type(c_ptr), intent(out) :: res !! the result list (null on error)
        integer(c_int), intent(out) :: rc !! 0, an `EAI_*` code, or (Windows) a Winsock code
        integer(c_int), intent(out) :: system_rc !! for `EAI_SYSTEM`: the OS error code; otherwise 0

        res = c_null_ptr
        system_rc = 0
        call sf_os_init(rc)
        if (rc /= 0) return
        rc = c_getaddrinfo(node, service, hints, res)
        if (rc /= 0) then
            res = c_null_ptr
            if (rc == OS_EAI_SYSTEM) system_rc = sf_os_last_error()
        end if
    end subroutine sf_os_getaddrinfo

    subroutine sf_os_freeaddrinfo(res)
        !! Free a list returned by `sf_os_getaddrinfo` (a null list is ignored).
        type(c_ptr), intent(in) :: res !! the list to free

        if (c_associated(res)) call c_freeaddrinfo(res)
    end subroutine sf_os_freeaddrinfo

    subroutine sf_os_getnameinfo(addr, addrlen, host, service, flags, rc, system_rc)
        !! The host and service names of a socket address (`getnameinfo`),
        !! initializing the OS socket layer first if needed.
        integer(c_int8_t), dimension(*), intent(in) :: addr !! encoded `sockaddr`
        integer(c_int), intent(in) :: addrlen !! size of `addr` in bytes
        character(kind=c_char, len=*), intent(out) :: host !! receives the host name, NUL-terminated
        character(kind=c_char, len=*), intent(out) :: service !! receives the service name, NUL-terminated
        integer(c_int), intent(in) :: flags !! `NI_*` flags
        integer(c_int), intent(out) :: rc !! 0, an `EAI_*` code, or (Windows) a Winsock code
        integer(c_int), intent(out) :: system_rc !! for `EAI_SYSTEM`: the OS error code; otherwise 0

        host = ""
        service = ""
        system_rc = 0
        call sf_os_init(rc)
        if (rc /= 0) return
        rc = c_getnameinfo(addr, addrlen, host, int(len(host), c_int), service, int(len(service), c_int), flags)
        if (rc == OS_EAI_SYSTEM) system_rc = sf_os_last_error()
    end subroutine sf_os_getnameinfo

    subroutine sf_os_gethostname(name, rc)
        !! The standard host name of this machine (`gethostname`),
        !! initializing the OS socket layer first if needed.
        character(kind=c_char, len=*), intent(out) :: name !! receives the host name, NUL-terminated
        integer(c_int), intent(out) :: rc !! 0 on success, otherwise an OS error code

        name = ""
        call sf_os_init(rc)
        if (rc /= 0) return
        if (c_gethostname(name, int(len(name), hostname_len_kind)) /= 0) rc = sf_os_last_error()
    end subroutine sf_os_gethostname

    function sf_os_monotonic() result(seconds)
        !! A monotonic clock, in seconds from an arbitrary start, for timeouts.
        real(c_double) :: seconds !! the current time

        integer(c_int64_t) :: count
        integer(c_int64_t) :: rate

        call system_clock(count, rate)
        seconds = real(count, c_double) / real(max(rate, 1_c_int64_t), c_double)
    end function sf_os_monotonic

    subroutine sf_os_wait(handles, events, revents, timeout_ms, nready, rc)
        !! Wait until at least one socket is ready, or the timeout expires:
        !! `poll` on POSIX, `select` on Windows (where `WSAPoll` does not
        !! report failed connects before Windows 10 2004). As in Python's
        !! `selectors`, an error or hang-up counts as both readable and
        !! writable, so the next operation reports it. With no events at all
        !! this just sleeps for `timeout_ms`. `EINTR` is returned, so the
        !! caller can recompute the time left.
        integer(sock_handle_kind), intent(in) :: handles(:) !! the sockets
        integer, intent(in) :: events(:) !! wanted events of each: `SF_EVENT_READ`, `SF_EVENT_WRITE` or both
        integer, intent(out) :: revents(:) !! ready events of each (a subset of `events`)
        integer, intent(in) :: timeout_ms !! milliseconds; negative waits forever (never with no events)
        integer, intent(out) :: nready !! number of ready sockets (0 on timeout)
        integer(c_int), intent(out) :: rc !! 0 on success, otherwise an OS error code (e.g. `EINTR`)

#if defined(SF_WINDOWS)
        integer(c_intptr_t), allocatable, target :: read_set(:)
        integer(c_intptr_t), allocatable, target :: write_set(:)
        integer(c_intptr_t), allocatable, target :: except_set(:)
        integer(c_long), target :: tv(2)
        type(c_ptr) :: read_ptr
        type(c_ptr) :: write_ptr
        type(c_ptr) :: except_ptr
        type(c_ptr) :: tv_ptr
        integer :: nread
        integer :: nwrite
        integer :: i
        integer :: ready

        revents = 0
        nready = 0
        rc = 0
        ! an fd_set is a u_int count and padding (FD_SET_HEADER_BYTES = 8, one
        ! 64-bit element), then the SOCKETs: sized here to fit every socket
        allocate (read_set(size(handles) + 1))
        allocate (write_set(size(handles) + 1))
        read_set = 0
        write_set = 0
        nread = 0
        nwrite = 0
        do i = 1, size(handles)
            if (iand(events(i), SF_EVENT_READ) /= 0) then
                nread = nread + 1
                read_set(nread + 1) = handles(i)
            end if
            if (iand(events(i), SF_EVENT_WRITE) /= 0) then
                nwrite = nwrite + 1
                write_set(nwrite + 1) = handles(i)
            end if
        end do
        if (nread + nwrite == 0) then
            ! Winsock rejects select with no sockets
            if (timeout_ms > 0) call c_sleep(int(timeout_ms, c_int))
            return
        end if
        read_set(1) = nread
        write_set(1) = nwrite
        except_set = write_set ! a failed connect is reported here, not as writable
        read_ptr = c_null_ptr
        if (nread > 0) read_ptr = c_loc(read_set)
        write_ptr = c_null_ptr
        except_ptr = c_null_ptr
        if (nwrite > 0) then
            write_ptr = c_loc(write_set)
            except_ptr = c_loc(except_set)
        end if
        tv_ptr = c_null_ptr
        if (timeout_ms >= 0) then
            tv(1) = int(timeout_ms / 1000, c_long)
            tv(2) = int(mod(timeout_ms, 1000) * 1000, c_long)
            tv_ptr = c_loc(tv)
        end if
        if (c_select(0_c_int, read_ptr, write_ptr, except_ptr, tv_ptr) < 0) then
            rc = sf_os_last_error()
            return
        end if
        do i = 1, size(handles)
            ready = 0
            if (iand(events(i), SF_EVENT_READ) /= 0) then
                if (in_fd_set(read_set, handles(i))) ready = ior(ready, SF_EVENT_READ)
            end if
            if (iand(events(i), SF_EVENT_WRITE) /= 0) then
                if (in_fd_set(write_set, handles(i))) ready = ior(ready, SF_EVENT_WRITE)
                if (in_fd_set(except_set, handles(i))) ready = ior(ready, SF_EVENT_WRITE)
            end if
            revents(i) = ready
            if (ready /= 0) nready = nready + 1
        end do
#else
        type(c_pollfd_type), allocatable :: fds(:)
        integer :: i
        integer :: wanted
        integer :: got
        integer :: ready

        revents = 0
        nready = 0
        rc = 0
        allocate (fds(max(size(handles), 1)))
        do i = 1, size(handles)
            fds(i)%fd = handles(i)
            wanted = 0
            if (iand(events(i), SF_EVENT_READ) /= 0) wanted = ior(wanted, POLLIN)
            if (iand(events(i), SF_EVENT_WRITE) /= 0) wanted = ior(wanted, POLLOUT)
            fds(i)%events = int(wanted, c_short)
        end do
        if (c_poll(fds, int(size(handles), nfds_kind), int(timeout_ms, c_int)) < 0) then
            rc = sf_os_last_error()
            return
        end if
        do i = 1, size(handles)
            got = int(fds(i)%revents)
            ready = 0
            if (got /= 0) then
                ! as Python's selectors: anything but POLLOUT wakes readers,
                ! anything but POLLIN wakes writers (errors and hang-ups both)
                if (iand(got, not(POLLOUT)) /= 0) ready = ior(ready, SF_EVENT_READ)
                if (iand(got, not(POLLIN)) /= 0) ready = ior(ready, SF_EVENT_WRITE)
            end if
            revents(i) = iand(ready, events(i))
            if (revents(i) /= 0) nready = nready + 1
        end do
#endif
    end subroutine sf_os_wait

#if defined(SF_WINDOWS)
    pure function in_fd_set(set, handle) result(found)
        !! True if `handle` is in a Winsock `fd_set` returned by `select`.
        integer(c_intptr_t), intent(in) :: set(:) !! the set: count (low 32 bits of element 1), then sockets
        integer(sock_handle_kind), intent(in) :: handle !! the socket to look for
        logical :: found !! true if the socket is in the set

        integer :: nset

        nset = int(iand(set(1), 4294967295_c_intptr_t))
        nset = min(nset, size(set) - 1)
        found = any(set(2:nset + 1) == handle)
    end function in_fd_set
#endif

    subroutine sf_os_socketpair(family, socktype, protocol, first, second, rc)
        !! A pair of connected sockets (`socketpair`, POSIX only), both
        !! non-inheritable and never raising `SIGPIPE`. On Windows this
        !! reports `EAFNOSUPPORT`; `socketpair` in `sf_helpers` emulates it.
        integer(c_int), intent(in) :: family !! address family, usually `AF_UNIX`
        integer(c_int), intent(in) :: socktype !! socket type, e.g. `SOCK_STREAM`
        integer(c_int), intent(in) :: protocol !! protocol number, usually 0
        integer(sock_handle_kind), intent(out) :: first !! one end, or `INVALID_HANDLE` on error
        integer(sock_handle_kind), intent(out) :: second !! the other end, or `INVALID_HANDLE` on error
        integer(c_int), intent(out) :: rc !! 0 on success, otherwise an OS error code

#if defined(SF_WINDOWS)
        if (family == socktype) continue ! the arguments are not used on Windows
        if (protocol == 0) continue
        first = INVALID_HANDLE
        second = INVALID_HANDLE
        rc = OS_EAFNOSUPPORT
#else
        integer(c_int) :: sv(2)
        integer(c_int) :: ignored

        first = INVALID_HANDLE
        second = INVALID_HANDLE
        if (c_socketpair(family, socktype, protocol, sv) /= 0) then
            rc = sf_os_last_error()
            return
        end if
        first = sv(1)
        second = sv(2)
        call prepare_new_socket(first, rc)
        if (rc == 0) call prepare_new_socket(second, rc)
        if (rc /= 0) then
            if (first /= INVALID_HANDLE) call sf_os_close(first, ignored)
            if (second /= INVALID_HANDLE) call sf_os_close(second, ignored)
            first = INVALID_HANDLE
            second = INVALID_HANDLE
        end if
#endif
    end subroutine sf_os_socketpair

end module sf_c_api
