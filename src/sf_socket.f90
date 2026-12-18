module sf_socket
    !! The `socket_type` derived type and its core operations.
    !!
    !! Phase 0 provides creation and closing only. Binding, connecting and
    !! I/O follow in Phase 1 (see plan.md).

    use iso_c_binding, only: c_int
    use sf_kinds, only: dp, int64
    use sf_platform, only: sock_handle_kind, INVALID_HANDLE
    use sf_c_api, only: sf_os_socket, sf_os_close
    use sf_errors, only: socket_error_type, sf_raise, sf_raise_os, SF_EINVAL, SF_KIND_INVALID_ARG

    implicit none

    private

    real(dp), parameter, public :: SF_BLOCKING = -1.0_dp !! timeout value meaning "block forever" (Python `None`)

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
    end type socket_type

    public :: socket

contains

    subroutine socket(sock, family, socktype, proto, err)
        !! Create a new socket (Python `socket.socket(family, type, proto)`).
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
        sock%timeout = SF_BLOCKING
    end subroutine socket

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

end module sf_socket
