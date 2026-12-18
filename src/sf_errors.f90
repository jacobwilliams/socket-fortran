module sf_errors
    !! Error reporting for socket-fortran.
    !!
    !! Every procedure that can fail takes an optional
    !! `type(socket_error_type), intent(out) :: err`. If `err` is present, it
    !! receives the error and the program continues. If it is absent, the
    !! error stops the program with a message (see `sf_raise`).
    !!
    !! `err%code` is portable: the same `SF_E*` value is reported on every OS.
    !! `err%sys_code` keeps the raw `errno` / Winsock value. The mapping is
    !! table-driven: `OS_CODES(i)` (from the platform table) maps to
    !! `PORTABLE_CODES(i)`.

    use iso_c_binding, only: c_int
    use sf_platform, only: SF_UNSUPPORTED, &
                           OS_EINTR, OS_EBADF, OS_EINVAL, OS_EWOULDBLOCK, OS_EINPROGRESS, &
                           OS_ENOTSOCK, OS_EAFNOSUPPORT, OS_ECONNREFUSED, OS_EPIPE, OS_ECONNRESET, &
                           OS_ECONNABORTED, OS_ENOTCONN, OS_EISCONN, OS_EADDRINUSE, OS_EADDRNOTAVAIL, &
                           OS_ENETUNREACH, OS_EHOSTUNREACH, OS_ETIMEDOUT, OS_EMSGSIZE, OS_EALREADY, &
                           OS_EACCES, OS_EPROTONOSUPPORT, OS_ENOPROTOOPT, OS_EOPNOTSUPP, OS_ENOTSUP, &
                           OS_EMFILE, OS_ENOBUFS, OS_ENETDOWN, OS_ENETRESET, OS_EHOSTDOWN, OS_EFAULT, &
                           OS_EDESTADDRREQ, OS_EPROTOTYPE, OS_ESOCKTNOSUPPORT, OS_ESHUTDOWN

    implicit none

    private

    ! portable error codes (err%code)
    integer, parameter, public :: SF_OK = 0 !! no error
    integer, parameter, public :: SF_EUNKNOWN = 1 !! an OS error with no portable equivalent (see `sys_code`)
    integer, parameter, public :: SF_EINTR = 2 !! interrupted system call
    integer, parameter, public :: SF_EBADF = 3 !! bad file descriptor or handle
    integer, parameter, public :: SF_EINVAL = 4 !! invalid argument
    integer, parameter, public :: SF_EWOULDBLOCK = 5 !! operation would block (non-blocking socket)
    integer, parameter, public :: SF_EINPROGRESS = 6 !! operation in progress (non-blocking connect)
    integer, parameter, public :: SF_ENOTSOCK = 7 !! the handle is not a socket
    integer, parameter, public :: SF_EAFNOSUPPORT = 8 !! address family not supported
    integer, parameter, public :: SF_ECONNREFUSED = 9 !! connection refused
    integer, parameter, public :: SF_ECLOSED = 10 !! operation on a socket that is not open
    integer, parameter, public :: SF_EPIPE = 11 !! broken pipe: the peer closed the connection
    integer, parameter, public :: SF_ECONNRESET = 12 !! connection reset by peer
    integer, parameter, public :: SF_ECONNABORTED = 13 !! connection aborted
    integer, parameter, public :: SF_ENOTCONN = 14 !! the socket is not connected
    integer, parameter, public :: SF_EISCONN = 15 !! the socket is already connected
    integer, parameter, public :: SF_EADDRINUSE = 16 !! address already in use
    integer, parameter, public :: SF_EADDRNOTAVAIL = 17 !! cannot assign the requested address
    integer, parameter, public :: SF_ENETUNREACH = 18 !! network is unreachable
    integer, parameter, public :: SF_EHOSTUNREACH = 19 !! no route to host
    integer, parameter, public :: SF_ETIMEDOUT = 20 !! connection timed out (reported by the OS)
    integer, parameter, public :: SF_EMSGSIZE = 21 !! message too long
    integer, parameter, public :: SF_EALREADY = 22 !! operation already in progress
    integer, parameter, public :: SF_EACCES = 23 !! permission denied
    integer, parameter, public :: SF_EPROTONOSUPPORT = 24 !! protocol not supported
    integer, parameter, public :: SF_ENOPROTOOPT = 25 !! protocol not available (bad socket option)
    integer, parameter, public :: SF_EOPNOTSUPP = 26 !! operation not supported on this socket
    integer, parameter, public :: SF_EMFILE = 27 !! too many open files
    integer, parameter, public :: SF_ENOBUFS = 28 !! no buffer space available
    integer, parameter, public :: SF_ENETDOWN = 29 !! network is down
    integer, parameter, public :: SF_ENETRESET = 30 !! network dropped connection on reset
    integer, parameter, public :: SF_EHOSTDOWN = 31 !! host is down
    integer, parameter, public :: SF_EFAULT = 32 !! bad address
    integer, parameter, public :: SF_EDESTADDRREQ = 33 !! destination address required
    integer, parameter, public :: SF_EPROTOTYPE = 34 !! protocol wrong type for socket
    integer, parameter, public :: SF_ESOCKTNOSUPPORT = 35 !! socket type not supported
    integer, parameter, public :: SF_ESHUTDOWN = 36 !! cannot send after socket shutdown
    integer, parameter, public :: SF_ENOTSUP = 37 !! feature or constant not supported on this platform
    integer, parameter, public :: SF_LAST_CODE = 37 !! highest portable error code

    ! error categories (err%kind)
    integer, parameter, public :: SF_KIND_NONE = 0 !! no error
    integer, parameter, public :: SF_KIND_OS = 1 !! error reported by the OS socket API
    integer, parameter, public :: SF_KIND_GAI = 2 !! name-resolution (`getaddrinfo`) error
    integer, parameter, public :: SF_KIND_TIMEOUT = 3 !! the operation timed out
    integer, parameter, public :: SF_KIND_CLOSED = 4 !! the socket is not open
    integer, parameter, public :: SF_KIND_INVALID_ARG = 5 !! an argument was rejected before calling the OS

    !> Short name of each portable code, without the `SF_` prefix (index = code).
    character(len=*), parameter :: CODE_NAMES(0:SF_LAST_CODE) = &
                                   [character(len=15) :: &
                                    "OK", "EUNKNOWN", "EINTR", "EBADF", "EINVAL", &
                                    "EWOULDBLOCK", "EINPROGRESS", "ENOTSOCK", "EAFNOSUPPORT", "ECONNREFUSED", &
                                    "ECLOSED", "EPIPE", "ECONNRESET", "ECONNABORTED", "ENOTCONN", &
                                    "EISCONN", "EADDRINUSE", "EADDRNOTAVAIL", "ENETUNREACH", "EHOSTUNREACH", &
                                    "ETIMEDOUT", "EMSGSIZE", "EALREADY", "EACCES", "EPROTONOSUPPORT", &
                                    "ENOPROTOOPT", "EOPNOTSUPP", "EMFILE", "ENOBUFS", "ENETDOWN", &
                                    "ENETRESET", "EHOSTDOWN", "EFAULT", "EDESTADDRREQ", "EPROTOTYPE", &
                                    "ESOCKTNOSUPPORT", "ESHUTDOWN", "ENOTSUP"]

    !> Description of each portable code (index = code). The same text on every OS.
    character(len=*), parameter :: CODE_TEXTS(0:SF_LAST_CODE) = &
                                   [character(len=36) :: &
                                    "Success", "Unknown error", &
                                    "Interrupted system call", "Bad file descriptor", &
                                    "Invalid argument", "Operation would block", &
                                    "Operation now in progress", "Not a socket", &
                                    "Address family not supported", "Connection refused", &
                                    "Socket is closed", "Broken pipe", &
                                    "Connection reset by peer", "Connection aborted", &
                                    "Socket is not connected", "Socket is already connected", &
                                    "Address already in use", "Cannot assign requested address", &
                                    "Network is unreachable", "No route to host", &
                                    "Connection timed out", "Message too long", &
                                    "Operation already in progress", "Permission denied", &
                                    "Protocol not supported", "Protocol not available", &
                                    "Operation not supported", "Too many open files", &
                                    "No buffer space available", "Network is down", &
                                    "Network dropped connection on reset", "Host is down", &
                                    "Bad address", "Destination address required", &
                                    "Protocol wrong type for socket", "Socket type not supported", &
                                    "Cannot send after socket shutdown", "Not supported on this platform"]

    !> OS error codes, in the same order as `PORTABLE_CODES`. Entries equal to
    !> `SF_UNSUPPORTED` do not exist on this OS and never match.
    integer(c_int), parameter :: OS_CODES(*) = [ &
                                 OS_EINTR, OS_EBADF, OS_EINVAL, OS_EWOULDBLOCK, OS_EINPROGRESS, OS_ENOTSOCK, &
                                 OS_EAFNOSUPPORT, OS_ECONNREFUSED, OS_EPIPE, OS_ECONNRESET, OS_ECONNABORTED, &
                                 OS_ENOTCONN, OS_EISCONN, OS_EADDRINUSE, OS_EADDRNOTAVAIL, OS_ENETUNREACH, &
                                 OS_EHOSTUNREACH, OS_ETIMEDOUT, OS_EMSGSIZE, OS_EALREADY, OS_EACCES, &
                                 OS_EPROTONOSUPPORT, OS_ENOPROTOOPT, OS_EOPNOTSUPP, OS_ENOTSUP, OS_EMFILE, &
                                 OS_ENOBUFS, OS_ENETDOWN, OS_ENETRESET, OS_EHOSTDOWN, OS_EFAULT, &
                                 OS_EDESTADDRREQ, OS_EPROTOTYPE, OS_ESOCKTNOSUPPORT, OS_ESHUTDOWN]

    !> Portable code for each entry of `OS_CODES`.
    integer, parameter :: PORTABLE_CODES(*) = [ &
                          SF_EINTR, SF_EBADF, SF_EINVAL, SF_EWOULDBLOCK, SF_EINPROGRESS, SF_ENOTSOCK, &
                          SF_EAFNOSUPPORT, SF_ECONNREFUSED, SF_EPIPE, SF_ECONNRESET, SF_ECONNABORTED, &
                          SF_ENOTCONN, SF_EISCONN, SF_EADDRINUSE, SF_EADDRNOTAVAIL, SF_ENETUNREACH, &
                          SF_EHOSTUNREACH, SF_ETIMEDOUT, SF_EMSGSIZE, SF_EALREADY, SF_EACCES, &
                          SF_EPROTONOSUPPORT, SF_ENOPROTOOPT, SF_EOPNOTSUPP, SF_EOPNOTSUPP, SF_EMFILE, &
                          SF_ENOBUFS, SF_ENETDOWN, SF_ENETRESET, SF_EHOSTDOWN, SF_EFAULT, &
                          SF_EDESTADDRREQ, SF_EPROTOTYPE, SF_ESOCKTNOSUPPORT, SF_ESHUTDOWN]

    type, public :: socket_error_type
        !! Status of a socket-fortran call. Default-initialized to "no error";
        !! `message` is allocated only when there is an error.
        integer :: code = SF_OK !! portable error code, e.g. `SF_ECONNREFUSED`
        integer :: sys_code = 0 !! raw OS error code (`errno` or Winsock), 0 if none
        integer :: kind = SF_KIND_NONE !! error category, e.g. `SF_KIND_OS`
        character(len=:), allocatable :: message !! human-readable description of the error
    contains
        procedure :: ok => error_ok !! true if no error occurred
        procedure :: is_timeout => error_is_timeout !! true if the operation timed out
        procedure :: is_would_block => error_is_would_block !! true if a non-blocking operation would block
        procedure :: is_closed => error_is_closed !! true if the socket was not open
    end type socket_error_type

    public :: socket_error_name
    public :: socket_error_text
    public :: sf_raise
    public :: sf_raise_os
    public :: sf_forward
    public :: sf_map_os_error
    public :: sf_os_code_table

contains

    pure function error_ok(me) result(is_ok)
        !! True if no error occurred.
        class(socket_error_type), intent(in) :: me !! the error status
        logical :: is_ok !! true if `me%code == SF_OK`

        is_ok = me%code == SF_OK
    end function error_ok

    pure function error_is_timeout(me) result(timed_out)
        !! True if the operation timed out: either the socket's own timeout
        !! expired (`SF_KIND_TIMEOUT`) or the OS reported `ETIMEDOUT`.
        class(socket_error_type), intent(in) :: me !! the error status
        logical :: timed_out !! true for a timeout

        timed_out = me%kind == SF_KIND_TIMEOUT
        if (me%code == SF_ETIMEDOUT) timed_out = .true.
    end function error_is_timeout

    pure function error_is_would_block(me) result(would_block)
        !! True if a non-blocking operation could not complete immediately.
        class(socket_error_type), intent(in) :: me !! the error status
        logical :: would_block !! true for `SF_EWOULDBLOCK`

        would_block = me%code == SF_EWOULDBLOCK
    end function error_is_would_block

    pure function error_is_closed(me) result(closed)
        !! True if the operation was attempted on a socket that is not open.
        class(socket_error_type), intent(in) :: me !! the error status
        logical :: closed !! true for `SF_KIND_CLOSED`

        closed = me%kind == SF_KIND_CLOSED
    end function error_is_closed

    pure function socket_error_name(code) result(name)
        !! The name of a portable error code, e.g. `"ECONNREFUSED"` for
        !! `SF_ECONNREFUSED`. Unknown codes give `"EUNKNOWN"`.
        integer, intent(in) :: code !! portable error code (`SF_E*`)
        character(len=:), allocatable :: name !! the code's name, without the `SF_` prefix

        if (code < 0) then
            name = trim(CODE_NAMES(SF_EUNKNOWN))
        else if (code > SF_LAST_CODE) then
            name = trim(CODE_NAMES(SF_EUNKNOWN))
        else
            name = trim(CODE_NAMES(code))
        end if
    end function socket_error_name

    pure function socket_error_text(code) result(text)
        !! A short description of a portable error code, e.g.
        !! `"Connection refused"`. The text is the same on every OS.
        integer, intent(in) :: code !! portable error code (`SF_E*`)
        character(len=:), allocatable :: text !! the description

        if (code < 0) then
            text = trim(CODE_TEXTS(SF_EUNKNOWN))
        else if (code > SF_LAST_CODE) then
            text = trim(CODE_TEXTS(SF_EUNKNOWN))
        else
            text = trim(CODE_TEXTS(code))
        end if
    end function socket_error_text

    subroutine sf_raise(err, code, kind, message, sys_code)
        !! Report an error. If the caller passed `err`, fill it in and return.
        !! Otherwise stop the program with `error stop` and the message.
        !! This is the single place where `present(err)` is checked for errors.
        type(socket_error_type), intent(out), optional :: err !! receives the error, if present
        integer, intent(in) :: code !! portable error code (`SF_E*`)
        integer, intent(in) :: kind !! error category (`SF_KIND_*`)
        character(len=*), intent(in) :: message !! human-readable description
        integer, intent(in), optional :: sys_code !! raw OS error code, if any

        if (present(err)) then
            err%code = code
            err%kind = kind
            err%message = message
            if (present(sys_code)) err%sys_code = sys_code
        else
            error stop "socket-fortran: "//message
        end if
    end subroutine sf_raise

    subroutine sf_raise_os(err, sys_code, context)
        !! Report an error returned by the OS socket API. Maps the raw code to
        !! a portable one and builds a message such as
        !! `"connect to 127.0.0.1:9: Connection refused (ECONNREFUSED)"`.
        type(socket_error_type), intent(out), optional :: err !! receives the error, if present
        integer(c_int), intent(in) :: sys_code !! raw OS error code (`errno` or Winsock)
        character(len=*), intent(in) :: context !! what failed, e.g. `"connect to 127.0.0.1:9"`

        character(len=16) :: number
        integer :: code

        code = sf_map_os_error(sys_code)
        if (code == SF_EUNKNOWN) then
            write (number, "(i0)") sys_code
            call sf_raise(err, code, SF_KIND_OS, context//": OS error "//trim(number), sys_code=int(sys_code))
        else
            call sf_raise(err, code, SF_KIND_OS, &
                          context//": "//socket_error_text(code)//" ("//socket_error_name(code)//")", &
                          sys_code=int(sys_code))
        end if
    end subroutine sf_raise_os

    subroutine sf_forward(err, source)
        !! Pass on an error that a lower-level call stored in a local
        !! variable: copy it into `err` if present, otherwise stop the program.
        type(socket_error_type), intent(out), optional :: err !! receives the error, if present
        type(socket_error_type), intent(in) :: source !! the error to pass on (must not be `SF_OK`)

        if (allocated(source%message)) then
            call sf_raise(err, source%code, source%kind, source%message, sys_code=source%sys_code)
        else
            call sf_raise(err, source%code, source%kind, socket_error_text(source%code), sys_code=source%sys_code)
        end if
    end subroutine sf_forward

    pure function sf_map_os_error(sys_code) result(code)
        !! Map a raw OS error code to the portable `SF_E*` code.
        integer(c_int), intent(in) :: sys_code !! raw OS error code (`errno` or Winsock)
        integer :: code !! the portable code; `SF_EUNKNOWN` if there is no equivalent

        integer :: i

        if (sys_code == 0) then
            code = SF_OK
            return
        end if
        code = SF_EUNKNOWN
        do i = 1, size(OS_CODES)
            if (OS_CODES(i) == SF_UNSUPPORTED) cycle
            if (OS_CODES(i) == sys_code) then
                code = PORTABLE_CODES(i)
                return
            end if
        end do
    end function sf_map_os_error

    pure subroutine sf_os_code_table(os_table, portable_table)
        !! The OS-to-portable error table, for tests. Entries whose OS code is
        !! `SF_UNSUPPORTED` do not exist on this OS.
        integer(c_int), allocatable, intent(out) :: os_table(:) !! OS error codes
        integer, allocatable, intent(out) :: portable_table(:) !! the portable code of each entry

        os_table = OS_CODES
        portable_table = PORTABLE_CODES
    end subroutine sf_os_code_table

end module sf_errors
