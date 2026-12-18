program binary_protocol
    !! Length-prefixed binary records of `real64` arrays, the usual way to
    !! move numerical data between programs (and languages) over TCP.
    !!
    !! Usage:
    !!
    !! * `binary_protocol server [host [port [max_clients]]]`: answer each
    !!   record with a record of three values: the sum, the minimum and the
    !!   maximum of its values (all 0 for an empty record). Defaults:
    !!   `127.0.0.1`, port 7003, 0 (no limit). Prints `listening on <address>`.
    !! * `binary_protocol client host port [count ...]`: send one record per
    !!   `count` (default one record of 5 values), each holding the values
    !!   -1, -0.75, -0.5, ... (steps of 0.25), then print one line per reply:
    !!   `n=<count> sum=<sum> min=<min> max=<max>`.
    !!
    !! A record is a 4-byte signed count `n` followed by `n` IEEE 754 doubles,
    !! all big-endian (network byte order): Python `struct.pack("!i", n)`
    !! followed by `struct.pack(f"!{n}d", *values)`. `pack_network` and
    !! `unpack_network` convert, and a `socket_stream_type` reads exactly the
    !! bytes of each part however the data was split in transit. The client
    !! sends all its records before reading any reply (pipelining).

    use, intrinsic :: iso_fortran_env, only: output_unit, error_unit
    use socket_fortran

    implicit none

    integer, parameter :: MAX_COUNT = 10000000 !! largest record the server accepts (80 MB)
    character(len=16) :: mode

    if (command_argument_count() < 1) call usage()
    call get_command_argument(1, mode)
    select case (trim(mode))
    case ("server")
        call run_server()
    case ("client")
        call run_client()
    case default
        call usage()
    end select

contains

    subroutine usage()
        !! Print the usage and stop.
        write (error_unit, "(a)") "usage: binary_protocol server [host [port [max_clients]]]"
        write (error_unit, "(a)") "       binary_protocol client host port [count ...]"
        error stop 2
    end subroutine usage

    function argument(i, default) result(value)
        !! Command-line argument `i`, or `default` if it is missing.
        integer, intent(in) :: i !! argument number
        character(len=*), intent(in) :: default !! value if there are fewer arguments
        character(len=:), allocatable :: value !! the argument

        character(len=1024) :: arg

        if (command_argument_count() >= i) then
            call get_command_argument(i, arg)
            value = trim(arg)
        else
            value = default
        end if
    end function argument

    function to_int(text) result(value)
        !! An integer from its text; stops with the usage on bad input.
        character(len=*), intent(in) :: text !! the digits
        integer :: value !! the number

        integer :: ios

        read (text, *, iostat=ios) value
        if (ios /= 0) call usage()
    end function to_int

    subroutine send_record(stream, values)
        !! Write one record (count, then values) to the stream's buffer.
        type(socket_stream_type), intent(inout) :: stream !! the connection
        real(real64), intent(in) :: values(:) !! the values

        call stream%write(pack_network(int(size(values), int32)))
        call stream%write(pack_network(values))
    end subroutine send_record

    subroutine receive_record(stream, values, eof, err)
        !! Read one record. `eof` is set if the peer closed the connection
        !! cleanly before the record.
        type(socket_stream_type), intent(inout) :: stream !! the connection
        real(real64), allocatable, intent(out) :: values(:) !! the values
        logical, intent(out) :: eof !! true at the end of the stream
        type(socket_error_type), intent(out) :: err !! error status

        integer(int8), allocatable :: bytes(:)
        integer(int32) :: n

        allocate (values(0))
        call stream%read_exact(bytes, 4, eof=eof, err=err)
        if (eof) return
        if (.not. err%ok()) return
        call unpack_network(bytes, n)
        if (n < 0 .or. n > MAX_COUNT) then
            err%code = SF_EINVAL
            err%kind = SF_KIND_INVALID_ARG
            err%message = "bad record length"
            return
        end if
        call stream%read_exact(bytes, 8 * n, err=err)
        if (.not. err%ok()) return
        deallocate (values)
        allocate (values(n))
        call unpack_network(bytes, values)
    end subroutine receive_record

    subroutine run_server()
        !! Serve clients one at a time, answering each record.
        type(socket_type) :: server
        type(socket_type) :: conn
        type(socket_stream_type) :: stream
        type(sockaddr_type) :: addr
        type(sockaddr_type) :: peer
        type(socket_error_type) :: err
        real(real64), allocatable :: values(:)
        real(real64) :: reply(3)
        logical :: eof
        integer :: max_clients
        integer :: served
        integer :: records

        call create_server(server, argument(2, "127.0.0.1"), to_int(argument(3, "7003")))
        max_clients = to_int(argument(4, "0"))
        call server%getsockname(addr)
        write (output_unit, "(a)") "listening on "//addr%to_string()
        flush (output_unit)

        served = 0
        do
            call server%accept(conn, peer)
            call socket_stream(stream, conn)
            records = 0
            do
                call receive_record(stream, values, eof, err)
                if (eof) exit
                if (.not. err%ok()) then
                    write (output_unit, "(a)") "client "//peer%to_string()//": "//err%message
                    exit
                end if
                reply = 0.0_real64
                if (size(values) > 0) reply = [sum(values), minval(values), maxval(values)]
                call send_record(stream, reply)
                call stream%flush()
                records = records + 1
            end do
            call stream%close()
            write (output_unit, "(a, i0, a)") "client "//peer%to_string()//": ", records, " record(s)"
            flush (output_unit)
            served = served + 1
            if (max_clients > 0) then
                if (served >= max_clients) exit
            end if
        end do
        call server%close()
    end subroutine run_server

    subroutine run_client()
        !! Send the records, then print the replies.
        type(socket_type) :: s
        type(socket_stream_type) :: stream
        type(socket_error_type) :: err
        real(real64), allocatable :: values(:)
        integer, allocatable :: counts(:)
        logical :: eof
        integer :: i
        integer :: j

        if (command_argument_count() < 3) call usage()
        if (command_argument_count() >= 4) then
            allocate (counts(command_argument_count() - 3))
            do i = 1, size(counts)
                counts(i) = to_int(argument(i + 3, ""))
                if (counts(i) < 0) call usage()
            end do
        else
            counts = [5]
        end if

        call create_connection(s, argument(2, ""), to_int(argument(3, "")))
        call socket_stream(stream, s)
        do i = 1, size(counts)
            call send_record(stream, [(-1.0_real64 + 0.25_real64 * (j - 1), j=1, counts(i))])
        end do
        call stream%flush()
        call stream%sock%shutdown(SHUT_WR)

        do i = 1, size(counts)
            call receive_record(stream, values, eof, err)
            if (eof) then
                write (error_unit, "(a)") "binary_protocol: the server closed the connection"
                error stop 1
            end if
            if (.not. err%ok()) then
                write (error_unit, "(a)") "binary_protocol: "//err%message
                error stop 1
            end if
            if (size(values) /= 3) then
                write (error_unit, "(a)") "binary_protocol: the reply does not have 3 values"
                error stop 1
            end if
            write (output_unit, "(a, i0, 3(a, es24.16e3))") "n=", counts(i), " sum=", values(1), &
                " min=", values(2), " max=", values(3)
        end do
        call stream%close()
    end subroutine run_client

end program binary_protocol
