    ! Linux (glibc and musl; x86-64 and aarch64).
    ! Included by sf_platform.F90. Values are checked by `pixi run abi-check`.

    character(len=*), parameter, public :: SF_PLATFORM_NAME = "linux" !! platform this build targets
    logical, parameter, public :: SF_IS_WINDOWS = .false. !! true when built for Windows (Winsock2)

    ! socket handles
    integer, parameter, public :: sock_handle_kind = c_int !! kind of an OS socket handle (C `int`)
    integer(sock_handle_kind), parameter, public :: INVALID_HANDLE = -1_sock_handle_kind !! a closed or invalid handle

    ! address families
    integer(c_int), parameter, public :: AF_UNSPEC = 0 !! unspecified address family
    integer(c_int), parameter, public :: AF_UNIX = 1 !! Unix-domain (local) sockets
    integer(c_int), parameter, public :: AF_INET = 2 !! IPv4
    integer(c_int), parameter, public :: AF_INET6 = 10 !! IPv6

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
    integer(c_int), parameter, public :: SOL_SOCKET = 1 !! option level for socket options
    integer(c_int), parameter, public :: SO_REUSEADDR = 2 !! allow reuse of local addresses
    integer(c_int), parameter, public :: SO_TYPE = 3 !! get the socket type
    integer(c_int), parameter, public :: SO_ERROR = 4 !! get and clear the pending socket error
    integer(c_int), parameter, public :: SO_KEEPALIVE = 9 !! send TCP keep-alive probes

    ! shutdown directions, send/receive flags
    integer(c_int), parameter, public :: SHUT_RD = 0 !! `shutdown`: no more receives (Windows `SD_RECEIVE`)
    integer(c_int), parameter, public :: SHUT_WR = 1 !! `shutdown`: no more sends (Windows `SD_SEND`)
    integer(c_int), parameter, public :: SHUT_RDWR = 2 !! `shutdown`: no more sends or receives (Windows `SD_BOTH`)
    integer(c_int), parameter, public :: MSG_OOB = 1 !! send/receive out-of-band data
    integer(c_int), parameter, public :: MSG_PEEK = 2 !! receive without removing the data from the queue
    integer(c_int), parameter, public :: MSG_DONTROUTE = 4 !! send without using routing tables
    integer(c_int), parameter, public :: MSG_WAITALL = 256 !! block until the full request is satisfied
    integer(c_int), parameter, public :: MSG_NOSIGNAL = 16384 !! do not raise `SIGPIPE` on a broken stream (POSIX)
    integer(c_int), parameter, public :: SO_NOSIGPIPE = SF_UNSUPPORTED !! socket option: never raise `SIGPIPE` (macOS, FreeBSD)

    ! internal: SIGPIPE suppression, sockaddr layout, handle inheritance
    integer(c_int), parameter, public :: SF_SEND_FLAGS = MSG_NOSIGNAL !! flags added to every send (to avoid `SIGPIPE`)
    logical, parameter, public :: SOCKADDR_HAS_LEN = .false. !! true if `sockaddr` starts with a `uint8` length byte (BSD)
    integer(c_int), parameter, public :: HANDLE_FLAG_INHERIT = SF_UNSUPPORTED !! Windows `SetHandleInformation` flag (Windows only)

    ! POSIX file control (internal)
    integer(c_int), parameter, public :: F_GETFD = 1 !! `fcntl` command: get descriptor flags
    integer(c_int), parameter, public :: F_SETFD = 2 !! `fcntl` command: set descriptor flags
    integer(c_int), parameter, public :: F_GETFL = 3 !! `fcntl` command: get file status flags
    integer(c_int), parameter, public :: F_SETFL = 4 !! `fcntl` command: set file status flags
    integer(c_int), parameter, public :: O_NONBLOCK = 2048 !! non-blocking file status flag
    integer(c_int), parameter, public :: FD_CLOEXEC = 1 !! close-on-exec descriptor flag
    integer(c_long), parameter, public :: FIONBIO = -1_c_long !! Winsock `ioctlsocket` command (unused here)

    ! OS error codes (errno values; internal, see sf_errors for the portable codes)
    integer(c_int), parameter, public :: OS_EINTR = 4 !! interrupted system call
    integer(c_int), parameter, public :: OS_EBADF = 9 !! bad file descriptor
    integer(c_int), parameter, public :: OS_EINVAL = 22 !! invalid argument
    integer(c_int), parameter, public :: OS_EWOULDBLOCK = 11 !! operation would block (same as EAGAIN)
    integer(c_int), parameter, public :: OS_EINPROGRESS = 115 !! operation now in progress
    integer(c_int), parameter, public :: OS_ENOTSOCK = 88 !! not a socket
    integer(c_int), parameter, public :: OS_EAFNOSUPPORT = 97 !! address family not supported
    integer(c_int), parameter, public :: OS_ECONNREFUSED = 111 !! connection refused
    integer(c_int), parameter, public :: OS_EPIPE = 32 !! broken pipe (no Winsock equivalent)
    integer(c_int), parameter, public :: OS_ECONNRESET = 104 !! connection reset by peer
    integer(c_int), parameter, public :: OS_ECONNABORTED = 103 !! connection aborted
    integer(c_int), parameter, public :: OS_ENOTCONN = 107 !! socket is not connected
    integer(c_int), parameter, public :: OS_EISCONN = 106 !! socket is already connected
    integer(c_int), parameter, public :: OS_EADDRINUSE = 98 !! address already in use
    integer(c_int), parameter, public :: OS_EADDRNOTAVAIL = 99 !! cannot assign requested address
    integer(c_int), parameter, public :: OS_ENETUNREACH = 101 !! network is unreachable
    integer(c_int), parameter, public :: OS_EHOSTUNREACH = 113 !! no route to host
    integer(c_int), parameter, public :: OS_ETIMEDOUT = 110 !! connection timed out
    integer(c_int), parameter, public :: OS_EMSGSIZE = 90 !! message too long
    integer(c_int), parameter, public :: OS_EALREADY = 114 !! operation already in progress
    integer(c_int), parameter, public :: OS_EACCES = 13 !! permission denied
    integer(c_int), parameter, public :: OS_EPROTONOSUPPORT = 93 !! protocol not supported
    integer(c_int), parameter, public :: OS_ENOPROTOOPT = 92 !! protocol not available (bad socket option)
    integer(c_int), parameter, public :: OS_EOPNOTSUPP = 95 !! operation not supported on socket
    integer(c_int), parameter, public :: OS_ENOTSUP = 95 !! operation not supported (same as EOPNOTSUPP except on macOS)
    integer(c_int), parameter, public :: OS_EMFILE = 24 !! too many open files
    integer(c_int), parameter, public :: OS_ENOBUFS = 105 !! no buffer space available
    integer(c_int), parameter, public :: OS_ENETDOWN = 100 !! network is down
    integer(c_int), parameter, public :: OS_ENETRESET = 102 !! network dropped connection on reset
    integer(c_int), parameter, public :: OS_EHOSTDOWN = 112 !! host is down
    integer(c_int), parameter, public :: OS_EFAULT = 14 !! bad address
    integer(c_int), parameter, public :: OS_EDESTADDRREQ = 89 !! destination address required
    integer(c_int), parameter, public :: OS_EPROTOTYPE = 91 !! protocol wrong type for socket
    integer(c_int), parameter, public :: OS_ESOCKTNOSUPPORT = 94 !! socket type not supported
    integer(c_int), parameter, public :: OS_ESHUTDOWN = 108 !! cannot send after socket shutdown
