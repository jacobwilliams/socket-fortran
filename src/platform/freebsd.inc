    ! FreeBSD (x86-64 and aarch64).
    ! Included by sf_platform.F90. Values are checked by `pixi run abi-check`.

    character(len=*), parameter, public :: SF_PLATFORM_NAME = "freebsd" !! platform this build targets
    logical, parameter, public :: SF_IS_WINDOWS = .false. !! true when built for Windows (Winsock2)

    ! socket handles
    integer, parameter, public :: sock_handle_kind = c_int !! kind of an OS socket handle (C `int`)
    integer(sock_handle_kind), parameter, public :: INVALID_HANDLE = -1_sock_handle_kind !! a closed or invalid handle

    ! address families
    integer(c_int), parameter, public :: AF_UNSPEC = 0 !! unspecified address family
    integer(c_int), parameter, public :: AF_UNIX = 1 !! Unix-domain (local) sockets
    integer(c_int), parameter, public :: AF_INET = 2 !! IPv4
    integer(c_int), parameter, public :: AF_INET6 = 28 !! IPv6

    ! socket types
    integer(c_int), parameter, public :: SOCK_STREAM = 1 !! reliable byte stream (TCP)
    integer(c_int), parameter, public :: SOCK_DGRAM = 2 !! datagrams (UDP)
    integer(c_int), parameter, public :: SOCK_RAW = 3 !! raw protocol access

    ! protocols
    integer(c_int), parameter, public :: IPPROTO_IP = 0 !! IPv4 protocol level
    integer(c_int), parameter, public :: IPPROTO_TCP = 6 !! TCP
    integer(c_int), parameter, public :: IPPROTO_UDP = 17 !! UDP
    integer(c_int), parameter, public :: IPPROTO_IPV6 = 41 !! IPv6 protocol level

    ! socket-level options
    integer(c_int), parameter, public :: SOL_SOCKET = int(z'FFFF', c_int) !! option level for socket options
    integer(c_int), parameter, public :: SO_REUSEADDR = 4 !! allow reuse of local addresses
    integer(c_int), parameter, public :: SO_TYPE = int(z'1008', c_int) !! get the socket type
    integer(c_int), parameter, public :: SO_ERROR = int(z'1007', c_int) !! get and clear the pending socket error
    integer(c_int), parameter, public :: SO_REUSEPORT = 512 !! allow several sockets to bind the same address and port
    integer(c_int), parameter, public :: SO_KEEPALIVE = 8 !! send TCP keep-alive probes
    integer(c_int), parameter, public :: IPV6_V6ONLY = 27 !! `IPPROTO_IPV6`: accept IPv6 connections only (no IPv4-mapped)
    integer(c_int), parameter, public :: SO_BROADCAST = 32 !! allow sending to broadcast addresses (UDP)
    integer(c_int), parameter, public :: SO_DONTROUTE = 16 !! send without using routing tables
    integer(c_int), parameter, public :: SO_LINGER = 128 !! `linger_type`: what `close` does with unsent data
    integer(c_int), parameter, public :: SO_OOBINLINE = 256 !! receive out-of-band data in the normal data stream
    integer(c_int), parameter, public :: SO_SNDBUF = 4097 !! size of the send buffer in bytes
    integer(c_int), parameter, public :: SO_RCVBUF = 4098 !! size of the receive buffer in bytes
    integer(c_int), parameter, public :: SO_RCVLOWAT = 4100 !! minimum number of bytes for a receive to return
    integer(c_int), parameter, public :: SO_ACCEPTCONN = 2 !! read-only: true if the socket is listening
    integer(c_int), parameter, public :: SO_EXCLUSIVEADDRUSE = SF_UNSUPPORTED !! Windows only: exclusive use of the address
    integer(c_int), parameter, public :: TCP_NODELAY = 1 !! `IPPROTO_TCP`: send small segments at once (no Nagle delay)
    integer(c_int), parameter, public :: TCP_KEEPIDLE = 256 !! `IPPROTO_TCP`: idle seconds before keep-alive probes
    integer(c_int), parameter, public :: TCP_KEEPINTVL = 512 !! `IPPROTO_TCP`: seconds between keep-alive probes
    integer(c_int), parameter, public :: TCP_KEEPCNT = 1024 !! `IPPROTO_TCP`: unanswered probes before the connection is dropped
    integer(c_int), parameter, public :: IP_TOS = 3 !! `IPPROTO_IP`: type-of-service (DSCP/ECN) byte
    integer(c_int), parameter, public :: IP_TTL = 4 !! `IPPROTO_IP`: time-to-live of outgoing unicast packets
    integer(c_int), parameter, public :: IP_MULTICAST_IF = 9 !! `IPPROTO_IP`: outgoing multicast interface (4-byte IPv4 address)
    integer(c_int), parameter, public :: IP_MULTICAST_TTL = 10 !! `IPPROTO_IP`: time-to-live of outgoing multicast packets
    integer(c_int), parameter, public :: IP_MULTICAST_LOOP = 11 !! `IPPROTO_IP`: deliver own multicast packets locally
    integer(c_int), parameter, public :: IP_ADD_MEMBERSHIP = 12 !! `IPPROTO_IP`: join a multicast group (`ip_mreq`)
    integer(c_int), parameter, public :: IP_DROP_MEMBERSHIP = 13 !! `IPPROTO_IP`: leave a multicast group (`ip_mreq`)
    integer(c_int), parameter, public :: IPV6_UNICAST_HOPS = 4 !! `IPPROTO_IPV6`: hop limit of outgoing unicast packets
    integer(c_int), parameter, public :: IPV6_MULTICAST_IF = 9 !! `IPPROTO_IPV6`: outgoing multicast interface (index)
    integer(c_int), parameter, public :: IPV6_MULTICAST_HOPS = 10 !! `IPPROTO_IPV6`: hop limit of outgoing multicast packets
    integer(c_int), parameter, public :: IPV6_MULTICAST_LOOP = 11 !! `IPPROTO_IPV6`: deliver own multicast packets locally
    integer(c_int), parameter, public :: IPV6_JOIN_GROUP = 12 !! `IPPROTO_IPV6`: join a multicast group (`ipv6_mreq`)
    integer(c_int), parameter, public :: IPV6_LEAVE_GROUP = 13 !! `IPPROTO_IPV6`: leave a multicast group (`ipv6_mreq`)

    ! shutdown directions, send/receive flags
    integer(c_int), parameter, public :: SHUT_RD = 0 !! `shutdown`: no more receives (Windows `SD_RECEIVE`)
    integer(c_int), parameter, public :: SHUT_WR = 1 !! `shutdown`: no more sends (Windows `SD_SEND`)
    integer(c_int), parameter, public :: SHUT_RDWR = 2 !! `shutdown`: no more sends or receives (Windows `SD_BOTH`)
    integer(c_int), parameter, public :: MSG_OOB = 1 !! send/receive out-of-band data
    integer(c_int), parameter, public :: MSG_PEEK = 2 !! receive without removing the data from the queue
    integer(c_int), parameter, public :: MSG_DONTROUTE = 4 !! send without using routing tables
    integer(c_int), parameter, public :: MSG_WAITALL = 64 !! block until the full request is satisfied
    integer(c_int), parameter, public :: MSG_NOSIGNAL = 131072 !! do not raise `SIGPIPE` on a broken stream (POSIX)
    integer(c_int), parameter, public :: SO_NOSIGPIPE = 2048 !! socket option: never raise `SIGPIPE` (macOS, FreeBSD)

    ! internal: SIGPIPE suppression, sockaddr layout, handle inheritance
    integer(c_int), parameter, public :: SF_SEND_FLAGS = MSG_NOSIGNAL !! flags added to every send (to avoid `SIGPIPE`)
    logical, parameter, public :: SOCKADDR_HAS_LEN = .true. !! true if `sockaddr` starts with a `uint8` length byte (BSD)
    integer(c_int), parameter, public :: HANDLE_FLAG_INHERIT = SF_UNSUPPORTED !! Windows `SetHandleInformation` flag (Windows only)

    ! name resolution: getaddrinfo / getnameinfo
    integer(c_int), parameter, public :: AI_PASSIVE = 1 !! `getaddrinfo`: an empty host means the wildcard address (for `bind`)
    integer(c_int), parameter, public :: AI_CANONNAME = 2 !! `getaddrinfo`: also return the host's canonical name
    integer(c_int), parameter, public :: AI_NUMERICHOST = 4 !! `getaddrinfo`: the host must be numeric (no DNS lookup)
    integer(c_int), parameter, public :: AI_NUMERICSERV = 8 !! `getaddrinfo`: the service must be a port number
    integer(c_int), parameter, public :: AI_V4MAPPED = 2048 !! `getaddrinfo`: IPv4-mapped IPv6 addresses if there are no IPv6 ones
    integer(c_int), parameter, public :: AI_ALL = 256 !! `getaddrinfo`: with `AI_V4MAPPED`, return IPv6 and IPv4-mapped addresses
    integer(c_int), parameter, public :: AI_ADDRCONFIG = 1024 !! `getaddrinfo`: only families configured on this host
    integer(c_int), parameter, public :: NI_NUMERICHOST = 2 !! `getnameinfo`: return the numeric host address
    integer(c_int), parameter, public :: NI_NUMERICSERV = 8 !! `getnameinfo`: return the numeric port
    integer(c_int), parameter, public :: NI_NOFQDN = 1 !! `getnameinfo`: only the host part of local names
    integer(c_int), parameter, public :: NI_NAMEREQD = 4 !! `getnameinfo`: fail if the host has no name
    integer(c_int), parameter, public :: NI_DGRAM = 16 !! `getnameinfo`: the service is datagram-based (UDP)
    integer(c_int), parameter, public :: NI_MAXHOST = 1025 !! buffer size for a host name from `getnameinfo`
    integer(c_int), parameter, public :: NI_MAXSERV = 32 !! buffer size for a service name from `getnameinfo`

    type, bind(c), public :: c_addrinfo_type
        !! C `struct addrinfo` (internal). Field order: `ai_canonname` before `ai_addr` (BSD order).
        integer(c_int) :: ai_flags = 0 !! `AI_*` flags
        integer(c_int) :: ai_family = 0 !! address family
        integer(c_int) :: ai_socktype = 0 !! socket type
        integer(c_int) :: ai_protocol = 0 !! protocol number
        integer(c_int) :: ai_addrlen = 0 !! size of `ai_addr` in bytes (`socklen_t`)
        type(c_ptr) :: ai_canonname = c_null_ptr !! canonical name of the host (`char *`), or null
        type(c_ptr) :: ai_addr = c_null_ptr !! the address (`struct sockaddr *`)
        type(c_ptr) :: ai_next = c_null_ptr !! next result (`struct addrinfo *`), or null
    end type c_addrinfo_type

    ! Unix-domain addresses, struct options, interface names
    integer, parameter, public :: SUN_PATH_SIZE = 104 !! `sizeof(sockaddr_un.sun_path)`: longest Unix socket path, with its NUL
    logical, parameter, public :: SF_HAS_ABSTRACT_UNIX = .false. !! true if Unix sockets can have abstract names (Linux)
    integer, parameter, public :: IF_NAMESIZE = 16 !! buffer size for an interface name, with its NUL

    type, bind(c), public :: c_linger_type
        !! C `struct linger` (internal).
        integer(c_int) :: l_onoff = 0 !! nonzero to linger on `close`
        integer(c_int) :: l_linger = 0 !! linger time in seconds
    end type c_linger_type

    ! readiness: poll
    integer(c_int), parameter, public :: POLLIN = 1 !! `poll`: readable
    integer(c_int), parameter, public :: POLLPRI = 2 !! `poll`: urgent data
    integer(c_int), parameter, public :: POLLOUT = 4 !! `poll`: writable
    integer(c_int), parameter, public :: POLLERR = 8 !! `poll`: error
    integer(c_int), parameter, public :: POLLHUP = 16 !! `poll`: hang-up
    integer(c_int), parameter, public :: POLLNVAL = 32 !! `poll`: invalid descriptor
    integer, parameter, public :: nfds_kind = c_int !! kind of `nfds_t` (`unsigned int`)
    integer(c_int), parameter, public :: FD_SET_HEADER_BYTES = SF_UNSUPPORTED !! Windows `fd_set` header (Windows only)
    integer(c_int), parameter, public :: SIZEOF_TIMEVAL = SF_UNSUPPORTED !! Windows `struct timeval` size (Windows only)

    type, bind(c), public :: c_pollfd_type
        !! C `struct pollfd` (internal).
        integer(c_int) :: fd = -1 !! the descriptor
        integer(c_short) :: events = 0 !! requested events (`POLL*`)
        integer(c_short) :: revents = 0 !! returned events (`POLL*`)
    end type c_pollfd_type

    ! POSIX file control (internal)
    integer(c_int), parameter, public :: F_GETFD = 1 !! `fcntl` command: get descriptor flags
    integer(c_int), parameter, public :: F_SETFD = 2 !! `fcntl` command: set descriptor flags
    integer(c_int), parameter, public :: F_GETFL = 3 !! `fcntl` command: get file status flags
    integer(c_int), parameter, public :: F_SETFL = 4 !! `fcntl` command: set file status flags
    integer(c_int), parameter, public :: O_NONBLOCK = 4 !! non-blocking file status flag
    integer(c_int), parameter, public :: FD_CLOEXEC = 1 !! close-on-exec descriptor flag
    integer(c_long), parameter, public :: FIONBIO = -1_c_long !! Winsock `ioctlsocket` command (unused here)

    ! OS error codes (errno values; internal, see sf_errors for the portable codes)
    integer(c_int), parameter, public :: OS_EINTR = 4 !! interrupted system call
    integer(c_int), parameter, public :: OS_EBADF = 9 !! bad file descriptor
    integer(c_int), parameter, public :: OS_EINVAL = 22 !! invalid argument
    integer(c_int), parameter, public :: OS_EWOULDBLOCK = 35 !! operation would block (same as EAGAIN)
    integer(c_int), parameter, public :: OS_EINPROGRESS = 36 !! operation now in progress
    integer(c_int), parameter, public :: OS_ENOTSOCK = 38 !! not a socket
    integer(c_int), parameter, public :: OS_EAFNOSUPPORT = 47 !! address family not supported
    integer(c_int), parameter, public :: OS_ECONNREFUSED = 61 !! connection refused
    integer(c_int), parameter, public :: OS_EPIPE = 32 !! broken pipe (no Winsock equivalent)
    integer(c_int), parameter, public :: OS_ECONNRESET = 54 !! connection reset by peer
    integer(c_int), parameter, public :: OS_ECONNABORTED = 53 !! connection aborted
    integer(c_int), parameter, public :: OS_ENOTCONN = 57 !! socket is not connected
    integer(c_int), parameter, public :: OS_EISCONN = 56 !! socket is already connected
    integer(c_int), parameter, public :: OS_EADDRINUSE = 48 !! address already in use
    integer(c_int), parameter, public :: OS_EADDRNOTAVAIL = 49 !! cannot assign requested address
    integer(c_int), parameter, public :: OS_ENETUNREACH = 51 !! network is unreachable
    integer(c_int), parameter, public :: OS_EHOSTUNREACH = 65 !! no route to host
    integer(c_int), parameter, public :: OS_ETIMEDOUT = 60 !! connection timed out
    integer(c_int), parameter, public :: OS_EMSGSIZE = 40 !! message too long
    integer(c_int), parameter, public :: OS_EALREADY = 37 !! operation already in progress
    integer(c_int), parameter, public :: OS_EACCES = 13 !! permission denied
    integer(c_int), parameter, public :: OS_EPROTONOSUPPORT = 43 !! protocol not supported
    integer(c_int), parameter, public :: OS_ENOPROTOOPT = 42 !! protocol not available (bad socket option)
    integer(c_int), parameter, public :: OS_EOPNOTSUPP = 45 !! operation not supported on socket
    integer(c_int), parameter, public :: OS_ENOTSUP = 45 !! operation not supported (same as EOPNOTSUPP except on macOS)
    integer(c_int), parameter, public :: OS_EMFILE = 24 !! too many open files
    integer(c_int), parameter, public :: OS_ENOBUFS = 55 !! no buffer space available
    integer(c_int), parameter, public :: OS_ENETDOWN = 50 !! network is down
    integer(c_int), parameter, public :: OS_ENETRESET = 52 !! network dropped connection on reset
    integer(c_int), parameter, public :: OS_EHOSTDOWN = 64 !! host is down
    integer(c_int), parameter, public :: OS_EFAULT = 14 !! bad address
    integer(c_int), parameter, public :: OS_EDESTADDRREQ = 39 !! destination address required
    integer(c_int), parameter, public :: OS_EPROTOTYPE = 41 !! protocol wrong type for socket
    integer(c_int), parameter, public :: OS_ESOCKTNOSUPPORT = 44 !! socket type not supported
    integer(c_int), parameter, public :: OS_ESHUTDOWN = 58 !! cannot send after socket shutdown
    integer(c_int), parameter, public :: OS_ENOENT = 2 !! no such file or directory

    ! getaddrinfo error codes (internal, see sf_errors for the portable codes)
    integer(c_int), parameter, public :: OS_EAI_AGAIN = 2 !! temporary failure in name resolution
    integer(c_int), parameter, public :: OS_EAI_BADFLAGS = 3 !! invalid `ai_flags`
    integer(c_int), parameter, public :: OS_EAI_FAIL = 4 !! non-recoverable failure in name resolution
    integer(c_int), parameter, public :: OS_EAI_FAMILY = 5 !! address family not supported
    integer(c_int), parameter, public :: OS_EAI_MEMORY = 6 !! out of memory
    integer(c_int), parameter, public :: OS_EAI_NONAME = 8 !! host or service not known
    integer(c_int), parameter, public :: OS_EAI_SERVICE = 9 !! service not supported for the socket type
    integer(c_int), parameter, public :: OS_EAI_SOCKTYPE = 10 !! socket type not supported
    integer(c_int), parameter, public :: OS_EAI_NODATA = SF_UNSUPPORTED !! host has no address
    integer(c_int), parameter, public :: OS_EAI_ADDRFAMILY = SF_UNSUPPORTED !! host has no address in the requested family
    integer(c_int), parameter, public :: OS_EAI_SYSTEM = 11 !! system error (see errno)
    integer(c_int), parameter, public :: OS_EAI_OVERFLOW = 14 !! argument buffer overflow
