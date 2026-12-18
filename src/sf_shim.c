/*
 * socket-fortran: the complete C part of the library (see plan.md, section 3).
 *
 * Standard Fortran cannot do two things the POSIX socket layer needs:
 *   1. call a variadic C function (fcntl), and
 *   2. read or write errno, which is a C macro for thread-local storage.
 * This file provides non-variadic, non-macro entry points for exactly those.
 * Everything else is written in Fortran. On Windows no C is needed
 * (Winsock has WSAGetLastError and the non-variadic ioctlsocket), so this
 * file compiles to an empty object there.
 */

#ifndef _WIN32

#include <errno.h>
#include <fcntl.h>

/**
 * Call fcntl(fd, cmd, arg) with an int third argument.
 * Used for F_GETFL/F_SETFL (O_NONBLOCK) and F_GETFD/F_SETFD (FD_CLOEXEC).
 * @param fd   file descriptor
 * @param cmd  fcntl command, e.g. F_SETFL
 * @param arg  integer argument for the command (ignored by F_GETFL/F_GETFD)
 * @return     the fcntl result; -1 on error with errno set
 */
int sf_fcntl_int(int fd, int cmd, int arg)
{
    return fcntl(fd, cmd, arg);
}

/**
 * Return the calling thread's errno.
 * @return the current errno value
 */
int sf_errno(void)
{
    return errno;
}

/**
 * Set the calling thread's errno.
 * @param value the new errno value
 */
void sf_set_errno(int value)
{
    errno = value;
}

#else

/* ISO C forbids an empty translation unit. */
typedef int sf_shim_unused_on_windows;

#endif
