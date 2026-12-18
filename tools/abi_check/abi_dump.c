/*
 * Dev-only ABI reference dump (not part of the library).
 *
 * Prints NAME=value for every platform constant that socket-fortran defines
 * in src/platform/<os>.inc, taken from the real system headers. The script
 * compare.py diffs this against the Fortran side (example/abi_dump.f90).
 * Keep the names in the same order as the .inc files.
 */

#include <stddef.h>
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
    DUMP("SHUT_RD", SD_RECEIVE);
    DUMP("SHUT_WR", SD_SEND);
    DUMP("SHUT_RDWR", SD_BOTH);
#else
    DUMP("SHUT_RD", SHUT_RD);
    DUMP("SHUT_WR", SHUT_WR);
    DUMP("SHUT_RDWR", SHUT_RDWR);
#endif
    DUMP("MSG_OOB", MSG_OOB);
    DUMP("MSG_PEEK", MSG_PEEK);
    DUMP("MSG_DONTROUTE", MSG_DONTROUTE);
    DUMP("MSG_WAITALL", MSG_WAITALL);
#ifdef MSG_NOSIGNAL
    DUMP("MSG_NOSIGNAL", MSG_NOSIGNAL);
#endif
#ifdef SO_NOSIGPIPE
    DUMP("SO_NOSIGPIPE", SO_NOSIGPIPE);
#endif

    /* sockaddr layout (sf_sockaddr encodes these structures byte by byte) */
#ifdef SIN6_LEN
    DUMP("SOCKADDR_HAS_LEN", 1); /* BSD: sockaddr starts with a uint8 length */
#else
    DUMP("SOCKADDR_HAS_LEN", 0);
#endif
    DUMP("SOCKADDR_STORAGE_SIZE", sizeof(struct sockaddr_storage));
    DUMP("SOCKADDR_IN_SIZE", sizeof(struct sockaddr_in));
    DUMP("SOCKADDR_IN6_SIZE", sizeof(struct sockaddr_in6));
    DUMP("OFFSET_SIN_PORT", offsetof(struct sockaddr_in, sin_port));
    DUMP("OFFSET_SIN_ADDR", offsetof(struct sockaddr_in, sin_addr));
    DUMP("OFFSET_SIN6_PORT", offsetof(struct sockaddr_in6, sin6_port));
    DUMP("OFFSET_SIN6_FLOWINFO", offsetof(struct sockaddr_in6, sin6_flowinfo));
    DUMP("OFFSET_SIN6_ADDR", offsetof(struct sockaddr_in6, sin6_addr));
    DUMP("OFFSET_SIN6_SCOPE_ID", offsetof(struct sockaddr_in6, sin6_scope_id));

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
    DUMP("OS_ECONNRESET", WSAECONNRESET);
    DUMP("OS_ECONNABORTED", WSAECONNABORTED);
    DUMP("OS_ENOTCONN", WSAENOTCONN);
    DUMP("OS_EISCONN", WSAEISCONN);
    DUMP("OS_EADDRINUSE", WSAEADDRINUSE);
    DUMP("OS_EADDRNOTAVAIL", WSAEADDRNOTAVAIL);
    DUMP("OS_ENETUNREACH", WSAENETUNREACH);
    DUMP("OS_EHOSTUNREACH", WSAEHOSTUNREACH);
    DUMP("OS_ETIMEDOUT", WSAETIMEDOUT);
    DUMP("OS_EMSGSIZE", WSAEMSGSIZE);
    DUMP("OS_EALREADY", WSAEALREADY);
    DUMP("OS_EACCES", WSAEACCES);
    DUMP("OS_EPROTONOSUPPORT", WSAEPROTONOSUPPORT);
    DUMP("OS_ENOPROTOOPT", WSAENOPROTOOPT);
    DUMP("OS_EOPNOTSUPP", WSAEOPNOTSUPP);
    DUMP("OS_EMFILE", WSAEMFILE);
    DUMP("OS_ENOBUFS", WSAENOBUFS);
    DUMP("OS_ENETDOWN", WSAENETDOWN);
    DUMP("OS_ENETRESET", WSAENETRESET);
    DUMP("OS_EHOSTDOWN", WSAEHOSTDOWN);
    DUMP("OS_EFAULT", WSAEFAULT);
    DUMP("OS_EDESTADDRREQ", WSAEDESTADDRREQ);
    DUMP("OS_EPROTOTYPE", WSAEPROTOTYPE);
    DUMP("OS_ESOCKTNOSUPPORT", WSAESOCKTNOSUPPORT);
    DUMP("OS_ESHUTDOWN", WSAESHUTDOWN);
    DUMP("HANDLE_FLAG_INHERIT", HANDLE_FLAG_INHERIT);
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
    DUMP("OS_EPIPE", EPIPE);
    DUMP("OS_ECONNRESET", ECONNRESET);
    DUMP("OS_ECONNABORTED", ECONNABORTED);
    DUMP("OS_ENOTCONN", ENOTCONN);
    DUMP("OS_EISCONN", EISCONN);
    DUMP("OS_EADDRINUSE", EADDRINUSE);
    DUMP("OS_EADDRNOTAVAIL", EADDRNOTAVAIL);
    DUMP("OS_ENETUNREACH", ENETUNREACH);
    DUMP("OS_EHOSTUNREACH", EHOSTUNREACH);
    DUMP("OS_ETIMEDOUT", ETIMEDOUT);
    DUMP("OS_EMSGSIZE", EMSGSIZE);
    DUMP("OS_EALREADY", EALREADY);
    DUMP("OS_EACCES", EACCES);
    DUMP("OS_EPROTONOSUPPORT", EPROTONOSUPPORT);
    DUMP("OS_ENOPROTOOPT", ENOPROTOOPT);
    DUMP("OS_EOPNOTSUPP", EOPNOTSUPP);
    DUMP("OS_ENOTSUP", ENOTSUP);
    DUMP("OS_EMFILE", EMFILE);
    DUMP("OS_ENOBUFS", ENOBUFS);
    DUMP("OS_ENETDOWN", ENETDOWN);
    DUMP("OS_ENETRESET", ENETRESET);
    DUMP("OS_EHOSTDOWN", EHOSTDOWN);
    DUMP("OS_EFAULT", EFAULT);
    DUMP("OS_EDESTADDRREQ", EDESTADDRREQ);
    DUMP("OS_EPROTOTYPE", EPROTOTYPE);
    DUMP("OS_ESOCKTNOSUPPORT", ESOCKTNOSUPPORT);
    DUMP("OS_ESHUTDOWN", ESHUTDOWN);
#endif

    return 0;
}
