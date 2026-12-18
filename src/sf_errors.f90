module sf_errors
    !! Error reporting for socket-fortran.
    !!
    !! Every procedure that can fail takes an optional
    !! `type(socket_error_type), intent(out) :: err`. If `err` is present, it
    !! receives the error and the program continues. If it is absent, the
    !! error stops the program with a message (see `sf_raise`).
    !!
    !! `err%code` is portable: the same `SF_E*` value is reported on every OS.
    !! `err%sys_code` keeps the raw `errno` / Winsock value.

    use iso_c_binding, only: c_int
    use sf_platform, only: OS_EINTR, OS_EBADF, OS_EINVAL, OS_EWOULDBLOCK, OS_EINPROGRESS, &
                           OS_ENOTSOCK, OS_EAFNOSUPPORT, OS_ECONNREFUSED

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

    ! error categories (err%kind)
    integer, parameter, public :: SF_KIND_NONE = 0 !! no error
    integer, parameter, public :: SF_KIND_OS = 1 !! error reported by the OS socket API
    integer, parameter, public :: SF_KIND_GAI = 2 !! name-resolution (`getaddrinfo`) error
    integer, parameter, public :: SF_KIND_TIMEOUT = 3 !! the operation timed out
    integer, parameter, public :: SF_KIND_CLOSED = 4 !! the socket is not open
    integer, parameter, public :: SF_KIND_INVALID_ARG = 5 !! an argument was rejected before calling the OS

    type, public :: socket_error_type
        !! Status of a socket-fortran call. Default-initialized to "no error";
        !! `message` is allocated only when there is an error.
        integer :: code = SF_OK !! portable error code, e.g. `SF_ECONNREFUSED`
        integer :: sys_code = 0 !! raw OS error code (`errno` or Winsock), 0 if none
        integer :: kind = SF_KIND_NONE !! error category, e.g. `SF_KIND_OS`
        character(len=:), allocatable :: message !! human-readable description of the error
    contains
        procedure :: ok => error_ok !! true if no error occurred
    end type socket_error_type

    public :: sf_raise
    public :: sf_raise_os
    public :: sf_map_os_error

contains

    pure function error_ok(me) result(is_ok)
        !! True if no error occurred.
        class(socket_error_type), intent(in) :: me !! the error status
        logical :: is_ok !! true if `me%code == SF_OK`

        is_ok = me%code == SF_OK
    end function error_ok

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
        !! Report an error returned by the OS socket API. Maps the raw code to a
        !! portable one and builds a message such as `"socket: OS error 97"`.
        type(socket_error_type), intent(out), optional :: err !! receives the error, if present
        integer(c_int), intent(in) :: sys_code !! raw OS error code (`errno` or Winsock)
        character(len=*), intent(in) :: context !! what failed, e.g. the call name

        character(len=16) :: number

        write (number, "(i0)") sys_code
        call sf_raise(err, sf_map_os_error(sys_code), SF_KIND_OS, context//": OS error "//trim(number), &
                      sys_code=int(sys_code))
    end subroutine sf_raise_os

    pure function sf_map_os_error(sys_code) result(code)
        !! Map a raw OS error code to the portable `SF_E*` code.
        integer(c_int), intent(in) :: sys_code !! raw OS error code (`errno` or Winsock)
        integer :: code !! the portable code; `SF_EUNKNOWN` if there is no equivalent

        if (sys_code == 0) then
            code = SF_OK
        else if (sys_code == OS_EINTR) then
            code = SF_EINTR
        else if (sys_code == OS_EBADF) then
            code = SF_EBADF
        else if (sys_code == OS_EINVAL) then
            code = SF_EINVAL
        else if (sys_code == OS_EWOULDBLOCK) then
            code = SF_EWOULDBLOCK
        else if (sys_code == OS_EINPROGRESS) then
            code = SF_EINPROGRESS
        else if (sys_code == OS_ENOTSOCK) then
            code = SF_ENOTSOCK
        else if (sys_code == OS_EAFNOSUPPORT) then
            code = SF_EAFNOSUPPORT
        else if (sys_code == OS_ECONNREFUSED) then
            code = SF_ECONNREFUSED
        else
            code = SF_EUNKNOWN
        end if
    end function sf_map_os_error

end module sf_errors
