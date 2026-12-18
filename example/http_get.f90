program http_get
    !! Minimal HTTP/1.1 client: fetches one page and prints the status line,
    !! the headers, a blank line and the body.
    !!
    !! Usage: `http_get host [port [path]]` (defaults: port 80, path `/`)
    !!
    !! Shows `create_connection`, which resolves the host and tries each of
    !! its addresses (IPv4 and IPv6) in turn, and `socket_stream_type`:
    !! `read_line` for the status line and headers, then `read_exact` for a
    !! body with a `Content-Length`, chunked transfer encoding, or
    !! `read_available` until the server closes the connection. Plain HTTP
    !! only, no TLS.

    use, intrinsic :: iso_fortran_env, only: output_unit, error_unit, int64
    use socket_fortran

    implicit none

    character(len=*), parameter :: CRLF = char(13)//char(10) !! HTTP line ending
    integer, parameter :: MAX_LINE = 65536 !! longest status or header line accepted
    type(socket_type) :: s
    type(socket_stream_type) :: stream
    type(socket_error_type) :: err
    character(len=256) :: host
    character(len=32) :: port_text
    character(len=1024) :: path
    character(len=:), allocatable :: host_header
    character(len=:), allocatable :: line
    character(len=:), allocatable :: body
    integer(int64) :: content_length
    logical :: chunked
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
    call check(err)
    call socket_stream(stream, s)

    ! the Host header: IPv6 literals in brackets, the port unless it is 80
    host_header = trim(host)
    if (index(host_header, ":") > 0) host_header = "["//host_header//"]"
    if (port /= 80) then
        write (port_text, "(i0)") port
        host_header = host_header//":"//trim(port_text)
    end if

    call stream%write("GET "//trim(path)//" HTTP/1.1"//CRLF// &
                      "Host: "//host_header//CRLF// &
                      "User-Agent: socket-fortran-http_get"//CRLF// &
                      "Connection: close"//CRLF//CRLF)
    call stream%flush()

    ! status line and headers, up to the empty line
    content_length = -1
    chunked = .false.
    call stream%read_line(line, max_len=MAX_LINE, err=err)
    call check(err)
    write (output_unit, "(a)") line
    do
        call stream%read_line(line, max_len=MAX_LINE, err=err)
        call check(err)
        write (output_unit, "(a)") line
        if (len(line) == 0) exit
        call read_header(line, content_length, chunked)
    end do

    if (chunked) then
        call read_chunked(stream, body)
    else if (content_length >= 0) then
        call stream%read_exact(body, int(content_length), err=err)
        call check(err)
    else
        call read_to_end(stream, body)
    end if
    call stream%close()
    write (output_unit, "(a)") body

contains

    subroutine check(err)
        !! Stop with the error message if `err` holds an error.
        type(socket_error_type), intent(in) :: err !! the status of the last call

        if (err%ok()) return
        write (error_unit, "(a)") "http_get: "//err%message
        error stop 1
    end subroutine check

    pure function lower(text) result(low)
        !! `text` with ASCII letters in lower case.
        character(len=*), intent(in) :: text !! the text
        character(len=len(text)) :: low !! the text in lower case

        integer :: i

        low = text
        do i = 1, len(text)
            if (low(i:i) >= "A" .and. low(i:i) <= "Z") low(i:i) = achar(iachar(low(i:i)) + 32)
        end do
    end function lower

    subroutine read_header(line, content_length, chunked)
        !! Note the headers that say how the body is sent.
        character(len=*), intent(in) :: line !! a header line, `Name: value`
        integer(int64), intent(inout) :: content_length !! the `Content-Length`, if this is that header
        logical, intent(inout) :: chunked !! set if this is `Transfer-Encoding: chunked`

        character(len=:), allocatable :: name
        character(len=:), allocatable :: value
        integer :: colon
        integer :: ios

        colon = index(line, ":")
        if (colon == 0) return
        name = lower(trim(adjustl(line(1:colon - 1))))
        value = lower(trim(adjustl(line(colon + 1:))))
        if (name == "content-length") then
            read (value, *, iostat=ios) content_length
            if (ios /= 0) content_length = -1
        else if (name == "transfer-encoding") then
            chunked = index(value, "chunked") > 0
        end if
    end subroutine read_header

    subroutine read_chunked(stream, body)
        !! Read a chunked body: chunks of `<hex size>CRLF<data>CRLF`, ended by
        !! a chunk of size 0 and the trailer lines.
        type(socket_stream_type), intent(inout) :: stream !! the connection
        character(len=:), allocatable, intent(out) :: body !! the joined chunks

        type(socket_error_type) :: err
        character(len=:), allocatable :: line
        character(len=:), allocatable :: chunk
        integer(int64) :: chunk_size
        integer :: semicolon
        integer :: ios

        body = ""
        do
            call stream%read_line(line, max_len=MAX_LINE, err=err)
            call check(err)
            semicolon = index(line, ";")
            if (semicolon > 0) line = line(1:semicolon - 1)
            read (line, "(z16)", iostat=ios) chunk_size
            if (ios /= 0) then
                write (error_unit, "(a)") "http_get: bad chunk size line '"//line//"'"
                error stop 1
            end if
            if (chunk_size == 0) exit
            call stream%read_exact(chunk, int(chunk_size), err=err)
            call check(err)
            body = body//chunk
            call stream%read_line(line, max_len=MAX_LINE, err=err)
            call check(err)
        end do
        do ! trailer lines, up to the empty line
            call stream%read_line(line, max_len=MAX_LINE, err=err)
            call check(err)
            if (len(line) == 0) exit
        end do
    end subroutine read_chunked

    subroutine read_to_end(stream, body)
        !! Read until the server closes the connection.
        type(socket_stream_type), intent(inout) :: stream !! the connection
        character(len=:), allocatable, intent(out) :: body !! everything received

        type(socket_error_type) :: err
        character(len=:), allocatable :: piece

        body = ""
        do
            call stream%read_available(piece, err=err)
            call check(err)
            if (len(piece) == 0) exit
            body = body//piece
        end do
    end subroutine read_to_end

end program http_get
