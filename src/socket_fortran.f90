module socket_fortran
    !! The public API of socket-fortran, a modern Fortran library for BSD
    !! sockets and Winsock2.
    !!
    !! `use socket_fortran` gives access to the whole public API. The other
    !! `sf_*` modules are implementation details and may change.

    use sf_kinds, only: dp, int8, int16, int32, int64, real32, real64
    use sf_platform, only: SF_PLATFORM_NAME, SF_IS_WINDOWS, SF_UNSUPPORTED, &
                           AF_UNSPEC, AF_UNIX, AF_INET, AF_INET6, &
                           SOCK_STREAM, SOCK_DGRAM, SOCK_RAW, &
                           IPPROTO_IP, IPPROTO_TCP, IPPROTO_UDP, IPPROTO_IPV6, &
                           SOL_SOCKET, SO_REUSEADDR, SO_TYPE, SO_ERROR, SO_KEEPALIVE, SO_REUSEPORT, IPV6_V6ONLY, &
                           SHUT_RD, SHUT_WR, SHUT_RDWR, MSG_OOB, MSG_PEEK, MSG_DONTROUTE, MSG_WAITALL, &
                           AI_PASSIVE, AI_CANONNAME, AI_NUMERICHOST, AI_NUMERICSERV, AI_V4MAPPED, AI_ALL, &
                           AI_ADDRCONFIG, NI_NUMERICHOST, NI_NUMERICSERV, NI_NOFQDN, NI_NAMEREQD, NI_DGRAM, &
                           NI_MAXHOST, NI_MAXSERV, SO_BROADCAST, SO_DONTROUTE, SO_LINGER, SO_OOBINLINE, SO_SNDBUF, &
                           SO_RCVBUF, SO_RCVLOWAT, SO_ACCEPTCONN, SO_EXCLUSIVEADDRUSE, TCP_NODELAY, TCP_KEEPIDLE, &
                           TCP_KEEPINTVL, TCP_KEEPCNT, IP_TOS, IP_TTL, IP_MULTICAST_IF, IP_MULTICAST_TTL, &
                           IP_MULTICAST_LOOP, IP_ADD_MEMBERSHIP, IP_DROP_MEMBERSHIP, IPV6_UNICAST_HOPS, &
                           IPV6_MULTICAST_IF, IPV6_MULTICAST_HOPS, IPV6_MULTICAST_LOOP, IPV6_JOIN_GROUP, &
                           IPV6_LEAVE_GROUP, SUN_PATH_SIZE, SF_HAS_ABSTRACT_UNIX
    use sf_errors, only: socket_error_type, socket_error_name, socket_error_text, &
                         SF_OK, SF_EUNKNOWN, SF_EINTR, SF_EBADF, SF_EINVAL, SF_EWOULDBLOCK, &
                         SF_EINPROGRESS, SF_ENOTSOCK, SF_EAFNOSUPPORT, SF_ECONNREFUSED, SF_ECLOSED, &
                         SF_EPIPE, SF_ECONNRESET, SF_ECONNABORTED, SF_ENOTCONN, SF_EISCONN, SF_EADDRINUSE, &
                         SF_EADDRNOTAVAIL, SF_ENETUNREACH, SF_EHOSTUNREACH, SF_ETIMEDOUT, SF_EMSGSIZE, &
                         SF_EALREADY, SF_EACCES, SF_EPROTONOSUPPORT, SF_ENOPROTOOPT, SF_EOPNOTSUPP, SF_EMFILE, &
                         SF_ENOBUFS, SF_ENETDOWN, SF_ENETRESET, SF_EHOSTDOWN, SF_EFAULT, SF_EDESTADDRREQ, &
                         SF_EPROTOTYPE, SF_ESOCKTNOSUPPORT, SF_ESHUTDOWN, SF_ENOTSUP, SF_EAI_AGAIN, &
                         SF_EAI_BADFLAGS, SF_EAI_FAIL, SF_EAI_FAMILY, SF_EAI_MEMORY, SF_EAI_NONAME, &
                         SF_EAI_SERVICE, SF_EAI_SOCKTYPE, SF_EAI_NODATA, SF_EAI_ADDRFAMILY, SF_EAI_SYSTEM, &
                         SF_EAI_OVERFLOW, SF_ENOENT, SF_EOF, SF_LAST_CODE, SF_KIND_NONE, SF_KIND_OS, SF_KIND_GAI, &
                         SF_KIND_TIMEOUT, SF_KIND_CLOSED, SF_KIND_INVALID_ARG, SF_KIND_EOF
    use sf_sockaddr, only: sockaddr_type, make_sockaddr, make_unix_sockaddr, inet_pton, inet_ntop, htons, ntohs, htonl, ntohl
    use sf_socket, only: socket_type, socket, socket_init, socket_cleanup, SF_BLOCKING, getdefaulttimeout, &
                         setdefaulttimeout
    use sf_resolver, only: addrinfo_type, getaddrinfo, getnameinfo, gethostname, getfqdn, gethostbyname
    use sf_helpers, only: create_connection, create_server, socketpair, has_ipv6, has_dualstack_ipv6, &
                          remove_socket_file
    use sf_options, only: linger_type, make_ip_mreq, make_ipv6_mreq, if_nametoindex, if_indextoname
    use sf_selector, only: selector_type, selector_key_type, EVENT_READ, EVENT_WRITE
    use sf_stream, only: socket_stream_type, socket_stream, STREAM_BUFFER_SIZE
    use sf_bytes, only: pack_network, unpack_network

    implicit none

    private

    ! kinds
    public :: dp, int8, int16, int32, int64, real32, real64

    ! platform constants
    public :: SF_PLATFORM_NAME, SF_IS_WINDOWS, SF_UNSUPPORTED
    public :: AF_UNSPEC, AF_UNIX, AF_INET, AF_INET6
    public :: SOCK_STREAM, SOCK_DGRAM, SOCK_RAW
    public :: IPPROTO_IP, IPPROTO_TCP, IPPROTO_UDP, IPPROTO_IPV6
    public :: SOL_SOCKET, SO_REUSEADDR, SO_TYPE, SO_ERROR, SO_KEEPALIVE, SO_REUSEPORT, IPV6_V6ONLY
    public :: SHUT_RD, SHUT_WR, SHUT_RDWR
    public :: MSG_OOB, MSG_PEEK, MSG_DONTROUTE, MSG_WAITALL
    public :: AI_PASSIVE, AI_CANONNAME, AI_NUMERICHOST, AI_NUMERICSERV, AI_V4MAPPED, AI_ALL, AI_ADDRCONFIG
    public :: NI_NUMERICHOST, NI_NUMERICSERV, NI_NOFQDN, NI_NAMEREQD, NI_DGRAM, NI_MAXHOST, NI_MAXSERV
    public :: SO_BROADCAST, SO_DONTROUTE, SO_LINGER, SO_OOBINLINE, SO_SNDBUF, SO_RCVBUF, SO_RCVLOWAT, SO_ACCEPTCONN
    public :: SO_EXCLUSIVEADDRUSE, TCP_NODELAY, TCP_KEEPIDLE, TCP_KEEPINTVL, TCP_KEEPCNT
    public :: IP_TOS, IP_TTL, IP_MULTICAST_IF, IP_MULTICAST_TTL, IP_MULTICAST_LOOP, IP_ADD_MEMBERSHIP, IP_DROP_MEMBERSHIP
    public :: IPV6_UNICAST_HOPS, IPV6_MULTICAST_IF, IPV6_MULTICAST_HOPS, IPV6_MULTICAST_LOOP, IPV6_JOIN_GROUP
    public :: IPV6_LEAVE_GROUP, SUN_PATH_SIZE, SF_HAS_ABSTRACT_UNIX

    ! errors
    public :: socket_error_type, socket_error_name, socket_error_text
    public :: SF_OK, SF_EUNKNOWN, SF_EINTR, SF_EBADF, SF_EINVAL, SF_EWOULDBLOCK
    public :: SF_EINPROGRESS, SF_ENOTSOCK, SF_EAFNOSUPPORT, SF_ECONNREFUSED, SF_ECLOSED
    public :: SF_EPIPE, SF_ECONNRESET, SF_ECONNABORTED, SF_ENOTCONN, SF_EISCONN, SF_EADDRINUSE
    public :: SF_EADDRNOTAVAIL, SF_ENETUNREACH, SF_EHOSTUNREACH, SF_ETIMEDOUT, SF_EMSGSIZE
    public :: SF_EALREADY, SF_EACCES, SF_EPROTONOSUPPORT, SF_ENOPROTOOPT, SF_EOPNOTSUPP, SF_EMFILE
    public :: SF_ENOBUFS, SF_ENETDOWN, SF_ENETRESET, SF_EHOSTDOWN, SF_EFAULT, SF_EDESTADDRREQ
    public :: SF_EPROTOTYPE, SF_ESOCKTNOSUPPORT, SF_ESHUTDOWN, SF_ENOTSUP
    public :: SF_EAI_AGAIN, SF_EAI_BADFLAGS, SF_EAI_FAIL, SF_EAI_FAMILY, SF_EAI_MEMORY, SF_EAI_NONAME
    public :: SF_EAI_SERVICE, SF_EAI_SOCKTYPE, SF_EAI_NODATA, SF_EAI_ADDRFAMILY, SF_EAI_SYSTEM, SF_EAI_OVERFLOW
    public :: SF_ENOENT, SF_EOF, SF_LAST_CODE
    public :: SF_KIND_NONE, SF_KIND_OS, SF_KIND_GAI, SF_KIND_TIMEOUT, SF_KIND_CLOSED, SF_KIND_INVALID_ARG, SF_KIND_EOF

    ! addresses
    public :: sockaddr_type, make_sockaddr, make_unix_sockaddr, inet_pton, inet_ntop, htons, ntohs, htonl, ntohl

    ! sockets
    public :: socket_type, socket, socket_init, socket_cleanup, SF_BLOCKING, getdefaulttimeout, setdefaulttimeout

    ! name resolution
    public :: addrinfo_type, getaddrinfo, getnameinfo, gethostname, getfqdn, gethostbyname

    ! convenience functions
    public :: create_connection, create_server, socketpair, has_ipv6, has_dualstack_ipv6, remove_socket_file

    ! socket options and interfaces
    public :: linger_type, make_ip_mreq, make_ipv6_mreq, if_nametoindex, if_indextoname

    ! I/O multiplexing
    public :: selector_type, selector_key_type, EVENT_READ, EVENT_WRITE

    ! buffered streams and binary data
    public :: socket_stream_type, socket_stream, STREAM_BUFFER_SIZE
    public :: pack_network, unpack_network

end module socket_fortran
