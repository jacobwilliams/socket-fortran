module test_stream
    !! Tests for `socket_stream_type`: lines across packet boundaries, CRLF,
    !! exact reads with short `recv`s, delimiters, end of stream, line
    !! limits, write buffering and binary records. Each test reads from a
    !! stream over one end of a `socketpair` and drives the other end
    !! directly; small buffers force data to arrive in pieces.

    use testdrive, only: new_unittest, unittest_type, error_type, check
    use socket_fortran
    use test_util, only: error_text

    implicit none

    private

    public :: collect_stream

    character(len=*), parameter :: LF = char(10) !! line feed
    character(len=*), parameter :: CR = char(13) !! carriage return
    real(dp), parameter :: TEST_TIMEOUT = 5.0_dp !! timeout for operations that should succeed at once

contains

    subroutine collect_stream(testsuite)
        !! Register the stream tests with test-drive.
        type(unittest_type), allocatable, intent(out) :: testsuite(:) !! the tests in this suite

        testsuite = [ &
                    new_unittest("create_moves_socket", test_create_moves_socket), &
                    new_unittest("create_errors", test_create_errors), &
                    new_unittest("line_across_packets", test_line_across_packets), &
                    new_unittest("line_endings", test_line_endings), &
                    new_unittest("eof_mid_line", test_eof_mid_line), &
                    new_unittest("read_exact_short_reads", test_read_exact_short_reads), &
                    new_unittest("read_exact_eof", test_read_exact_eof), &
                    new_unittest("read_until", test_read_until), &
                    new_unittest("max_len", test_max_len), &
                    new_unittest("read_available", test_read_available), &
                    new_unittest("write_buffering", test_write_buffering), &
                    new_unittest("binary_records", test_binary_records), &
                    new_unittest("close", test_close), &
                    new_unittest("typed_arrays", test_typed_arrays), &
                    new_unittest("typed_errors", test_typed_errors), &
                    new_unittest("typed_timeout_keeps_data", test_typed_timeout_keeps_data) &
                    ]
    end subroutine collect_stream

    subroutine stream_pair(error, stream, peer, bufsize)
        !! A stream over one end of a socket pair, and the other end. Both
        !! have a timeout of `TEST_TIMEOUT` seconds, so a bug fails instead of hanging.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        type(socket_stream_type), intent(out) :: stream !! the stream
        type(socket_type), intent(out) :: peer !! the other end
        integer, intent(in), optional :: bufsize !! the stream's buffer size

        type(socket_type) :: mine
        type(socket_error_type) :: err

        call socketpair(mine, peer, err=err)
        if (err%ok()) call socket_stream(stream, mine, bufsize, err)
        if (err%ok()) call stream%sock%settimeout(TEST_TIMEOUT, err)
        if (err%ok()) call peer%settimeout(TEST_TIMEOUT, err)
        call check(error, err%ok(), "setting up a stream: "//error_text(err))
    end subroutine stream_pair

    subroutine received(peer, n, data)
        !! Receive exactly `n` bytes on `peer` (or less if it fails).
        type(socket_type), intent(inout) :: peer !! the socket
        integer, intent(in) :: n !! number of bytes to receive
        character(len=:), allocatable, intent(out) :: data !! what arrived

        character(len=:), allocatable :: piece
        type(socket_error_type) :: err

        data = ""
        do while (len(data) < n)
            call peer%recv(piece, n - len(data), err=err)
            if (.not. err%ok()) return
            if (len(piece) == 0) return
            data = data//piece
        end do
    end subroutine received

    subroutine test_create_moves_socket(error)
        !! `socket_stream` moves the socket into the stream: the original
        !! variable is left closed, and closing the stream closes the socket.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: a
        type(socket_type) :: b
        type(socket_stream_type) :: stream
        character(len=:), allocatable :: data

        call socketpair(a, b)
        call socket_stream(stream, a)
        call check(error, .not. a%is_open(), "the original socket variable is closed")
        if (.not. allocated(error)) call check(error, stream%is_open(), "the stream is open")
        if (.not. allocated(error)) call check(error, stream%sock%socktype, SOCK_STREAM, "the socket moved")
        if (allocated(error)) then
            call b%close()
            call stream%close()
            return
        end if
        call stream%close()
        call check(error, .not. stream%is_open(), "closed stream")
        if (allocated(error)) return
        call b%settimeout(TEST_TIMEOUT)
        call b%recv(data, 10)
        call b%close()
        call check(error, len(data), 0, "the peer sees the end of the stream")
    end subroutine test_create_moves_socket

    subroutine test_create_errors(error)
        !! `socket_stream` rejects a bad buffer size, a closed socket and a
        !! datagram socket, and leaves the socket alone when it fails.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: s
        type(socket_stream_type) :: stream
        type(socket_error_type) :: err

        call socket(s, AF_INET, SOCK_DGRAM)
        call socket_stream(stream, s, err=err)
        call check(error, err%code, SF_EINVAL, "datagram socket: "//error_text(err))
        if (.not. allocated(error)) call check(error, s%is_open(), "the socket is still open after a failure")
        call s%close()
        if (allocated(error)) return

        call socket(s, AF_INET, SOCK_STREAM)
        call socket_stream(stream, s, bufsize=0, err=err)
        call check(error, err%code, SF_EINVAL, "bufsize 0: "//error_text(err))
        call s%close()
        if (allocated(error)) return

        call socket_stream(stream, s, err=err)
        call check(error, err%is_closed(), "closed socket: "//error_text(err))
    end subroutine test_create_errors

    subroutine test_line_across_packets(error)
        !! A line that arrives in several pieces, with a 4-byte buffer; a
        !! timeout in the middle of a line loses nothing.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_stream_type) :: stream
        type(socket_type) :: peer
        type(socket_error_type) :: err
        character(len=:), allocatable :: line

        call stream_pair(error, stream, peer, bufsize=4)
        if (allocated(error)) return
        call peer%sendall("hel")
        call stream%sock%settimeout(0.2_dp)
        call stream%read_line(line, err=err)
        call check(error, err%is_timeout(), "an incomplete line times out: "//error_text(err))
        if (.not. allocated(error)) call check(error, stream%buffered(), 3, "the partial line stays buffered")
        if (.not. allocated(error)) then
            call stream%sock%settimeout(TEST_TIMEOUT)
            call peer%sendall("lo"//LF//"wor")
            call stream%read_line(line, err=err)
            call check(error, err%ok() .and. line == "hello", "first line: '"//line//"' "//error_text(err))
        end if
        if (.not. allocated(error)) then
            call peer%sendall("ld"//CR//LF//LF)
            call stream%read_line(line, err=err)
            call check(error, err%ok() .and. line == "world", "second line: '"//line//"' "//error_text(err))
        end if
        if (.not. allocated(error)) then
            call stream%read_line(line, err=err)
            call check(error, err%ok() .and. len(line) == 0, "empty third line: '"//line//"'")
        end if
        call peer%close()
        call stream%close()
    end subroutine test_line_across_packets

    subroutine test_line_endings(error)
        !! LF and CRLF both end a line; only one CR before the LF is removed,
        !! and a CR on its own is data.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_stream_type) :: stream
        type(socket_type) :: peer
        character(len=:), allocatable :: line

        call stream_pair(error, stream, peer)
        if (allocated(error)) return
        call peer%sendall("a"//CR//LF//"b"//LF//"c"//CR//CR//LF//"d"//CR//"e"//LF)
        call stream%read_line(line)
        call check(error, line, "a", "CRLF")
        if (.not. allocated(error)) then
            call stream%read_line(line)
            call check(error, line, "b", "LF")
        end if
        if (.not. allocated(error)) then
            call stream%read_line(line)
            call check(error, line, "c"//CR, "CR CR LF")
        end if
        if (.not. allocated(error)) then
            call stream%read_line(line)
            call check(error, line, "d"//CR//"e", "a CR inside a line")
        end if
        call peer%close()
        call stream%close()
    end subroutine test_line_endings

    subroutine test_eof_mid_line(error)
        !! A last line without a line ending is returned; then `eof` is set,
        !! and without `eof` the end of the stream is an `SF_EOF` error.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_stream_type) :: stream
        type(socket_type) :: peer
        type(socket_error_type) :: err
        character(len=:), allocatable :: line
        logical :: eof

        call stream_pair(error, stream, peer, bufsize=2)
        if (allocated(error)) return
        call peer%sendall("one"//LF//"last")
        call peer%close()
        call stream%read_line(line, eof=eof)
        call check(error, line == "one" .and. .not. eof, "first line: '"//line//"'")
        if (.not. allocated(error)) then
            call stream%read_line(line, eof=eof)
            call check(error, line == "last" .and. .not. eof, "last line without LF: '"//line//"'")
        end if
        if (.not. allocated(error)) then
            call stream%read_line(line, eof=eof, err=err)
            call check(error, eof .and. len(line) == 0 .and. err%ok(), "eof is set at the end")
        end if
        if (.not. allocated(error)) then
            call stream%read_line(line, err=err)
            call check(error, err%code, SF_EOF, "without eof: "//error_text(err))
        end if
        if (.not. allocated(error)) call check(error, err%is_eof(), "is_eof()")
        call stream%close()
    end subroutine test_eof_mid_line

    subroutine test_read_exact_short_reads(error)
        !! `read_exact` collects several short reads (3-byte buffer).
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_stream_type) :: stream
        type(socket_type) :: peer
        character(len=:), allocatable :: data

        call stream_pair(error, stream, peer, bufsize=3)
        if (allocated(error)) return
        call peer%sendall("0123456789")
        call stream%read_exact(data, 7)
        call check(error, data, "0123456", "first 7 bytes")
        if (.not. allocated(error)) then
            call stream%read_exact(data, 0)
            call check(error, len(data), 0, "0 bytes")
        end if
        if (.not. allocated(error)) then
            call stream%read_exact(data, 3)
            call check(error, data, "789", "last 3 bytes")
        end if
        if (.not. allocated(error)) call check(error, stream%buffered(), 0, "nothing left over")
        call peer%close()
        call stream%close()
    end subroutine test_read_exact_short_reads

    subroutine test_read_exact_eof(error)
        !! The end of the stream in the middle of `read_exact` is an `SF_EOF`
        !! error that returns the partial data; at a record boundary it sets
        !! `eof`.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_stream_type) :: stream
        type(socket_type) :: peer
        type(socket_error_type) :: err
        character(len=:), allocatable :: data
        logical :: eof

        call stream_pair(error, stream, peer)
        if (allocated(error)) return
        call peer%sendall("ab")
        call peer%close()
        call stream%read_exact(data, 5, eof=eof, err=err)
        call check(error, err%code, SF_EOF, "short read: "//error_text(err))
        if (.not. allocated(error)) call check(error, data, "ab", "partial data")
        if (.not. allocated(error)) call check(error, .not. eof, "eof is only for a clean end")
        if (.not. allocated(error)) call check(error, index(error_text(err), "after 2 of 5 bytes") > 0, error_text(err))
        if (.not. allocated(error)) then
            call stream%read_exact(data, 1, eof=eof, err=err)
            call check(error, eof .and. err%ok(), "clean end: "//error_text(err))
        end if
        if (.not. allocated(error)) then
            call stream%read_exact(data, -1, err=err)
            call check(error, err%code, SF_EINVAL, "negative n")
        end if
        call stream%close()
    end subroutine test_read_exact_eof

    subroutine test_read_until(error)
        !! A two-character delimiter split across reads (2-byte buffer).
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_stream_type) :: stream
        type(socket_type) :: peer
        type(socket_error_type) :: err
        character(len=:), allocatable :: data
        logical :: eof

        call stream_pair(error, stream, peer, bufsize=2)
        if (allocated(error)) return
        call peer%sendall("part1--part2-")
        call stream%read_until(data, "--")
        call check(error, data, "part1", "first record")
        if (.not. allocated(error)) then
            call peer%sendall("-tail")
            call peer%close()
            call stream%read_until(data, "--")
            call check(error, data, "part2", "delimiter split between sends")
        end if
        if (.not. allocated(error)) then
            call stream%read_until(data, "--", eof=eof)
            call check(error, data == "tail" .and. .not. eof, "last record without delimiter: '"//data//"'")
        end if
        if (.not. allocated(error)) then
            call stream%read_until(data, "--", eof=eof)
            call check(error, eof, "end of stream")
        end if
        if (.not. allocated(error)) then
            call stream%read_until(data, "", err=err)
            call check(error, err%code, SF_EINVAL, "empty delimiter")
        end if
        call stream%close()
    end subroutine test_read_until

    subroutine test_max_len(error)
        !! A line longer than `max_len` is an `SF_EMSGSIZE` error and stays
        !! buffered; a line of exactly `max_len` characters is accepted.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_stream_type) :: stream
        type(socket_type) :: peer
        type(socket_error_type) :: err
        character(len=:), allocatable :: line

        call stream_pair(error, stream, peer, bufsize=4)
        if (allocated(error)) return
        call peer%sendall("toolongline"//LF//"ok"//LF)
        call stream%read_line(line, max_len=5, err=err)
        call check(error, err%code, SF_EMSGSIZE, "long line: "//error_text(err))
        if (.not. allocated(error)) then
            call stream%read_line(line, max_len=11, err=err)
            call check(error, err%ok() .and. line == "toolongline", "the same line with a limit of its length")
        end if
        if (.not. allocated(error)) then
            call stream%read_line(line, max_len=2, err=err)
            call check(error, err%ok() .and. line == "ok", "a short line")
        end if
        call peer%close()
        call stream%close()
    end subroutine test_max_len

    subroutine test_read_available(error)
        !! `read_available` returns what is buffered, waits for one `recv`
        !! when nothing is, honours `max_bytes` and returns nothing at the end.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_stream_type) :: stream
        type(socket_type) :: peer
        character(len=:), allocatable :: data
        integer(int8), allocatable :: bytes(:)

        call stream_pair(error, stream, peer)
        if (allocated(error)) return
        call peer%sendall("xyz")
        call stream%read_available(data)
        call check(error, data, "xyz", "one recv")
        if (.not. allocated(error)) then
            call peer%sendall("12345")
            call stream%read_available(data, max_bytes=2)
            call check(error, data, "12", "max_bytes")
        end if
        if (.not. allocated(error)) then
            call stream%read_available(bytes)
            call check(error, size(bytes) == 3, "the rest, as bytes")
            if (.not. allocated(error)) call check(error, all(bytes == [51_int8, 52_int8, 53_int8]), "bytes '345'")
        end if
        if (.not. allocated(error)) then
            call peer%close()
            call stream%read_available(data)
            call check(error, len(data), 0, "end of stream")
        end if
        call stream%close()
    end subroutine test_read_available

    subroutine test_write_buffering(error)
        !! Small writes wait in the buffer until `flush`; a full buffer is
        !! sent before more is added; large data is sent at once.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_stream_type) :: stream
        type(socket_type) :: peer
        type(socket_error_type) :: err
        character(len=:), allocatable :: data

        call stream_pair(error, stream, peer, bufsize=16)
        if (allocated(error)) return
        call stream%write("abc")
        call stream%write([100_int8, 101_int8, 102_int8])
        call peer%settimeout(0.0_dp)
        call peer%recv(data, 100, err=err)
        call check(error, err%is_would_block(), "nothing is sent before flush: "//error_text(err))
        if (.not. allocated(error)) then
            call peer%settimeout(TEST_TIMEOUT)
            call stream%flush()
            call received(peer, 6, data)
            call check(error, data, "abcdef", "flushed data")
        end if
        if (.not. allocated(error)) then
            call stream%write("0123456789")
            call stream%write("ABCDEFGHIJ")
            call received(peer, 10, data)
            call check(error, data, "0123456789", "a full buffer is sent first")
        end if
        if (.not. allocated(error)) then
            call stream%write(repeat("x", 40))
            call received(peer, 50, data)
            call check(error, data, "ABCDEFGHIJ"//repeat("x", 40), "large data is sent at once, in order")
        end if
        call peer%close()
        call stream%close()
    end subroutine test_write_buffering

    subroutine test_binary_records(error)
        !! Length-prefixed records of `real64` values written with
        !! `pack_network` on one stream and read with `unpack_network` on
        !! another.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: a
        type(socket_type) :: b
        type(socket_stream_type) :: writer
        type(socket_stream_type) :: reader
        integer(int8), allocatable :: bytes(:)
        integer(int32) :: count
        real(real64), allocatable :: values(:)
        real(real64), parameter :: sent(3) = [1.5_real64, -2.25_real64, 1.0e300_real64]
        logical :: eof
        integer :: record

        call socketpair(a, b)
        call socket_stream(writer, a, bufsize=5)
        call socket_stream(reader, b, bufsize=7)
        call reader%sock%settimeout(TEST_TIMEOUT)
        do record = 1, 2
            call writer%write(pack_network(int(size(sent), int32)))
            call writer%write(pack_network(sent * record))
        end do
        call writer%close()
        do record = 1, 2
            call reader%read_exact(bytes, 4)
            call unpack_network(bytes, count)
            call check(error, count, int(size(sent), int32), "record length")
            if (allocated(error)) exit
            allocate (values(count))
            call reader%read_exact(bytes, 8 * count)
            call unpack_network(bytes, values)
            call check(error, all(values == sent * record), "record values")
            deallocate (values)
            if (allocated(error)) exit
        end do
        if (.not. allocated(error)) then
            call reader%read_exact(bytes, 4, eof=eof)
            call check(error, eof, "end after the last record")
        end if
        call reader%close()
    end subroutine test_binary_records

    subroutine test_close(error)
        !! `close` sends buffered data first and is idempotent; afterwards
        !! reads and flushes report a closed socket.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_stream_type) :: stream
        type(socket_type) :: peer
        type(socket_error_type) :: err
        character(len=:), allocatable :: data

        call stream_pair(error, stream, peer)
        if (allocated(error)) return
        call stream%write("bye")
        call stream%close()
        call stream%close()
        call received(peer, 4, data)
        call check(error, data, "bye", "close flushes")
        call peer%close()
        if (allocated(error)) return
        call stream%read_line(data, err=err)
        call check(error, err%is_closed(), "read after close: "//error_text(err))
        if (allocated(error)) return
        call stream%write("more")
        call stream%flush(err)
        call check(error, err%is_closed(), "flush after close: "//error_text(err))
    end subroutine test_close

    subroutine test_typed_arrays(error)
        !! Typed arrays of each kind and of rank 0 to 2, and a contiguous
        !! section, go through `sendall` and `read_exact` unchanged, after a
        !! text line in the same stream. The 64-byte buffer makes most of
        !! each array arrive straight into it. (Everything fits in a Unix
        !! socket's buffer, about 8 KB on macOS: one thread sends and reads.)
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_stream_type) :: stream
        type(socket_type) :: peer
        type(socket_error_type) :: err
        character(len=:), allocatable :: line
        integer(int32) :: count_sent
        integer(int32) :: count_read
        real(real64) :: grid(10, 20)
        real(real64) :: grid_read(10, 20)
        real(real64) :: column(10)
        real(real64) :: none(0)
        integer(int64) :: ids(5)
        integer(int64) :: ids_read(5)
        real(real32) :: small(3, 2)
        real(real32) :: small_read(3, 2)
        integer :: i
        integer :: j

        do j = 1, 20
            do i = 1, 10
                grid(i, j) = real(i, real64) * 0.1_real64 - real(j, real64) * 1.0e10_real64
            end do
        end do
        do i = 1, 5
            ids(i) = -huge(1_int64) + i
        end do
        do j = 1, 2
            do i = 1, 3
                small(i, j) = real(i, real32) / real(j + 2, real32)
            end do
        end do
        count_sent = -123456789_int32

        call stream_pair(error, stream, peer, bufsize=64)
        if (allocated(error)) return
        call peer%sendall("header"//LF, err=err)
        if (err%ok()) call peer%sendall(count_sent, err=err)
        if (err%ok()) call peer%sendall(grid, err=err)
        if (err%ok()) call peer%sendall(none, err=err)
        if (err%ok()) call peer%sendall(grid(:, 7), err=err)
        if (err%ok()) call peer%sendall(ids, err=err)
        if (err%ok()) call peer%sendall(small, err=err)
        call check(error, err%ok(), "sendall: "//error_text(err))
        if (allocated(error)) return

        call stream%read_line(line, err=err)
        if (err%ok()) call stream%read_exact(count_read, err=err)
        if (err%ok()) call stream%read_exact(grid_read, err=err)
        if (err%ok()) call stream%read_exact(none, err=err)
        if (err%ok()) call stream%read_exact(column, err=err)
        if (err%ok()) call stream%read_exact(ids_read, err=err)
        if (err%ok()) call stream%read_exact(small_read, err=err)
        call check(error, err%ok(), "read_exact: "//error_text(err))
        if (allocated(error)) return
        call check(error, line, "header")
        if (allocated(error)) return
        call check(error, count_read == count_sent, "int32 scalar")
        if (allocated(error)) return
        call check(error, all(grid_read == grid), "real64 rank-2 array")
        if (allocated(error)) return
        call check(error, all(column == grid(:, 7)), "real64 column")
        if (allocated(error)) return
        call check(error, all(ids_read == ids), "int64 array")
        if (allocated(error)) return
        call check(error, all(small_read == small), "real32 rank-2 array")
        if (allocated(error)) return
        call check(error, stream%buffered(), 0, "nothing left over")
        call stream%close()
        call peer%close()
    end subroutine test_typed_arrays

    subroutine test_typed_errors(error)
        !! A non-contiguous section is refused on both sides; the end of the
        !! stream partway through an array is `SF_EOF` with the bytes that
        !! arrived; at the end of the stream `eof` is set.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_stream_type) :: stream
        type(socket_type) :: peer
        type(socket_error_type) :: err
        real(real64) :: grid(4, 3)
        integer(int64) :: values(3)
        logical :: eof

        grid = 1.0_real64
        call stream_pair(error, stream, peer)
        if (allocated(error)) return
        call peer%sendall(grid(1, :), err=err)
        call check(error, err%code, SF_EINVAL, "sendall of a row: "//error_text(err))
        if (allocated(error)) return
        call stream%read_exact(grid(1, :), err=err)
        call check(error, err%code, SF_EINVAL, "read_exact into a row: "//error_text(err))
        if (allocated(error)) return

        values = 0
        call peer%sendall([41_int64, 42_int64], err=err)
        if (err%ok()) call peer%sendall("abcd", err=err)
        call check(error, err%ok(), "sendall: "//error_text(err))
        if (allocated(error)) return
        call peer%close()
        call stream%read_exact(values, eof=eof, err=err)
        call check(error, err%code, SF_EOF, "short read: "//error_text(err))
        if (allocated(error)) return
        call check(error, index(error_text(err), "after 20 of 24 bytes") > 0, error_text(err))
        if (allocated(error)) return
        call check(error, .not. eof, "eof is only for a clean end")
        if (allocated(error)) return
        call check(error, values(1) == 41_int64, "first value")
        if (allocated(error)) return
        call check(error, values(2) == 42_int64, "second value")
        if (allocated(error)) return
        call stream%read_exact(values, eof=eof, err=err)
        call check(error, err%ok(), "clean end: "//error_text(err))
        if (allocated(error)) return
        call check(error, eof, "eof at the end of the stream")
        call stream%close()
    end subroutine test_typed_errors

    subroutine test_typed_timeout_keeps_data(error)
        !! A timeout partway through an array loses nothing: the bytes that
        !! arrived stay in the stream, and the next `read_exact` gets the
        !! whole array. The 64-byte buffer must grow to hold them.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_stream_type) :: stream
        type(socket_type) :: peer
        type(socket_error_type) :: err
        real(real64) :: values(1000)
        real(real64) :: values_read(1000)
        integer :: i

        do i = 1, size(values)
            values(i) = sqrt(real(i, real64))
        end do
        call stream_pair(error, stream, peer, bufsize=64)
        if (allocated(error)) return
        call stream%sock%settimeout(0.2_dp, err)
        if (err%ok()) call peer%sendall(values(1:500), err=err)
        call check(error, err%ok(), "first half: "//error_text(err))
        if (allocated(error)) return
        call stream%read_exact(values_read, err=err)
        call check(error, err%is_timeout(), "a timeout halfway: "//error_text(err))
        if (allocated(error)) return
        call check(error, stream%buffered(), 4000, "the first half stays in the stream")
        if (allocated(error)) return

        call peer%sendall(values(501:1000), err=err)
        call check(error, err%ok(), "second half: "//error_text(err))
        if (allocated(error)) return
        call stream%sock%settimeout(TEST_TIMEOUT, err)
        if (err%ok()) call stream%read_exact(values_read, err=err)
        call check(error, err%ok(), "read_exact after the rest arrived: "//error_text(err))
        if (allocated(error)) return
        call check(error, all(values_read == values), "the whole array")
        call stream%close()
        call peer%close()
    end subroutine test_typed_timeout_keeps_data

end module test_stream
