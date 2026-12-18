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
                           SOL_SOCKET, SO_REUSEADDR, SO_TYPE, SO_ERROR, SO_KEEPALIVE, &
                           SHUT_RD, SHUT_WR, SHUT_RDWR, MSG_OOB, MSG_PEEK, MSG_DONTROUTE, MSG_WAITALL
    use sf_errors, only: socket_error_type, socket_error_name, socket_error_text, &
                         SF_OK, SF_EUNKNOWN, SF_EINTR, SF_EBADF, SF_EINVAL, SF_EWOULDBLOCK, &
                         SF_EINPROGRESS, SF_ENOTSOCK, SF_EAFNOSUPPORT, SF_ECONNREFUSED, SF_ECLOSED, &
                         SF_EPIPE, SF_ECONNRESET, SF_ECONNABORTED, SF_ENOTCONN, SF_EISCONN, SF_EADDRINUSE, &
                         SF_EADDRNOTAVAIL, SF_ENETUNREACH, SF_EHOSTUNREACH, SF_ETIMEDOUT, SF_EMSGSIZE, &
                         SF_EALREADY, SF_EACCES, SF_EPROTONOSUPPORT, SF_ENOPROTOOPT, SF_EOPNOTSUPP, SF_EMFILE, &
                         SF_ENOBUFS, SF_ENETDOWN, SF_ENETRESET, SF_EHOSTDOWN, SF_EFAULT, SF_EDESTADDRREQ, &
                         SF_EPROTOTYPE, SF_ESOCKTNOSUPPORT, SF_ESHUTDOWN, SF_ENOTSUP, SF_LAST_CODE, &
                         SF_KIND_NONE, SF_KIND_OS, SF_KIND_GAI, SF_KIND_TIMEOUT, SF_KIND_CLOSED, &
                         SF_KIND_INVALID_ARG
    use sf_sockaddr, only: sockaddr_type, make_sockaddr, inet_pton, inet_ntop, htons, ntohs, htonl, ntohl
    use sf_socket, only: socket_type, socket, socket_init, socket_cleanup, SF_BLOCKING

    implicit none

    private

    ! kinds
    public :: dp

    ! platform constants
    public :: SF_PLATFORM_NAME, SF_IS_WINDOWS, SF_UNSUPPORTED
    public :: AF_UNSPEC, AF_UNIX, AF_INET, AF_INET6
    public :: SOCK_STREAM, SOCK_DGRAM, SOCK_RAW
    public :: IPPROTO_IP, IPPROTO_TCP, IPPROTO_UDP, IPPROTO_IPV6
    public :: SOL_SOCKET, SO_REUSEADDR, SO_TYPE, SO_ERROR, SO_KEEPALIVE
    public :: SHUT_RD, SHUT_WR, SHUT_RDWR
    public :: MSG_OOB, MSG_PEEK, MSG_DONTROUTE, MSG_WAITALL

    ! errors
    public :: socket_error_type, socket_error_name, socket_error_text
    public :: SF_OK, SF_EUNKNOWN, SF_EINTR, SF_EBADF, SF_EINVAL, SF_EWOULDBLOCK
    public :: SF_EINPROGRESS, SF_ENOTSOCK, SF_EAFNOSUPPORT, SF_ECONNREFUSED, SF_ECLOSED
    public :: SF_EPIPE, SF_ECONNRESET, SF_ECONNABORTED, SF_ENOTCONN, SF_EISCONN, SF_EADDRINUSE
    public :: SF_EADDRNOTAVAIL, SF_ENETUNREACH, SF_EHOSTUNREACH, SF_ETIMEDOUT, SF_EMSGSIZE
    public :: SF_EALREADY, SF_EACCES, SF_EPROTONOSUPPORT, SF_ENOPROTOOPT, SF_EOPNOTSUPP, SF_EMFILE
    public :: SF_ENOBUFS, SF_ENETDOWN, SF_ENETRESET, SF_EHOSTDOWN, SF_EFAULT, SF_EDESTADDRREQ
    public :: SF_EPROTOTYPE, SF_ESOCKTNOSUPPORT, SF_ESHUTDOWN, SF_ENOTSUP, SF_LAST_CODE
    public :: SF_KIND_NONE, SF_KIND_OS, SF_KIND_GAI, SF_KIND_TIMEOUT, SF_KIND_CLOSED, SF_KIND_INVALID_ARG

    ! addresses
    public :: sockaddr_type, make_sockaddr, inet_pton, inet_ntop, htons, ntohs, htonl, ntohl

    ! sockets
    public :: socket_type, socket, socket_init, socket_cleanup, SF_BLOCKING

end module socket_fortran
