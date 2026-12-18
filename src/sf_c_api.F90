module sf_c_api
    !! Raw C interfaces to the OS socket API, plus thin portable wrappers.
    !!
    !! This is one of only two preprocessed Fortran files in socket-fortran
    !! (the other is `sf_platform.F90`). It hides the POSIX/Winsock
    !! differences in function names, handle types and error reporting. The
    !! wrappers return the raw OS error code in `rc`, or 0 on success.
    !! Mapping to portable codes is done in `sf_errors`.

    use iso_c_binding, only: c_int, c_long, c_int16_t, c_int8_t, c_ptr, c_loc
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
    public :: sf_os_getsockopt_int
    public :: sf_os_setsockopt_int

#if defined(SF_WINDOWS)
    logical, save :: winsock_started = .false. !! true once `WSAStartup` has succeeded
    integer(c_int16_t), parameter :: WINSOCK_VERSION_2_2 = 514_c_int16_t !! `MAKEWORD(2, 2)`
    integer, parameter :: WSADATA_BYTES = 512 !! room for a `WSADATA` (408 bytes on x64)
#endif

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

        function c_errno() result(code) bind(c, name="sf_errno")
            !! Current thread's `errno`, through the C shim (`errno` is a C macro).
            import :: c_int
            implicit none
            integer(c_int) :: code !! the `errno` value
        end function c_errno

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
        else
            rc = 0
        end if
    end subroutine sf_os_socket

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
        end if
    end subroutine sf_os_getsockopt_int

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

end module sf_c_api
