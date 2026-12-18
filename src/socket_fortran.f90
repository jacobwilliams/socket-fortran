module socket_fortran
    !! The public API of socket-fortran, a modern Fortran library for BSD
    !! sockets and Winsock2.
    !!
    !! `use socket_fortran` gives access to the whole public API. The other
    !! `sf_*` modules are implementation details and may change.

    use sf_kinds, only: dp
    use sf_platform, only: SF_PLATFORM_NAME, SF_IS_WINDOWS, SF_UNSUPPORTED, &
                           AF_UNSPEC, AF_UNIX, AF_INET, AF_INET6, &
                           SOCK_STREAM, SOCK_DGRAM, SOCK_RAW, &
                           IPPROTO_IP, IPPROTO_TCP, IPPROTO_UDP, IPPROTO_IPV6, &
                           SOL_SOCKET, SO_REUSEADDR, SO_TYPE, SO_ERROR, SO_KEEPALIVE
    use sf_errors, only: socket_error_type, &
                         SF_OK, SF_EUNKNOWN, SF_EINTR, SF_EBADF, SF_EINVAL, SF_EWOULDBLOCK, &
                         SF_EINPROGRESS, SF_ENOTSOCK, SF_EAFNOSUPPORT, SF_ECONNREFUSED, SF_ECLOSED, &
                         SF_KIND_NONE, SF_KIND_OS, SF_KIND_GAI, SF_KIND_TIMEOUT, SF_KIND_CLOSED, &
                         SF_KIND_INVALID_ARG
    use sf_socket, only: socket_type, socket, SF_BLOCKING

    implicit none

    private

    ! kinds
    public :: dp

    ! platform
    public :: SF_PLATFORM_NAME, SF_IS_WINDOWS, SF_UNSUPPORTED
    public :: AF_UNSPEC, AF_UNIX, AF_INET, AF_INET6
    public :: SOCK_STREAM, SOCK_DGRAM, SOCK_RAW
    public :: IPPROTO_IP, IPPROTO_TCP, IPPROTO_UDP, IPPROTO_IPV6
    public :: SOL_SOCKET, SO_REUSEADDR, SO_TYPE, SO_ERROR, SO_KEEPALIVE

    ! errors
    public :: socket_error_type
    public :: SF_OK, SF_EUNKNOWN, SF_EINTR, SF_EBADF, SF_EINVAL, SF_EWOULDBLOCK
    public :: SF_EINPROGRESS, SF_ENOTSOCK, SF_EAFNOSUPPORT, SF_ECONNREFUSED, SF_ECLOSED
    public :: SF_KIND_NONE, SF_KIND_OS, SF_KIND_GAI, SF_KIND_TIMEOUT, SF_KIND_CLOSED, SF_KIND_INVALID_ARG

    ! sockets
    public :: socket_type, socket, SF_BLOCKING

end module socket_fortran
