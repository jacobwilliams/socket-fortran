module sf_kinds
    !! Kind parameters used throughout socket-fortran.

    use iso_fortran_env, only: int8, int16, int32, int64, real32, real64

    implicit none

    private

    integer, parameter, public :: dp = real64 !! double precision real kind (used for timeouts, in seconds)

    public :: int8, int16, int32, int64, real32, real64

end module sf_kinds
