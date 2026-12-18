/*
 * Dev-only ABI reference dump (not part of the library).
 *
 * Prints NAME=value for every platform constant that socket-fortran defines
 * in src/platform/<os>.inc, taken from the real system headers. The script
 * compare.py diffs this against the Fortran side (example/abi_dump.f90).
 * Keep the names in the same order as the .inc files.
 */

#ifndef _WIN32
#define _GNU_SOURCE /* glibc: EAI_NODATA and EAI_ADDRFAMILY */
#endif

#include <stddef.h>
#include <stdio.h>

#ifdef _WIN32
#include <winsock2.h>
#include <ws2tcpip.h>
#include <iphlpapi.h> /* IF_NAMESIZE (netioapi.h) */
#if defined(__has_include)
#if __has_include(<afunix.h>)
#include <afunix.h> /* sockaddr_un, Windows 10 1803+ */
#define SF_HAVE_SOCKADDR_UN 1
#endif
#endif
#else
#define SF_HAVE_SOCKADDR_UN 1
#include <errno.h>
#include <fcntl.h>
#include <net/if.h>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <sys/socket.h>
#include <sys/un.h>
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
#ifdef SO_REUSEPORT
    DUMP("SO_REUSEPORT", SO_REUSEPORT);
#endif
    DUMP("IPV6_V6ONLY", IPV6_V6ONLY);
    DUMP("SO_BROADCAST", SO_BROADCAST);
    DUMP("SO_DONTROUTE", SO_DONTROUTE);
    DUMP("SO_LINGER", SO_LINGER);
    DUMP("SO_OOBINLINE", SO_OOBINLINE);
    DUMP("SO_SNDBUF", SO_SNDBUF);
    DUMP("SO_RCVBUF", SO_RCVBUF);
    DUMP("SO_RCVLOWAT", SO_RCVLOWAT);
    DUMP("SO_ACCEPTCONN", SO_ACCEPTCONN);
#ifdef SO_EXCLUSIVEADDRUSE
    DUMP("SO_EXCLUSIVEADDRUSE", SO_EXCLUSIVEADDRUSE);
#endif
    DUMP("TCP_NODELAY", TCP_NODELAY);
#if defined(TCP_KEEPIDLE)
    DUMP("TCP_KEEPIDLE", TCP_KEEPIDLE);
#elif defined(TCP_KEEPALIVE)
    DUMP("TCP_KEEPIDLE", TCP_KEEPALIVE); /* macOS (and older Windows headers) name it TCP_KEEPALIVE */
#endif
#ifdef TCP_KEEPINTVL
    DUMP("TCP_KEEPINTVL", TCP_KEEPINTVL);
#endif
#ifdef TCP_KEEPCNT
    DUMP("TCP_KEEPCNT", TCP_KEEPCNT);
#endif
    DUMP("IP_TOS", IP_TOS);
    DUMP("IP_TTL", IP_TTL);
    DUMP("IP_MULTICAST_IF", IP_MULTICAST_IF);
    DUMP("IP_MULTICAST_TTL", IP_MULTICAST_TTL);
    DUMP("IP_MULTICAST_LOOP", IP_MULTICAST_LOOP);
    DUMP("IP_ADD_MEMBERSHIP", IP_ADD_MEMBERSHIP);
    DUMP("IP_DROP_MEMBERSHIP", IP_DROP_MEMBERSHIP);
    DUMP("IPV6_UNICAST_HOPS", IPV6_UNICAST_HOPS);
    DUMP("IPV6_MULTICAST_IF", IPV6_MULTICAST_IF);
    DUMP("IPV6_MULTICAST_HOPS", IPV6_MULTICAST_HOPS);
    DUMP("IPV6_MULTICAST_LOOP", IPV6_MULTICAST_LOOP);
#ifdef IPV6_JOIN_GROUP
    DUMP("IPV6_JOIN_GROUP", IPV6_JOIN_GROUP);
    DUMP("IPV6_LEAVE_GROUP", IPV6_LEAVE_GROUP);
#else
    DUMP("IPV6_JOIN_GROUP", IPV6_ADD_MEMBERSHIP);
    DUMP("IPV6_LEAVE_GROUP", IPV6_DROP_MEMBERSHIP);
#endif

    /* option structures and Unix-domain addresses */
    DUMP("SIZEOF_LINGER", sizeof(struct linger));
    DUMP("OFFSET_L_LINGER", offsetof(struct linger, l_linger));
    DUMP("SIZEOF_L_LINGER", sizeof(((struct linger *)0)->l_linger));
    DUMP("SIZEOF_IP_MREQ", sizeof(struct ip_mreq));
    DUMP("OFFSET_IMR_INTERFACE", offsetof(struct ip_mreq, imr_interface));
    DUMP("SIZEOF_IPV6_MREQ", sizeof(struct ipv6_mreq));
    DUMP("OFFSET_IPV6MR_INTERFACE", offsetof(struct ipv6_mreq, ipv6mr_interface));
#ifdef SF_HAVE_SOCKADDR_UN
    DUMP("SUN_PATH_SIZE", sizeof(((struct sockaddr_un *)0)->sun_path));
    DUMP("SOCKADDR_UN_SIZE", sizeof(struct sockaddr_un));
    DUMP("OFFSET_SUN_PATH", offsetof(struct sockaddr_un, sun_path));
#endif
#ifdef IF_NAMESIZE
    DUMP("IF_NAMESIZE", IF_NAMESIZE);
#endif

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

    /* getaddrinfo / getnameinfo */
    DUMP("AI_PASSIVE", AI_PASSIVE);
    DUMP("AI_CANONNAME", AI_CANONNAME);
    DUMP("AI_NUMERICHOST", AI_NUMERICHOST);
    DUMP("AI_NUMERICSERV", AI_NUMERICSERV);
    DUMP("AI_V4MAPPED", AI_V4MAPPED);
    DUMP("AI_ALL", AI_ALL);
    DUMP("AI_ADDRCONFIG", AI_ADDRCONFIG);
    DUMP("NI_NUMERICHOST", NI_NUMERICHOST);
    DUMP("NI_NUMERICSERV", NI_NUMERICSERV);
    DUMP("NI_NOFQDN", NI_NOFQDN);
    DUMP("NI_NAMEREQD", NI_NAMEREQD);
    DUMP("NI_DGRAM", NI_DGRAM);
    DUMP("NI_MAXHOST", NI_MAXHOST);
    DUMP("NI_MAXSERV", NI_MAXSERV);
    DUMP("SIZEOF_ADDRINFO", sizeof(struct addrinfo));
    DUMP("SIZEOF_AI_ADDRLEN", sizeof(((struct addrinfo *)0)->ai_addrlen));
    DUMP("OFFSET_AI_FLAGS", offsetof(struct addrinfo, ai_flags));
    DUMP("OFFSET_AI_FAMILY", offsetof(struct addrinfo, ai_family));
    DUMP("OFFSET_AI_SOCKTYPE", offsetof(struct addrinfo, ai_socktype));
    DUMP("OFFSET_AI_PROTOCOL", offsetof(struct addrinfo, ai_protocol));
    DUMP("OFFSET_AI_ADDRLEN", offsetof(struct addrinfo, ai_addrlen));
    DUMP("OFFSET_AI_CANONNAME", offsetof(struct addrinfo, ai_canonname));
    DUMP("OFFSET_AI_ADDR", offsetof(struct addrinfo, ai_addr));
    DUMP("OFFSET_AI_NEXT", offsetof(struct addrinfo, ai_next));

    /* getaddrinfo error codes (EAI_* on POSIX, WSA* on Windows) */
    DUMP("OS_EAI_AGAIN", EAI_AGAIN);
    DUMP("OS_EAI_BADFLAGS", EAI_BADFLAGS);
    DUMP("OS_EAI_FAIL", EAI_FAIL);
    DUMP("OS_EAI_FAMILY", EAI_FAMILY);
    DUMP("OS_EAI_MEMORY", EAI_MEMORY);
    DUMP("OS_EAI_NONAME", EAI_NONAME);
    DUMP("OS_EAI_SERVICE", EAI_SERVICE);
    DUMP("OS_EAI_SOCKTYPE", EAI_SOCKTYPE);
#ifdef _WIN32
    /* getaddrinfo reports "name exists, but has no address" as WSANO_DATA;
       the header's EAI_NODATA is an alias of EAI_NONAME */
    DUMP("OS_EAI_NODATA", WSANO_DATA);
#else
#ifdef EAI_NODATA
    DUMP("OS_EAI_NODATA", EAI_NODATA);
#endif
#ifdef EAI_ADDRFAMILY
    DUMP("OS_EAI_ADDRFAMILY", EAI_ADDRFAMILY);
#endif
    DUMP("OS_EAI_SYSTEM", EAI_SYSTEM);
    DUMP("OS_EAI_OVERFLOW", EAI_OVERFLOW);
#endif

    /* readiness: poll on POSIX; select on Windows (whose WSAPoll constants
       are deliberately not dumped: socket-fortran does not use them) */
#ifdef _WIN32
    DUMP("FD_SET_HEADER_BYTES", offsetof(fd_set, fd_array));
    DUMP("SIZEOF_TIMEVAL", sizeof(struct timeval));
#else
    DUMP("POLLIN", POLLIN);
    DUMP("POLLPRI", POLLPRI);
    DUMP("POLLOUT", POLLOUT);
    DUMP("POLLERR", POLLERR);
    DUMP("POLLHUP", POLLHUP);
    DUMP("POLLNVAL", POLLNVAL);
    DUMP("SIZEOF_NFDS_T", sizeof(nfds_t));
    DUMP("SIZEOF_POLLFD", sizeof(struct pollfd));
    DUMP("OFFSET_POLLFD_EVENTS", offsetof(struct pollfd, events));
    DUMP("OFFSET_POLLFD_REVENTS", offsetof(struct pollfd, revents));
#endif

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
    DUMP("OS_ENOENT", ERROR_FILE_NOT_FOUND); /* from DeleteFileA (GetLastError) */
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
    DUMP("OS_ENOENT", ENOENT);
#endif

    return 0;
}
