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
