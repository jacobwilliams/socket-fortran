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
