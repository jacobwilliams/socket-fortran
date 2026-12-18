    ! Windows 10 1803 or later (x64), Winsock 2.2.
    ! Included by sf_platform.F90. Values are checked by `pixi run abi-check`.

    character(len=*), parameter, public :: SF_PLATFORM_NAME = "windows" !! platform this build targets
    logical, parameter, public :: SF_IS_WINDOWS = .true. !! true when built for Windows (Winsock2)

    ! socket handles
    integer, parameter, public :: sock_handle_kind = c_intptr_t !! kind of an OS socket handle (`SOCKET` = `UINT_PTR`)
    integer(sock_handle_kind), parameter, public :: INVALID_HANDLE = -1_sock_handle_kind !! `INVALID_SOCKET` (`~0`)

    ! address families
    integer(c_int), parameter, public :: AF_UNSPEC = 0 !! unspecified address family
    integer(c_int), parameter, public :: AF_UNIX = 1 !! Unix-domain (local) sockets, stream only
    integer(c_int), parameter, public :: AF_INET = 2 !! IPv4
    integer(c_int), parameter, public :: AF_INET6 = 23 !! IPv6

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
    integer(c_int), parameter, public :: SO_REUSEPORT = SF_UNSUPPORTED !! share one address and port (not on Windows)
    integer(c_int), parameter, public :: SO_KEEPALIVE = 8 !! send TCP keep-alive probes
    integer(c_int), parameter, public :: IPV6_V6ONLY = 27 !! `IPPROTO_IPV6` option: accept IPv6 connections only (no IPv4-mapped)

    ! shutdown directions, send/receive flags
    integer(c_int), parameter, public :: SHUT_RD = 0 !! `shutdown`: no more receives (Windows `SD_RECEIVE`)
    integer(c_int), parameter, public :: SHUT_WR = 1 !! `shutdown`: no more sends (Windows `SD_SEND`)
    integer(c_int), parameter, public :: SHUT_RDWR = 2 !! `shutdown`: no more sends or receives (Windows `SD_BOTH`)
    integer(c_int), parameter, public :: MSG_OOB = 1 !! send/receive out-of-band data
    integer(c_int), parameter, public :: MSG_PEEK = 2 !! receive without removing the data from the queue
    integer(c_int), parameter, public :: MSG_DONTROUTE = 4 !! send without using routing tables
    integer(c_int), parameter, public :: MSG_WAITALL = 8 !! block until the full request is satisfied
    integer(c_int), parameter, public :: MSG_NOSIGNAL = SF_UNSUPPORTED !! do not raise `SIGPIPE` on a broken stream (POSIX)
    integer(c_int), parameter, public :: SO_NOSIGPIPE = SF_UNSUPPORTED !! socket option: never raise `SIGPIPE` (macOS, FreeBSD)

    ! internal: SIGPIPE suppression, sockaddr layout, handle inheritance
    integer(c_int), parameter, public :: SF_SEND_FLAGS = 0 !! flags added to every send (to avoid `SIGPIPE`)
    logical, parameter, public :: SOCKADDR_HAS_LEN = .false. !! true if `sockaddr` starts with a `uint8` length byte (BSD)
    integer(c_int), parameter, public :: HANDLE_FLAG_INHERIT = 1 !! Windows `SetHandleInformation` flag (Windows only)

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
        !! C `struct addrinfo` (internal). Field order: a `size_t` length, then `ai_canonname` before `ai_addr`.
        integer(c_int) :: ai_flags = 0 !! `AI_*` flags
        integer(c_int) :: ai_family = 0 !! address family
        integer(c_int) :: ai_socktype = 0 !! socket type
        integer(c_int) :: ai_protocol = 0 !! protocol number
        integer(c_size_t) :: ai_addrlen = 0 !! size of `ai_addr` in bytes (`size_t` on Windows)
        type(c_ptr) :: ai_canonname = c_null_ptr !! canonical name of the host (`char *`), or null
        type(c_ptr) :: ai_addr = c_null_ptr !! the address (`struct sockaddr *`)
        type(c_ptr) :: ai_next = c_null_ptr !! next result (`struct addrinfo *`), or null
    end type c_addrinfo_type

    ! readiness: Windows waits with select (WSAPoll misses failed connects before Windows 10 2004)
    integer(c_int), parameter, public :: POLLIN = SF_UNSUPPORTED !! `poll`: readable (POSIX only)
    integer(c_int), parameter, public :: POLLPRI = SF_UNSUPPORTED !! `poll`: urgent data (POSIX only)
    integer(c_int), parameter, public :: POLLOUT = SF_UNSUPPORTED !! `poll`: writable (POSIX only)
    integer(c_int), parameter, public :: POLLERR = SF_UNSUPPORTED !! `poll`: error (POSIX only)
    integer(c_int), parameter, public :: POLLHUP = SF_UNSUPPORTED !! `poll`: hang-up (POSIX only)
    integer(c_int), parameter, public :: POLLNVAL = SF_UNSUPPORTED !! `poll`: invalid handle (POSIX only)
    integer, parameter, public :: nfds_kind = c_long !! kind of `nfds_t` (unused on Windows)
    integer(c_int), parameter, public :: FD_SET_HEADER_BYTES = 8 !! `offsetof(fd_set, fd_array)`: `u_int` count and padding
    integer(c_int), parameter, public :: SIZEOF_TIMEVAL = 8 !! `sizeof(struct timeval)`: two 32-bit `long`s

    type, bind(c), public :: c_pollfd_type
        !! `WSAPOLLFD` (internal; unused, since Windows waits with `select`).
        integer(sock_handle_kind) :: fd = INVALID_HANDLE !! the socket
        integer(c_short) :: events = 0 !! requested events
        integer(c_short) :: revents = 0 !! returned events
    end type c_pollfd_type

    ! POSIX file control (not available on Windows)
    integer(c_int), parameter, public :: F_GETFD = SF_UNSUPPORTED !! `fcntl` command (POSIX only)
    integer(c_int), parameter, public :: F_SETFD = SF_UNSUPPORTED !! `fcntl` command (POSIX only)
    integer(c_int), parameter, public :: F_GETFL = SF_UNSUPPORTED !! `fcntl` command (POSIX only)
    integer(c_int), parameter, public :: F_SETFL = SF_UNSUPPORTED !! `fcntl` command (POSIX only)
    integer(c_int), parameter, public :: O_NONBLOCK = SF_UNSUPPORTED !! `fcntl` flag (POSIX only)
    integer(c_int), parameter, public :: FD_CLOEXEC = SF_UNSUPPORTED !! `fcntl` flag (POSIX only)
    integer(c_long), parameter, public :: FIONBIO = -2147195266_c_long !! `ioctlsocket` command: set non-blocking (0x8004667E)

    ! OS error codes (WSAGetLastError values; internal, see sf_errors for the portable codes)
    integer(c_int), parameter, public :: OS_EINTR = 10004 !! `WSAEINTR`: interrupted function call
    integer(c_int), parameter, public :: OS_EBADF = 10009 !! `WSAEBADF`: bad handle
    integer(c_int), parameter, public :: OS_EINVAL = 10022 !! `WSAEINVAL`: invalid argument
    integer(c_int), parameter, public :: OS_EWOULDBLOCK = 10035 !! `WSAEWOULDBLOCK`: operation would block
    integer(c_int), parameter, public :: OS_EINPROGRESS = 10036 !! `WSAEINPROGRESS`: operation now in progress
    integer(c_int), parameter, public :: OS_ENOTSOCK = 10038 !! `WSAENOTSOCK`: not a socket
    integer(c_int), parameter, public :: OS_EAFNOSUPPORT = 10047 !! `WSAEAFNOSUPPORT`: address family not supported
    integer(c_int), parameter, public :: OS_ECONNREFUSED = 10061 !! `WSAECONNREFUSED`: connection refused
    integer(c_int), parameter, public :: OS_EPIPE = SF_UNSUPPORTED !! broken pipe (no Winsock equivalent)
    integer(c_int), parameter, public :: OS_ECONNRESET = 10054 !! `WSAECONNRESET`: connection reset by peer
    integer(c_int), parameter, public :: OS_ECONNABORTED = 10053 !! `WSAECONNABORTED`: connection aborted
    integer(c_int), parameter, public :: OS_ENOTCONN = 10057 !! `WSAENOTCONN`: socket is not connected
    integer(c_int), parameter, public :: OS_EISCONN = 10056 !! `WSAEISCONN`: socket is already connected
    integer(c_int), parameter, public :: OS_EADDRINUSE = 10048 !! `WSAEADDRINUSE`: address already in use
    integer(c_int), parameter, public :: OS_EADDRNOTAVAIL = 10049 !! `WSAEADDRNOTAVAIL`: cannot assign requested address
    integer(c_int), parameter, public :: OS_ENETUNREACH = 10051 !! `WSAENETUNREACH`: network is unreachable
    integer(c_int), parameter, public :: OS_EHOSTUNREACH = 10065 !! `WSAEHOSTUNREACH`: no route to host
    integer(c_int), parameter, public :: OS_ETIMEDOUT = 10060 !! `WSAETIMEDOUT`: connection timed out
    integer(c_int), parameter, public :: OS_EMSGSIZE = 10040 !! `WSAEMSGSIZE`: message too long
    integer(c_int), parameter, public :: OS_EALREADY = 10037 !! `WSAEALREADY`: operation already in progress
    integer(c_int), parameter, public :: OS_EACCES = 10013 !! `WSAEACCES`: permission denied
    integer(c_int), parameter, public :: OS_EPROTONOSUPPORT = 10043 !! `WSAEPROTONOSUPPORT`: protocol not supported
    integer(c_int), parameter, public :: OS_ENOPROTOOPT = 10042 !! `WSAENOPROTOOPT`: protocol not available (bad socket option)
    integer(c_int), parameter, public :: OS_EOPNOTSUPP = 10045 !! `WSAEOPNOTSUPP`: operation not supported on socket
    integer(c_int), parameter, public :: OS_ENOTSUP = SF_UNSUPPORTED !! operation not supported (same as EOPNOTSUPP except on macOS)
    integer(c_int), parameter, public :: OS_EMFILE = 10024 !! `WSAEMFILE`: too many open files
    integer(c_int), parameter, public :: OS_ENOBUFS = 10055 !! `WSAENOBUFS`: no buffer space available
    integer(c_int), parameter, public :: OS_ENETDOWN = 10050 !! `WSAENETDOWN`: network is down
    integer(c_int), parameter, public :: OS_ENETRESET = 10052 !! `WSAENETRESET`: network dropped connection on reset
    integer(c_int), parameter, public :: OS_EHOSTDOWN = 10064 !! `WSAEHOSTDOWN`: host is down
    integer(c_int), parameter, public :: OS_EFAULT = 10014 !! `WSAEFAULT`: bad address
    integer(c_int), parameter, public :: OS_EDESTADDRREQ = 10039 !! `WSAEDESTADDRREQ`: destination address required
    integer(c_int), parameter, public :: OS_EPROTOTYPE = 10041 !! `WSAEPROTOTYPE`: protocol wrong type for socket
    integer(c_int), parameter, public :: OS_ESOCKTNOSUPPORT = 10044 !! `WSAESOCKTNOSUPPORT`: socket type not supported
    integer(c_int), parameter, public :: OS_ESHUTDOWN = 10058 !! `WSAESHUTDOWN`: cannot send after socket shutdown

    ! getaddrinfo error codes (internal, see sf_errors for the portable codes); Winsock codes on Windows
    integer(c_int), parameter, public :: OS_EAI_AGAIN = 11002 !! temporary failure in name resolution
    integer(c_int), parameter, public :: OS_EAI_BADFLAGS = 10022 !! invalid `ai_flags`
    integer(c_int), parameter, public :: OS_EAI_FAIL = 11003 !! non-recoverable failure in name resolution
    integer(c_int), parameter, public :: OS_EAI_FAMILY = 10047 !! address family not supported
    integer(c_int), parameter, public :: OS_EAI_MEMORY = 8 !! out of memory
    integer(c_int), parameter, public :: OS_EAI_NONAME = 11001 !! host or service not known
    integer(c_int), parameter, public :: OS_EAI_SERVICE = 10109 !! service not supported for the socket type
    integer(c_int), parameter, public :: OS_EAI_SOCKTYPE = 10044 !! socket type not supported
    integer(c_int), parameter, public :: OS_EAI_NODATA = 11004 !! host has no address
    integer(c_int), parameter, public :: OS_EAI_ADDRFAMILY = SF_UNSUPPORTED !! host has no address in the requested family
    integer(c_int), parameter, public :: OS_EAI_SYSTEM = SF_UNSUPPORTED !! system error (see errno)
    integer(c_int), parameter, public :: OS_EAI_OVERFLOW = SF_UNSUPPORTED !! argument buffer overflow
