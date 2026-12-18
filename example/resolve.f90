program resolve
    !! Resolve a host name with `getaddrinfo` and print every address, in the
    !! order the OS prefers (similar to `getent ahosts`).
    !!
    !! Usage: `resolve host [service]` (service: a name such as `http`, or a port)
    !!
    !! Also shows `getnameinfo` (reverse lookup of the first address) and
    !! error handling: an unknown host is reported, not fatal.

    use, intrinsic :: iso_fortran_env, only: output_unit, error_unit
    use socket_fortran

    implicit none

    type(addrinfo_type), allocatable :: results(:)
    type(socket_error_type) :: err
    character(len=256) :: host
    character(len=64) :: service
    character(len=:), allocatable :: name
    character(len=:), allocatable :: port_name
    integer :: i

    if (command_argument_count() < 1) then
        write (error_unit, "(a)") "usage: resolve host [service]"
        error stop 2
    end if
    call get_command_argument(1, host)
    service = ""
    if (command_argument_count() >= 2) call get_command_argument(2, service)

    call getaddrinfo(results, trim(host), trim(service), flags=AI_CANONNAME, err=err)
    if (.not. err%ok()) then
        write (error_unit, "(a)") "resolve: "//err%message
        error stop 1
    end if

    if (size(results) > 0) then
        if (len(results(1)%canonname) > 0) write (output_unit, "(a)") "canonical name: "//results(1)%canonname
    end if
    do i = 1, size(results)
        write (output_unit, "(a, 2x, a, 2x, a)") family_name(results(i)%family), &
            type_name(results(i)%socktype), results(i)%addr%to_string()
    end do

    if (size(results) > 0) then
        call getnameinfo(results(1)%addr, name, port_name, err=err)
        if (err%ok()) then
            write (output_unit, "(a)") "reverse lookup of the first address: "//name//" (service "//port_name//")"
        else
            write (output_unit, "(a)") "reverse lookup failed: "//err%message
        end if
    end if

contains

    function family_name(family) result(name)
        !! A short name for an address family.
        integer, intent(in) :: family !! the family, e.g. `AF_INET`
        character(len=4) :: name !! `IPv4`, `IPv6` or `?`

        if (family == AF_INET) then
            name = "IPv4"
        else if (family == AF_INET6) then
            name = "IPv6"
        else
            name = "?"
        end if
    end function family_name

    function type_name(socktype) result(name)
        !! A short name for a socket type.
        integer, intent(in) :: socktype !! the type, e.g. `SOCK_STREAM`
        character(len=6) :: name !! `stream`, `dgram`, `raw` or `?`

        if (socktype == SOCK_STREAM) then
            name = "stream"
        else if (socktype == SOCK_DGRAM) then
            name = "dgram"
        else if (socktype == SOCK_RAW) then
            name = "raw"
        else
            name = "?"
        end if
    end function type_name

end program resolve
