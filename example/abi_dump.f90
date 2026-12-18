program abi_dump
    !! Developer tool: print every platform constant as `NAME=value`.
    !!
    !! `pixi run abi-check` compares this output with the same names read from
    !! the system C headers (`tools/abi_check/abi_dump.c`). Constants with the
    !! value `SF_UNSUPPORTED` (-1) that the C headers do not define are not used
    !! on this platform and are skipped by the comparison.

    use iso_fortran_env, only: int64
    use iso_c_binding, only: c_intptr_t, c_ptr, c_loc, c_sizeof
    use sf_platform
    use sf_sockaddr, only: SOCKADDR_STORAGE_SIZE, SOCKADDR_IN_SIZE, SOCKADDR_IN6_SIZE, OFFSET_SIN_PORT, &
                           OFFSET_SIN_ADDR, OFFSET_SIN6_PORT, OFFSET_SIN6_FLOWINFO, OFFSET_SIN6_ADDR, &
                           OFFSET_SIN6_SCOPE_ID, OFFSET_SUN_PATH, SOCKADDR_UN_SIZE
    use sf_options, only: SIZEOF_IP_MREQ, SIZEOF_IPV6_MREQ, OFFSET_IPV6MR_INTERFACE

    implicit none

    type(c_addrinfo_type), target :: ai
    type(c_pollfd_type), target :: pfd
    type(c_linger_type), target :: linger
    integer(nfds_kind) :: nfds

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
    call dump("SO_REUSEPORT", int(SO_REUSEPORT, int64))
    call dump("IPV6_V6ONLY", int(IPV6_V6ONLY, int64))
    call dump("SO_BROADCAST", int(SO_BROADCAST, int64))
    call dump("SO_DONTROUTE", int(SO_DONTROUTE, int64))
    call dump("SO_LINGER", int(SO_LINGER, int64))
    call dump("SO_OOBINLINE", int(SO_OOBINLINE, int64))
    call dump("SO_SNDBUF", int(SO_SNDBUF, int64))
    call dump("SO_RCVBUF", int(SO_RCVBUF, int64))
    call dump("SO_RCVLOWAT", int(SO_RCVLOWAT, int64))
    call dump("SO_ACCEPTCONN", int(SO_ACCEPTCONN, int64))
    call dump("SO_EXCLUSIVEADDRUSE", int(SO_EXCLUSIVEADDRUSE, int64))
    call dump("TCP_NODELAY", int(TCP_NODELAY, int64))
    call dump("TCP_KEEPIDLE", int(TCP_KEEPIDLE, int64))
    call dump("TCP_KEEPINTVL", int(TCP_KEEPINTVL, int64))
    call dump("TCP_KEEPCNT", int(TCP_KEEPCNT, int64))
    call dump("IP_TOS", int(IP_TOS, int64))
    call dump("IP_TTL", int(IP_TTL, int64))
    call dump("IP_MULTICAST_IF", int(IP_MULTICAST_IF, int64))
    call dump("IP_MULTICAST_TTL", int(IP_MULTICAST_TTL, int64))
    call dump("IP_MULTICAST_LOOP", int(IP_MULTICAST_LOOP, int64))
    call dump("IP_ADD_MEMBERSHIP", int(IP_ADD_MEMBERSHIP, int64))
    call dump("IP_DROP_MEMBERSHIP", int(IP_DROP_MEMBERSHIP, int64))
    call dump("IPV6_UNICAST_HOPS", int(IPV6_UNICAST_HOPS, int64))
    call dump("IPV6_MULTICAST_IF", int(IPV6_MULTICAST_IF, int64))
    call dump("IPV6_MULTICAST_HOPS", int(IPV6_MULTICAST_HOPS, int64))
    call dump("IPV6_MULTICAST_LOOP", int(IPV6_MULTICAST_LOOP, int64))
    call dump("IPV6_JOIN_GROUP", int(IPV6_JOIN_GROUP, int64))
    call dump("IPV6_LEAVE_GROUP", int(IPV6_LEAVE_GROUP, int64))

    call dump("SIZEOF_LINGER", int(c_sizeof(linger), int64))
    call dump("OFFSET_L_LINGER", int(transfer(c_loc(linger%l_linger), 0_c_intptr_t) - &
                                     transfer(c_loc(linger), 0_c_intptr_t), int64))
    call dump("SIZEOF_L_LINGER", int(c_sizeof(linger%l_linger), int64))
    call dump("SIZEOF_IP_MREQ", int(SIZEOF_IP_MREQ, int64))
    call dump("OFFSET_IMR_INTERFACE", 4_int64)
    call dump("SIZEOF_IPV6_MREQ", int(SIZEOF_IPV6_MREQ, int64))
    call dump("OFFSET_IPV6MR_INTERFACE", int(OFFSET_IPV6MR_INTERFACE, int64))
    call dump("SUN_PATH_SIZE", int(SUN_PATH_SIZE, int64))
    call dump("SOCKADDR_UN_SIZE", int(SOCKADDR_UN_SIZE, int64))
    call dump("OFFSET_SUN_PATH", int(OFFSET_SUN_PATH, int64))
    call dump("IF_NAMESIZE", int(IF_NAMESIZE, int64))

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

    call dump("AI_PASSIVE", int(AI_PASSIVE, int64))
    call dump("AI_CANONNAME", int(AI_CANONNAME, int64))
    call dump("AI_NUMERICHOST", int(AI_NUMERICHOST, int64))
    call dump("AI_NUMERICSERV", int(AI_NUMERICSERV, int64))
    call dump("AI_V4MAPPED", int(AI_V4MAPPED, int64))
    call dump("AI_ALL", int(AI_ALL, int64))
    call dump("AI_ADDRCONFIG", int(AI_ADDRCONFIG, int64))
    call dump("NI_NUMERICHOST", int(NI_NUMERICHOST, int64))
    call dump("NI_NUMERICSERV", int(NI_NUMERICSERV, int64))
    call dump("NI_NOFQDN", int(NI_NOFQDN, int64))
    call dump("NI_NAMEREQD", int(NI_NAMEREQD, int64))
    call dump("NI_DGRAM", int(NI_DGRAM, int64))
    call dump("NI_MAXHOST", int(NI_MAXHOST, int64))
    call dump("NI_MAXSERV", int(NI_MAXSERV, int64))
    call dump("SIZEOF_ADDRINFO", int(c_sizeof(ai), int64))
    call dump("SIZEOF_AI_ADDRLEN", int(c_sizeof(ai%ai_addrlen), int64))
    call dump("OFFSET_AI_FLAGS", offset(c_loc(ai%ai_flags)))
    call dump("OFFSET_AI_FAMILY", offset(c_loc(ai%ai_family)))
    call dump("OFFSET_AI_SOCKTYPE", offset(c_loc(ai%ai_socktype)))
    call dump("OFFSET_AI_PROTOCOL", offset(c_loc(ai%ai_protocol)))
    call dump("OFFSET_AI_ADDRLEN", offset(c_loc(ai%ai_addrlen)))
    call dump("OFFSET_AI_CANONNAME", offset(c_loc(ai%ai_canonname)))
    call dump("OFFSET_AI_ADDR", offset(c_loc(ai%ai_addr)))
    call dump("OFFSET_AI_NEXT", offset(c_loc(ai%ai_next)))

    call dump("FD_SET_HEADER_BYTES", int(FD_SET_HEADER_BYTES, int64))
    call dump("SIZEOF_TIMEVAL", int(SIZEOF_TIMEVAL, int64))
    call dump("POLLIN", int(POLLIN, int64))
    call dump("POLLPRI", int(POLLPRI, int64))
    call dump("POLLOUT", int(POLLOUT, int64))
    call dump("POLLERR", int(POLLERR, int64))
    call dump("POLLHUP", int(POLLHUP, int64))
    call dump("POLLNVAL", int(POLLNVAL, int64))
    if (SF_IS_WINDOWS) then
        ! Windows waits with select: poll's types are not used there
        call dump("SIZEOF_NFDS_T", -1_int64)
        call dump("SIZEOF_POLLFD", -1_int64)
        call dump("OFFSET_POLLFD_EVENTS", -1_int64)
        call dump("OFFSET_POLLFD_REVENTS", -1_int64)
    else
        nfds = 0
        call dump("SIZEOF_NFDS_T", int(c_sizeof(nfds), int64))
        call dump("SIZEOF_POLLFD", int(c_sizeof(pfd), int64))
        call dump("OFFSET_POLLFD_EVENTS", pfd_offset(c_loc(pfd%events)))
        call dump("OFFSET_POLLFD_REVENTS", pfd_offset(c_loc(pfd%revents)))
    end if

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
    call dump("OS_ENOENT", int(OS_ENOENT, int64))

    call dump("OS_EAI_AGAIN", int(OS_EAI_AGAIN, int64))
    call dump("OS_EAI_BADFLAGS", int(OS_EAI_BADFLAGS, int64))
    call dump("OS_EAI_FAIL", int(OS_EAI_FAIL, int64))
    call dump("OS_EAI_FAMILY", int(OS_EAI_FAMILY, int64))
    call dump("OS_EAI_MEMORY", int(OS_EAI_MEMORY, int64))
    call dump("OS_EAI_NONAME", int(OS_EAI_NONAME, int64))
    call dump("OS_EAI_SERVICE", int(OS_EAI_SERVICE, int64))
    call dump("OS_EAI_SOCKTYPE", int(OS_EAI_SOCKTYPE, int64))
    call dump("OS_EAI_NODATA", int(OS_EAI_NODATA, int64))
    call dump("OS_EAI_ADDRFAMILY", int(OS_EAI_ADDRFAMILY, int64))
    call dump("OS_EAI_SYSTEM", int(OS_EAI_SYSTEM, int64))
    call dump("OS_EAI_OVERFLOW", int(OS_EAI_OVERFLOW, int64))

contains

    function offset(field) result(bytes)
        !! Byte offset of a field of `ai` from the start of `ai` (C `offsetof`).
        type(c_ptr), intent(in) :: field !! address of the field
        integer(int64) :: bytes !! the offset in bytes

        bytes = int(transfer(field, 0_c_intptr_t) - transfer(c_loc(ai), 0_c_intptr_t), int64)
    end function offset

    function pfd_offset(field) result(bytes)
        !! Byte offset of a field of `pfd` from the start of `pfd` (C `offsetof`).
        type(c_ptr), intent(in) :: field !! address of the field
        integer(int64) :: bytes !! the offset in bytes

        bytes = int(transfer(field, 0_c_intptr_t) - transfer(c_loc(pfd), 0_c_intptr_t), int64)
    end function pfd_offset

    subroutine dump(name, value)
        !! Print one constant as `NAME=value`.
        character(len=*), intent(in) :: name !! constant name, as in the C headers
        integer(int64), intent(in) :: value !! constant value

        write (*, "(a, '=', i0)") name, value
    end subroutine dump

end program abi_dump
