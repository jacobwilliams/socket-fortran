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
    integer(c_int), parameter, public :: SO_KEEPALIVE = 8 !! send TCP keep-alive probes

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
