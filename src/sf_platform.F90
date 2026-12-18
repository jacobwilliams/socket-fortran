module sf_platform
    !! Platform-specific constants and kinds.
    !!
    !! This is one of only two preprocessed Fortran files in socket-fortran
    !! (the other is `sf_c_api.F90`). Exactly one of the macros `SF_LINUX`,
    !! `SF_MACOS`, `SF_FREEBSD` or `SF_WINDOWS` must be defined. fpm defines
    !! it automatically through the `platform` feature in `fpm.toml`.
    !!
    !! The values live in `src/platform/<os>.inc`. Every public name is
    !! defined on every platform. A constant that a platform does not provide
    !! has the value `SF_UNSUPPORTED`. `pixi run abi-check` compares the values
    !! with the system C headers.

    use iso_c_binding, only: c_int, c_short, c_long, c_intptr_t, c_size_t, c_ptr, c_null_ptr

    implicit none

    private

    integer(c_int), parameter, public :: SF_UNSUPPORTED = -1 !! value of a constant the platform does not provide

#if (defined(SF_LINUX) + defined(SF_MACOS) + defined(SF_FREEBSD) + defined(SF_WINDOWS)) > 1
#error "socket-fortran: more than one SF_<OS> platform macro is defined"
#endif

#if defined(SF_LINUX)
    include "linux.inc"
#elif defined(SF_MACOS)
    include "macos.inc"
#elif defined(SF_FREEBSD)
    include "freebsd.inc"
#elif defined(SF_WINDOWS)
    include "windows.inc"
#else
#error "socket-fortran: no platform macro defined (expected SF_LINUX, SF_MACOS, SF_FREEBSD or SF_WINDOWS)"
#endif

end module sf_platform
