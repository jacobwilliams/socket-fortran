program abi_dump
    !! Developer tool: print every platform constant as `NAME=value`.
    !!
    !! `pixi run abi-check` compares this output with the same names read from
    !! the system C headers (`tools/abi_check/abi_dump.c`). Constants with the
    !! value `SF_UNSUPPORTED` (-1) are not used on this platform and are skipped
    !! by the comparison.

    use iso_fortran_env, only: int64
    use sf_platform
    use sf_sockaddr, only: SOCKADDR_STORAGE_SIZE, SOCKADDR_IN_SIZE, SOCKADDR_IN6_SIZE, OFFSET_SIN_PORT, &
                           OFFSET_SIN_ADDR, OFFSET_SIN6_PORT, OFFSET_SIN6_FLOWINFO, OFFSET_SIN6_ADDR, &
                           OFFSET_SIN6_SCOPE_ID

    implicit none

    call dump("sizeof_handle", int(storage_size(INVALID_HANDLE) / 8, int64))

    call dump("AF_UNSPEC", int(AF_UNSPEC, int64))
    call dump("AF_UNIX", int(AF_UNIX, int64))
    call dump("AF_INET", int(AF_INET, int64))
    call dump("AF_INET6", int(AF_INET6, int64))

    call dump("SOCK_STREAM", int(SOCK_STREAM, int64))
    call dump("SOCK_DGRAM", int(SOCK_DGRAM, int64))
    call dump("SOCK_RAW", int(SOCK_RAW, int64))

    call dump("IPPROTO_IP", int(IPPROTO_IP, int64))
    call dump("IPPROTO_TCP", int(IPPROTO_TCP, int64))
    call dump("IPPROTO_UDP", int(IPPROTO_UDP, int64))
    call dump("IPPROTO_IPV6", int(IPPROTO_IPV6, int64))

    call dump("SOL_SOCKET", int(SOL_SOCKET, int64))
    call dump("SO_REUSEADDR", int(SO_REUSEADDR, int64))
    call dump("SO_TYPE", int(SO_TYPE, int64))
    call dump("SO_ERROR", int(SO_ERROR, int64))
    call dump("SO_KEEPALIVE", int(SO_KEEPALIVE, int64))

    call dump("SHUT_RD", int(SHUT_RD, int64))
    call dump("SHUT_WR", int(SHUT_WR, int64))
    call dump("SHUT_RDWR", int(SHUT_RDWR, int64))
    call dump("MSG_OOB", int(MSG_OOB, int64))
    call dump("MSG_PEEK", int(MSG_PEEK, int64))
    call dump("MSG_DONTROUTE", int(MSG_DONTROUTE, int64))
    call dump("MSG_WAITALL", int(MSG_WAITALL, int64))
    call dump("MSG_NOSIGNAL", int(MSG_NOSIGNAL, int64))
    call dump("SO_NOSIGPIPE", int(SO_NOSIGPIPE, int64))

    call dump("SOCKADDR_HAS_LEN", merge(1_int64, 0_int64, SOCKADDR_HAS_LEN))
    call dump("SOCKADDR_STORAGE_SIZE", int(SOCKADDR_STORAGE_SIZE, int64))
    call dump("SOCKADDR_IN_SIZE", int(SOCKADDR_IN_SIZE, int64))
    call dump("SOCKADDR_IN6_SIZE", int(SOCKADDR_IN6_SIZE, int64))
    call dump("OFFSET_SIN_PORT", int(OFFSET_SIN_PORT, int64))
    call dump("OFFSET_SIN_ADDR", int(OFFSET_SIN_ADDR, int64))
    call dump("OFFSET_SIN6_PORT", int(OFFSET_SIN6_PORT, int64))
    call dump("OFFSET_SIN6_FLOWINFO", int(OFFSET_SIN6_FLOWINFO, int64))
    call dump("OFFSET_SIN6_ADDR", int(OFFSET_SIN6_ADDR, int64))
    call dump("OFFSET_SIN6_SCOPE_ID", int(OFFSET_SIN6_SCOPE_ID, int64))
    call dump("HANDLE_FLAG_INHERIT", int(HANDLE_FLAG_INHERIT, int64))

    call dump("F_GETFD", int(F_GETFD, int64))
    call dump("F_SETFD", int(F_SETFD, int64))
    call dump("F_GETFL", int(F_GETFL, int64))
    call dump("F_SETFL", int(F_SETFL, int64))
    call dump("O_NONBLOCK", int(O_NONBLOCK, int64))
    call dump("FD_CLOEXEC", int(FD_CLOEXEC, int64))
    call dump("FIONBIO", int(FIONBIO, int64))

    call dump("OS_EINTR", int(OS_EINTR, int64))
    call dump("OS_EBADF", int(OS_EBADF, int64))
    call dump("OS_EINVAL", int(OS_EINVAL, int64))
    call dump("OS_EWOULDBLOCK", int(OS_EWOULDBLOCK, int64))
    call dump("OS_EINPROGRESS", int(OS_EINPROGRESS, int64))
    call dump("OS_ENOTSOCK", int(OS_ENOTSOCK, int64))
    call dump("OS_EAFNOSUPPORT", int(OS_EAFNOSUPPORT, int64))
    call dump("OS_ECONNREFUSED", int(OS_ECONNREFUSED, int64))
    call dump("OS_EPIPE", int(OS_EPIPE, int64))
    call dump("OS_ECONNRESET", int(OS_ECONNRESET, int64))
    call dump("OS_ECONNABORTED", int(OS_ECONNABORTED, int64))
    call dump("OS_ENOTCONN", int(OS_ENOTCONN, int64))
    call dump("OS_EISCONN", int(OS_EISCONN, int64))
    call dump("OS_EADDRINUSE", int(OS_EADDRINUSE, int64))
    call dump("OS_EADDRNOTAVAIL", int(OS_EADDRNOTAVAIL, int64))
    call dump("OS_ENETUNREACH", int(OS_ENETUNREACH, int64))
    call dump("OS_EHOSTUNREACH", int(OS_EHOSTUNREACH, int64))
    call dump("OS_ETIMEDOUT", int(OS_ETIMEDOUT, int64))
    call dump("OS_EMSGSIZE", int(OS_EMSGSIZE, int64))
    call dump("OS_EALREADY", int(OS_EALREADY, int64))
    call dump("OS_EACCES", int(OS_EACCES, int64))
    call dump("OS_EPROTONOSUPPORT", int(OS_EPROTONOSUPPORT, int64))
    call dump("OS_ENOPROTOOPT", int(OS_ENOPROTOOPT, int64))
    call dump("OS_EOPNOTSUPP", int(OS_EOPNOTSUPP, int64))
    call dump("OS_ENOTSUP", int(OS_ENOTSUP, int64))
    call dump("OS_EMFILE", int(OS_EMFILE, int64))
    call dump("OS_ENOBUFS", int(OS_ENOBUFS, int64))
    call dump("OS_ENETDOWN", int(OS_ENETDOWN, int64))
    call dump("OS_ENETRESET", int(OS_ENETRESET, int64))
    call dump("OS_EHOSTDOWN", int(OS_EHOSTDOWN, int64))
    call dump("OS_EFAULT", int(OS_EFAULT, int64))
    call dump("OS_EDESTADDRREQ", int(OS_EDESTADDRREQ, int64))
    call dump("OS_EPROTOTYPE", int(OS_EPROTOTYPE, int64))
    call dump("OS_ESOCKTNOSUPPORT", int(OS_ESOCKTNOSUPPORT, int64))
    call dump("OS_ESHUTDOWN", int(OS_ESHUTDOWN, int64))

contains

    subroutine dump(name, value)
        !! Print one constant as `NAME=value`.
        character(len=*), intent(in) :: name !! constant name, as in the C headers
        integer(int64), intent(in) :: value !! constant value

        write (*, "(a, '=', i0)") name, value
    end subroutine dump

end program abi_dump
