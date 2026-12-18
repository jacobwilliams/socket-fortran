program http_get
    !! Minimal HTTP/1.1 client: fetches one page and prints the whole
    !! response (status line, headers and body).
    !!
    !! Usage: `http_get host [port [path]]` (defaults: port 80, path `/`)
    !!
    !! Shows `create_connection`, which resolves the host and tries each of
    !! its addresses (IPv4 and IPv6) in turn. Plain HTTP only, no TLS.

    use, intrinsic :: iso_fortran_env, only: output_unit, error_unit
    use socket_fortran

    implicit none

    character(len=*), parameter :: CRLF = char(13)//char(10) !! HTTP line ending
    type(socket_type) :: s
    type(socket_error_type) :: err
    character(len=256) :: host
    character(len=32) :: port_text
    character(len=1024) :: path
    character(len=:), allocatable :: host_header
    character(len=:), allocatable :: request
    character(len=:), allocatable :: response
    character(len=:), allocatable :: piece
    integer :: port
    integer :: nargs

    nargs = command_argument_count()
    if (nargs < 1) then
        write (error_unit, "(a)") "usage: http_get host [port [path]]"
        error stop 2
    end if
    call get_command_argument(1, host)
    port = 80
    if (nargs >= 2) then
        call get_command_argument(2, port_text)
        read (port_text, *) port
    end if
    path = "/"
    if (nargs >= 3) call get_command_argument(3, path)

    call create_connection(s, trim(host), port, err=err)
    if (.not. err%ok()) then
        write (error_unit, "(a)") "http_get: "//err%message
        error stop 1
    end if

    ! the Host header: IPv6 literals in brackets, the port unless it is 80
    host_header = trim(host)
    if (index(host_header, ":") > 0) host_header = "["//host_header//"]"
    if (port /= 80) then
        write (port_text, "(i0)") port
        host_header = host_header//":"//trim(port_text)
    end if

    request = "GET "//trim(path)//" HTTP/1.1"//CRLF// &
              "Host: "//host_header//CRLF// &
              "User-Agent: socket-fortran-http_get"//CRLF// &
              "Connection: close"//CRLF//CRLF
    call s%sendall(request)

    ! "Connection: close": the server closes the connection after the response
    response = ""
    do
        call s%recv(piece, 65536)
        if (len(piece) == 0) exit
        response = response//piece
    end do
    call s%close()

    write (output_unit, "(a)") response
end program http_get
