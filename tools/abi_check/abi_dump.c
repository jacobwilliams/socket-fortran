/*
 * Dev-only ABI reference dump (not part of the library).
 *
 * Prints NAME=value for every platform constant that socket-fortran defines
 * in src/platform/<os>.inc, taken from the real system headers. The script
 * compare.py diffs this against the Fortran side (example/abi_dump.f90).
 * Keep the names in the same order as the .inc files.
 */

#include <stdio.h>

#ifdef _WIN32
#include <winsock2.h>
#include <ws2tcpip.h>
#else
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <sys/socket.h>
#endif

/** Print one constant as NAME=value. */
#define DUMP(name, value) printf("%s=%lld\n", (name), (long long)(value))

int main(void)
{
#ifdef _WIN32
    DUMP("sizeof_handle", sizeof(SOCKET));
#else
    DUMP("sizeof_handle", sizeof(int));
#endif

    DUMP("AF_UNSPEC", AF_UNSPEC);
    DUMP("AF_UNIX", AF_UNIX);
    DUMP("AF_INET", AF_INET);
    DUMP("AF_INET6", AF_INET6);

    DUMP("SOCK_STREAM", SOCK_STREAM);
    DUMP("SOCK_DGRAM", SOCK_DGRAM);
    DUMP("SOCK_RAW", SOCK_RAW);

    DUMP("IPPROTO_IP", IPPROTO_IP);
    DUMP("IPPROTO_TCP", IPPROTO_TCP);
    DUMP("IPPROTO_UDP", IPPROTO_UDP);
    DUMP("IPPROTO_IPV6", IPPROTO_IPV6);

    DUMP("SOL_SOCKET", SOL_SOCKET);
    DUMP("SO_REUSEADDR", SO_REUSEADDR);
    DUMP("SO_TYPE", SO_TYPE);
    DUMP("SO_ERROR", SO_ERROR);
    DUMP("SO_KEEPALIVE", SO_KEEPALIVE);

#ifdef _WIN32
    DUMP("FIONBIO", (long)FIONBIO); /* u_long in the header; Fortran holds it as a signed 32-bit long */

    DUMP("OS_EINTR", WSAEINTR);
    DUMP("OS_EBADF", WSAEBADF);
    DUMP("OS_EINVAL", WSAEINVAL);
    DUMP("OS_EWOULDBLOCK", WSAEWOULDBLOCK);
    DUMP("OS_EINPROGRESS", WSAEINPROGRESS);
    DUMP("OS_ENOTSOCK", WSAENOTSOCK);
    DUMP("OS_EAFNOSUPPORT", WSAEAFNOSUPPORT);
    DUMP("OS_ECONNREFUSED", WSAECONNREFUSED);
#else
    DUMP("F_GETFD", F_GETFD);
    DUMP("F_SETFD", F_SETFD);
    DUMP("F_GETFL", F_GETFL);
    DUMP("F_SETFL", F_SETFL);
    DUMP("O_NONBLOCK", O_NONBLOCK);
    DUMP("FD_CLOEXEC", FD_CLOEXEC);

    DUMP("OS_EINTR", EINTR);
    DUMP("OS_EBADF", EBADF);
    DUMP("OS_EINVAL", EINVAL);
    DUMP("OS_EWOULDBLOCK", EWOULDBLOCK);
    DUMP("OS_EINPROGRESS", EINPROGRESS);
    DUMP("OS_ENOTSOCK", ENOTSOCK);
    DUMP("OS_EAFNOSUPPORT", EAFNOSUPPORT);
    DUMP("OS_ECONNREFUSED", ECONNREFUSED);
#endif

    return 0;
}
