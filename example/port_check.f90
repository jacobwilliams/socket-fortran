program port_check
    !! Check whether TCP ports accept connections, with a timeout.
    !!
    !! Usage: `port_check host port [port ...] [-t seconds]`
    !!
    !! Prints one line per port: `open`, `closed` (connection refused),
    !! `timed out` (no answer: often a firewall), or the error. The timeout
    !! (default 2 seconds) applies to each address `host` resolves to.
    !! Shows `create_connection` with a timeout and how to tell errors apart.

    use, intrinsic :: iso_fortran_env, only: output_unit, error_unit
    use socket_fortran

    implicit none

    type(socket_type) :: sock
    type(socket_error_type) :: err
    character(len=256) :: arg
    character(len=:), allocatable :: host
    character(len=:), allocatable :: status
    real(dp) :: timeout
    integer, allocatable :: ports(:)
    integer :: nports
    integer :: i
    integer :: ios

    if (command_argument_count() < 2) then
        write (error_unit, "(a)") "usage: port_check host port [port ...] [-t seconds]"
        error stop 2
    end if
    call get_command_argument(1, arg)
    host = trim(arg)
    timeout = 2.0_dp
    allocate (ports(command_argument_count()))
    nports = 0
    i = 2
    do while (i <= command_argument_count())
        call get_command_argument(i, arg)
        if (arg == "-t") then
            i = i + 1
            call get_command_argument(i, arg)
            read (arg, *, iostat=ios) timeout
            if (ios /= 0) error stop "port_check: bad timeout"
        else
            nports = nports + 1
            read (arg, *, iostat=ios) ports(nports)
            if (ios /= 0) error stop "port_check: bad port number"
        end if
        i = i + 1
    end do

    do i = 1, nports
        call create_connection(sock, host, ports(i), timeout, err=err)
        if (err%ok()) then
            status = "open"
            call sock%close()
        else if (err%code == SF_ECONNREFUSED) then
            status = "closed"
        else if (err%is_timeout()) then
            status = "timed out"
        else
            status = socket_error_name(err%code)
            if (allocated(err%message)) status = status//": "//err%message
        end if
        write (output_unit, "(a, ':', i0, 1x, a)") host, ports(i), status
    end do

end program port_check
