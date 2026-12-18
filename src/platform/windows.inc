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
    integer(c_int), parameter, public :: SO_KEEPALIVE = 8 !! send TCP keep-alive probes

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
