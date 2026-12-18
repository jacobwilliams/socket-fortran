module sf_stream
    !! Buffered I/O over a stream socket (Python `socket.makefile`):
    !! `socket_stream_type` reads lines, delimited records and exact byte
    !! counts, and collects small writes into one `send`.
    !!
    !! `call socket_stream(stream, s)` moves the socket `s` into the stream:
    !! afterwards `s` is closed (its handle is invalid) and the socket is
    !! `stream%sock`. This avoids two copies of one OS handle, which would let
    !! a second `close` hit a handle the OS has since reused. Set options
    !! and timeouts through `stream%sock`; close with `stream%close()`.
    !!
    !! Each read takes the bytes it needs from the read buffer and calls
    !! `recv` only when the buffer runs short, so data the peer sent in one
    !! piece may be read in many calls and the other way round. The socket's
    !! timeout applies to each `recv` and `send`, not to a whole call. After a
    !! timeout or any other error during a read, no data is lost: the bytes
    !! received so far stay in the buffer for the next read.
    !!
    !! **End of stream.** `read_line`, `read_until` and `read_exact` take an
    !! optional `eof` argument. If the peer closed the connection before any
    !! byte of the item arrived, `eof` is set to true (and the call returns no
    !! data); without `eof` this is an error with code `SF_EOF`. A connection
    !! that ends in the middle of `read_exact` is always an `SF_EOF` error;
    !! `read_line` and `read_until` return a last line that has no separator.
    !!
    !! A selector reports a socket readable only when the OS has data for it,
    !! not when the stream's buffer has; check `stream%buffered()` first.

    use iso_c_binding, only: c_ptr, c_loc, c_null_ptr, c_f_pointer
    use sf_kinds, only: int8, int32, int64, real32, real64
    use sf_platform, only: SOCK_STREAM
    use sf_socket, only: socket_type
    use sf_errors, only: socket_error_type, sf_raise, sf_forward, SF_EINVAL, SF_ECLOSED, SF_EOF, SF_EMSGSIZE, &
                         SF_KIND_INVALID_ARG, SF_KIND_CLOSED, SF_KIND_EOF

    implicit none

    private

    integer, parameter, public :: STREAM_BUFFER_SIZE = 8192 !! default size of the read and write buffers, in bytes
    character(len=*), parameter :: LF = char(10) !! line feed: the line separator
    character(len=*), parameter :: CR = char(13) !! carriage return: removed before a line feed

    type, public :: socket_stream_type
        !! Buffered reader and writer over a `SOCK_STREAM` socket (Python
        !! `socket.makefile`). Create it with `socket_stream`. Like
        !! `socket_type`, a copy shares the OS socket (but not the buffers):
        !! use only one copy.
        type(socket_type) :: sock !! the socket, owned by the stream (use it for options and timeouts)
        character(len=:), allocatable, private :: rbuf !! read buffer; unread data is `rbuf(rstart:rend)`
        integer, private :: rstart = 1 !! position of the first unread byte in `rbuf`
        integer, private :: rend = 0 !! position of the last received byte in `rbuf`
        logical, private :: at_end = .false. !! true once `recv` reported the end of the stream
        character(len=:), allocatable, private :: wbuf !! write buffer; pending data is `wbuf(1:wlen)`
        integer, private :: wlen = 0 !! number of bytes waiting in `wbuf`
        integer, private :: bufsize = STREAM_BUFFER_SIZE !! size of each buffer
    contains
        procedure :: read_line => stream_read_line !! read one line, without its line ending
        procedure :: read_until => stream_read_until !! read up to a delimiter, without the delimiter
        procedure, private :: read_exact_char => stream_read_exact_char !! `read_exact` into a string
        procedure, private :: read_exact_bytes => stream_read_exact_bytes !! `read_exact` into a byte array
        procedure, private :: read_exact_int32 => stream_read_exact_int32 !! `read_exact` filling an `int32` array
        procedure, private :: read_exact_int64 => stream_read_exact_int64 !! `read_exact` filling an `int64` array
        procedure, private :: read_exact_real32 => stream_read_exact_real32 !! `read_exact` filling a `real32` array
        procedure, private :: read_exact_real64 => stream_read_exact_real64 !! `read_exact` filling a `real64` array
        generic :: read_exact => read_exact_char, read_exact_bytes, read_exact_int32, read_exact_int64, &
            read_exact_real32, read_exact_real64 !! read exactly `n` bytes, or fill an array
        procedure, private :: read_available_char => stream_read_available_char !! `read_available` into a string
        procedure, private :: read_available_bytes => stream_read_available_bytes !! `read_available` into bytes
        generic :: read_available => read_available_char, read_available_bytes !! read what is there (one `recv` at most)
        procedure, private :: write_char => stream_write_char !! `write` of a string
        procedure, private :: write_bytes => stream_write_bytes !! `write` of a byte array
        generic :: write => write_char, write_bytes !! buffer data for sending
        procedure :: flush => stream_flush !! send all buffered data
        procedure :: close => stream_close !! flush, then close the socket
        procedure :: is_open => stream_is_open !! true if the socket is open
        procedure :: buffered => stream_buffered !! number of received bytes not yet read
    end type socket_stream_type

    public :: socket_stream

contains

    subroutine socket_stream(stream, sock, bufsize, err)
        !! Create a buffered stream over a connected `SOCK_STREAM` socket
        !! (Python `socket.makefile("rwb")`). The socket moves into the stream:
        !! on success `sock` is left closed and the socket is `stream%sock`.
        type(socket_stream_type), intent(out) :: stream !! the new stream
        type(socket_type), intent(inout) :: sock !! the socket; closed (moved) on success
        integer, intent(in), optional :: bufsize !! size of each buffer in bytes (default `STREAM_BUFFER_SIZE`)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer :: nbytes

        nbytes = STREAM_BUFFER_SIZE
        if (present(bufsize)) nbytes = bufsize
        if (nbytes < 1) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "socket_stream: bufsize must be positive")
            return
        end if
        if (.not. sock%is_open()) then
            call sf_raise(err, SF_ECLOSED, SF_KIND_CLOSED, "socket_stream: socket is closed")
            return
        end if
        if (sock%socktype /= SOCK_STREAM) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "socket_stream: needs a SOCK_STREAM socket")
            return
        end if
        stream%bufsize = nbytes
        stream%sock = sock
        sock = socket_type()
        call ensure_buffers(stream)
    end subroutine socket_stream

    subroutine ensure_buffers(me)
        !! Allocate the buffers if they are not (a stream that was never
        !! passed to `socket_stream` has none).
        class(socket_stream_type), intent(inout) :: me !! the stream

        if (.not. allocated(me%rbuf)) then
            allocate (character(len=me%bufsize) :: me%rbuf)
            me%rstart = 1
            me%rend = 0
        end if
        if (.not. allocated(me%wbuf)) then
            allocate (character(len=me%bufsize) :: me%wbuf)
            me%wlen = 0
        end if
    end subroutine ensure_buffers

    subroutine fill(me, ok, err)
        !! Receive once into the free end of the read buffer, first moving
        !! the unread data to the front or growing the buffer if needed.
        !! Sets `at_end` when the peer has closed the connection.
        class(socket_stream_type), intent(inout) :: me !! the stream
        logical, intent(out) :: ok !! true if `recv` succeeded (possibly at end of stream)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        character(len=:), allocatable :: bigger
        type(socket_error_type) :: local
        integer :: nunread
        integer :: nread

        call ensure_buffers(me)
        nunread = me%rend - me%rstart + 1
        if (nunread == 0) then
            me%rstart = 1
            me%rend = 0
        else if (me%rstart > 1) then
            if (len(me%rbuf) - me%rend < len(me%rbuf) / 2) then
                me%rbuf(1:nunread) = me%rbuf(me%rstart:me%rend)
                me%rstart = 1
                me%rend = nunread
            end if
        end if
        if (me%rend == len(me%rbuf)) then
            allocate (character(len=2 * len(me%rbuf)) :: bigger)
            bigger(1:me%rend) = me%rbuf(1:me%rend)
            call move_alloc(bigger, me%rbuf)
        end if
        call me%sock%recv_into(me%rbuf(me%rend + 1:), nread, err=local)
        ok = local%ok()
        if (.not. ok) then
            call sf_forward(err, local)
            return
        end if
        if (nread == 0) me%at_end = .true.
        me%rend = me%rend + nread
    end subroutine fill

    subroutine read_delimited(me, delim, context, data, found, eof, max_len, err)
        !! Shared body of `read_line` and `read_until`: take the unread data
        !! up to the first `delim` (removing `delim`), receiving as needed.
        class(socket_stream_type), intent(inout) :: me !! the stream
        character(len=*), intent(in) :: delim !! the delimiter (not empty)
        character(len=*), intent(in) :: context !! name of the calling procedure, for messages
        character(len=:), allocatable, intent(out) :: data !! the data before `delim`
        logical, intent(out) :: found !! true if `delim` was found (false for a last line or on error)
        logical, intent(out), optional :: eof !! set to true at end of stream with no data
        integer, intent(in), optional :: max_len !! longest allowed `data`; longer gives `SF_EMSGSIZE`
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer :: searched
        integer :: from
        integer :: pos
        integer :: limit
        logical :: ok

        data = ""
        found = .false.
        if (present(eof)) eof = .false.
        limit = huge(limit)
        if (present(max_len)) limit = max(max_len, 0)
        call ensure_buffers(me)
        searched = 0
        do
            ! search the unread data, skipping what earlier passes already searched
            from = me%rstart + max(0, searched - len(delim) + 1)
            pos = 0
            if (from <= me%rend) pos = index(me%rbuf(from:me%rend), delim)
            if (pos > 0) then
                pos = from + pos - 1
                if (pos - me%rstart > limit) exit
                data = me%rbuf(me%rstart:pos - 1)
                me%rstart = pos + len(delim)
                found = .true.
                return
            end if
            searched = me%rend - me%rstart + 1
            ! a delimiter that arrives later starts at or after this point
            if (searched - len(delim) + 1 > limit) exit
            if (me%at_end) then
                if (searched > 0) then
                    data = me%rbuf(me%rstart:me%rend)
                    me%rstart = me%rend + 1
                else
                    call end_of_stream(context, eof, err)
                end if
                return
            end if
            call fill(me, ok, err)
            if (.not. ok) return
        end do
        call sf_raise(err, SF_EMSGSIZE, SF_KIND_INVALID_ARG, context//": data longer than max_len")
    end subroutine read_delimited

    subroutine end_of_stream(context, eof, err)
        !! Report the end of the stream before any data: set `eof` if the
        !! caller passed it, otherwise raise `SF_EOF`.
        character(len=*), intent(in) :: context !! name of the calling procedure, for the message
        logical, intent(out), optional :: eof !! set to true, if present
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        if (present(eof)) then
            eof = .true.
        else
            call sf_raise(err, SF_EOF, SF_KIND_EOF, context//": end of stream")
        end if
    end subroutine end_of_stream

    subroutine stream_read_line(me, line, eof, max_len, err)
        !! Read one line (Python `file.readline()`), without its line ending:
        !! a line feed, or a carriage return and a line feed. At the end of the
        !! stream, a last line without a line ending is returned as it is; the
        !! next call reports the end (see `eof`).
        class(socket_stream_type), intent(inout) :: me !! the stream
        character(len=:), allocatable, intent(out) :: line !! the line (empty on error or at end of stream)
        logical, intent(out), optional :: eof !! true at end of stream (no line); if absent, that is an `SF_EOF` error
        integer, intent(in), optional :: max_len !! longest allowed line, counting a CR; longer gives `SF_EMSGSIZE`
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        logical :: found
        integer :: n

        call read_delimited(me, LF, "read_line", line, found, eof, max_len, err)
        if (.not. found) return
        n = len(line)
        if (n > 0) then
            if (line(n:n) == CR) line = line(1:n - 1)
        end if
    end subroutine stream_read_line

    subroutine stream_read_until(me, data, delim, eof, max_len, err)
        !! Read up to the next `delim` (Python `asyncio.StreamReader.readuntil`),
        !! and return the data before it; the delimiter is consumed but not
        !! returned. At the end of the stream, data without a delimiter is
        !! returned as it is; the next call reports the end (see `eof`).
        class(socket_stream_type), intent(inout) :: me !! the stream
        character(len=:), allocatable, intent(out) :: data !! the data before `delim` (empty on error or at end)
        character(len=*), intent(in) :: delim !! the delimiter; at least one character
        logical, intent(out), optional :: eof !! true at end of stream (no data); if absent, that is an `SF_EOF` error
        integer, intent(in), optional :: max_len !! longest allowed `data`; longer gives `SF_EMSGSIZE`
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        logical :: found

        if (len(delim) == 0) then
            data = ""
            if (present(eof)) eof = .false.
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "read_until: delimiter is empty")
            return
        end if
        call read_delimited(me, delim, "read_until", data, found, eof, max_len, err)
    end subroutine stream_read_until

    subroutine stream_read_exact_char(me, data, n, eof, err)
        !! Read exactly `n` bytes into a string (Python
        !! `asyncio.StreamReader.readexactly`). If the stream ends after some
        !! but not all of them, the error is `SF_EOF` and `data` holds the
        !! bytes that did arrive.
        class(socket_stream_type), intent(inout) :: me !! the stream
        character(len=:), allocatable, intent(out) :: data !! the `n` bytes (fewer only with an `SF_EOF` error)
        integer, intent(in) :: n !! number of bytes to read, 0 or more
        logical, intent(out), optional :: eof !! true at end of stream (no data); if absent, that is an `SF_EOF` error
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        character(len=24) :: got
        character(len=24) :: wanted
        logical :: ok

        data = ""
        if (present(eof)) eof = .false.
        if (n < 0) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "read_exact: n must not be negative")
            return
        end if
        call ensure_buffers(me)
        do while (me%rend - me%rstart + 1 < n)
            if (me%at_end) exit
            call fill(me, ok, err)
            if (.not. ok) return
        end do
        if (me%rend - me%rstart + 1 >= n) then
            data = me%rbuf(me%rstart:me%rstart + n - 1)
            me%rstart = me%rstart + n
        else if (me%rend < me%rstart) then
            call end_of_stream("read_exact", eof, err)
        else
            data = me%rbuf(me%rstart:me%rend)
            me%rstart = me%rend + 1
            write (got, "(i0)") len(data)
            write (wanted, "(i0)") n
            call sf_raise(err, SF_EOF, SF_KIND_EOF, &
                          "read_exact: end of stream after "//trim(got)//" of "//trim(wanted)//" bytes")
        end if
    end subroutine stream_read_exact_char

    ! Typed arrays are filled with the bytes received, as `sendall` sends
    ! them: the machine's byte order and number formats. What the buffer
    ! holds is copied first; the rest is received straight into the array.
    ! The array must be contiguous: a whole array, or a section such as
    ! `a(:, j)` or `a(i:k)`.

    subroutine stream_read_exact_int32(me, data, eof, err)
        !! Fill an `int32` array of any rank, or a scalar, with exactly as many
        !! bytes as it holds. On a timeout or other error nothing is lost:
        !! the bytes received so far stay in the stream for the next read. If
        !! the stream ends partway, the error is `SF_EOF` and the leading bytes
        !! of `data` are those that arrived. The array must be contiguous
        !! (`SF_EINVAL` otherwise).
        class(socket_stream_type), intent(inout) :: me !! the stream
        integer(int32), intent(inout), target :: data(..) !! the array to fill (contiguous)
        logical, intent(out), optional :: eof !! true at end of stream (no data); if absent, that is an `SF_EOF` error
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        logical :: contiguous

        if (present(eof)) eof = .false.
        contiguous = .true.
        if (rank(data) > 0) contiguous = is_contiguous(data)
        if (.not. contiguous) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "read_exact: the array must be contiguous")
        else if (size(data, kind=int64) > 0) then
            call read_memory(me, c_loc(data), size(data, kind=int64) * (storage_size(data) / 8), eof, err)
        end if
    end subroutine stream_read_exact_int32

    subroutine stream_read_exact_int64(me, data, eof, err)
        !! Fill an `int64` array of any rank, or a scalar, with exactly as many
        !! bytes as it holds. See the `int32` form.
        class(socket_stream_type), intent(inout) :: me !! the stream
        integer(int64), intent(inout), target :: data(..) !! the array to fill (contiguous)
        logical, intent(out), optional :: eof !! true at end of stream (no data); if absent, that is an `SF_EOF` error
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        logical :: contiguous

        if (present(eof)) eof = .false.
        contiguous = .true.
        if (rank(data) > 0) contiguous = is_contiguous(data)
        if (.not. contiguous) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "read_exact: the array must be contiguous")
        else if (size(data, kind=int64) > 0) then
            call read_memory(me, c_loc(data), size(data, kind=int64) * (storage_size(data) / 8), eof, err)
        end if
    end subroutine stream_read_exact_int64

    subroutine stream_read_exact_real32(me, data, eof, err)
        !! Fill a `real32` array of any rank, or a scalar, with exactly as many
        !! bytes as it holds. See the `int32` form.
        class(socket_stream_type), intent(inout) :: me !! the stream
        real(real32), intent(inout), target :: data(..) !! the array to fill (contiguous)
        logical, intent(out), optional :: eof !! true at end of stream (no data); if absent, that is an `SF_EOF` error
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        logical :: contiguous

        if (present(eof)) eof = .false.
        contiguous = .true.
        if (rank(data) > 0) contiguous = is_contiguous(data)
        if (.not. contiguous) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "read_exact: the array must be contiguous")
        else if (size(data, kind=int64) > 0) then
            call read_memory(me, c_loc(data), size(data, kind=int64) * (storage_size(data) / 8), eof, err)
        end if
    end subroutine stream_read_exact_real32

    subroutine stream_read_exact_real64(me, data, eof, err)
        !! Fill a `real64` array of any rank, or a scalar, with exactly as many
        !! bytes as it holds. See the `int32` form.
        class(socket_stream_type), intent(inout) :: me !! the stream
        real(real64), intent(inout), target :: data(..) !! the array to fill (contiguous)
        logical, intent(out), optional :: eof !! true at end of stream (no data); if absent, that is an `SF_EOF` error
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        logical :: contiguous

        if (present(eof)) eof = .false.
        contiguous = .true.
        if (rank(data) > 0) contiguous = is_contiguous(data)
        if (.not. contiguous) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "read_exact: the array must be contiguous")
        else if (size(data, kind=int64) > 0) then
            call read_memory(me, c_loc(data), size(data, kind=int64) * (storage_size(data) / 8), eof, err)
        end if
    end subroutine stream_read_exact_real64

    subroutine read_memory(me, address, nbytes, eof, err)
        !! Fill `nbytes` bytes of memory at `address`: first from the read
        !! buffer, then straight from the socket (no copy through the buffer).
        !! On an error other than the end of the stream, the bytes received
        !! are put back into the buffer, so the stream is as it was.
        class(socket_stream_type), intent(inout) :: me !! the stream
        type(c_ptr), intent(in) :: address !! the first byte
        integer(int64), intent(in) :: nbytes !! number of bytes, 1 or more
        logical, intent(out), optional :: eof !! true at end of stream (no data); if absent, that is an `SF_EOF` error
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(int64), parameter :: CHUNK = 2_int64**30 !! most bytes asked of one `recv`
        integer(int8), pointer :: dest(:)
        type(socket_error_type) :: local
        integer(int64) :: got
        integer(int64) :: last
        integer :: take
        integer :: nread
        integer :: i
        character(len=24) :: got_text
        character(len=24) :: wanted_text

        call ensure_buffers(me)
        call c_f_pointer(address, dest, [nbytes])
        take = int(min(int(me%rend - me%rstart + 1, int64), nbytes))
        do i = 1, take
            dest(i) = transfer(me%rbuf(me%rstart + i - 1:me%rstart + i - 1), dest(i))
        end do
        me%rstart = me%rstart + take
        got = take
        do while (got < nbytes)
            if (me%at_end) exit
            last = got + min(nbytes - got, CHUNK)
            call me%sock%recv_into(dest(got + 1:last), nread, err=local)
            if (.not. local%ok()) then
                ! (the buffer's positions are default integers: more than
                ! 2 GiB received cannot go back, and the stream loses them)
                if (got <= huge(0)) call put_back(me, dest(1:got))
                call sf_forward(err, local)
                return
            end if
            if (nread == 0) then
                me%at_end = .true.
            else
                got = got + nread
            end if
        end do
        if (got == nbytes) return
        if (got == 0) then
            call end_of_stream("read_exact", eof, err)
        else
            write (got_text, "(i0)") got
            write (wanted_text, "(i0)") nbytes
            call sf_raise(err, SF_EOF, SF_KIND_EOF, &
                          "read_exact: end of stream after "//trim(got_text)//" of "//trim(wanted_text)//" bytes")
        end if
    end subroutine read_memory

    subroutine put_back(me, bytes)
        !! Return received bytes to the (empty) read buffer, as if they had
        !! not been read: `read_memory` does this when a receive fails partway.
        class(socket_stream_type), intent(inout) :: me !! the stream
        integer(int8), intent(in) :: bytes(:) !! the bytes, in the order received

        integer :: i

        me%rstart = 1
        me%rend = size(bytes)
        if (len(me%rbuf) < size(bytes)) then
            deallocate (me%rbuf)
            allocate (character(len=size(bytes)) :: me%rbuf)
        end if
        do i = 1, size(bytes)
            me%rbuf(i:i) = transfer(bytes(i), me%rbuf(i:i))
        end do
    end subroutine put_back

    subroutine stream_read_exact_bytes(me, data, n, eof, err)
        !! Read exactly `n` bytes into a byte array (Python
        !! `asyncio.StreamReader.readexactly`). If the stream ends after some
        !! but not all of them, the error is `SF_EOF` and `data` holds the
        !! bytes that did arrive.
        class(socket_stream_type), intent(inout) :: me !! the stream
        integer(int8), allocatable, intent(out) :: data(:) !! the `n` bytes (fewer only with an `SF_EOF` error)
        integer, intent(in) :: n !! number of bytes to read, 0 or more
        logical, intent(out), optional :: eof !! true at end of stream (no data); if absent, that is an `SF_EOF` error
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        character(len=:), allocatable :: text

        call stream_read_exact_char(me, text, n, eof, err)
        data = to_bytes(text)
    end subroutine stream_read_exact_bytes

    subroutine stream_read_available_char(me, data, max_bytes, err)
        !! Return the buffered data, or, if there is none, the data of one
        !! `recv` (Python `io.BufferedReader.read1`). Empty data means the
        !! end of the stream, as with `recv`.
        class(socket_stream_type), intent(inout) :: me !! the stream
        character(len=:), allocatable, intent(out) :: data !! the data (empty at end of stream or on error)
        integer, intent(in), optional :: max_bytes !! return at most this many bytes (default: all available)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer :: n
        logical :: ok

        data = ""
        call ensure_buffers(me)
        if (present(max_bytes)) then
            if (max_bytes < 0) then
                call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "read_available: max_bytes must not be negative")
                return
            end if
            if (max_bytes == 0) return
        end if
        if (me%rend < me%rstart) then
            if (.not. me%at_end) then
                call fill(me, ok, err)
                if (.not. ok) return
            end if
        end if
        n = me%rend - me%rstart + 1
        if (present(max_bytes)) n = min(n, max_bytes)
        data = me%rbuf(me%rstart:me%rstart + n - 1)
        me%rstart = me%rstart + n
    end subroutine stream_read_available_char

    subroutine stream_read_available_bytes(me, data, max_bytes, err)
        !! Return the buffered data as bytes, or, if there is none, the data
        !! of one `recv` (Python `io.BufferedReader.read1`). Empty data means
        !! the end of the stream, as with `recv`.
        class(socket_stream_type), intent(inout) :: me !! the stream
        integer(int8), allocatable, intent(out) :: data(:) !! the data (empty at end of stream or on error)
        integer, intent(in), optional :: max_bytes !! return at most this many bytes (default: all available)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        character(len=:), allocatable :: text

        call stream_read_available_char(me, text, max_bytes, err)
        data = to_bytes(text)
    end subroutine stream_read_available_bytes

    subroutine stream_write_char(me, data, err)
        !! Add a string to the write buffer (Python `file.write`). The buffer
        !! is sent when it is full and by `flush` and `close`; data at least as
        !! large as the buffer is sent at once. Errors come from those sends.
        class(socket_stream_type), intent(inout) :: me !! the stream
        character(len=*), intent(in) :: data !! the data
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        type(socket_error_type) :: local

        call ensure_buffers(me)
        if (me%wlen + len(data) > len(me%wbuf)) then
            call stream_flush(me, local)
            if (.not. local%ok()) then
                call sf_forward(err, local)
                return
            end if
        end if
        if (len(data) >= len(me%wbuf)) then
            call me%sock%sendall(data, err=err)
            return
        end if
        me%wbuf(me%wlen + 1:me%wlen + len(data)) = data
        me%wlen = me%wlen + len(data)
    end subroutine stream_write_char

    subroutine stream_write_bytes(me, data, err)
        !! Add a byte array to the write buffer (Python `file.write`). The
        !! buffer is sent when it is full and by `flush` and `close`.
        class(socket_stream_type), intent(inout) :: me !! the stream
        integer(int8), intent(in) :: data(:) !! the data
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        call stream_write_char(me, to_text(data), err)
    end subroutine stream_write_bytes

    subroutine stream_flush(me, err)
        !! Send all buffered data (Python `file.flush`). On error the buffer is
        !! emptied anyway: an unknown part of it was sent, so resending it
        !! could duplicate data.
        class(socket_stream_type), intent(inout) :: me !! the stream
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer :: n

        if (.not. allocated(me%wbuf)) return
        if (me%wlen == 0) return
        n = me%wlen
        me%wlen = 0
        call me%sock%sendall(me%wbuf(1:n), err=err)
    end subroutine stream_flush

    subroutine stream_close(me, err)
        !! Send any buffered data, then close the socket and drop the buffers
        !! (idempotent). The socket is closed even if the flush fails; that
        !! error is reported.
        class(socket_stream_type), intent(inout) :: me !! the stream
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        type(socket_error_type) :: flushed
        type(socket_error_type) :: closed

        if (me%sock%is_open()) call stream_flush(me, flushed)
        call me%sock%close(closed)
        if (allocated(me%rbuf)) deallocate (me%rbuf)
        if (allocated(me%wbuf)) deallocate (me%wbuf)
        me%rstart = 1
        me%rend = 0
        me%wlen = 0
        me%at_end = .false.
        if (.not. flushed%ok()) then
            call sf_forward(err, flushed)
        else if (.not. closed%ok()) then
            call sf_forward(err, closed)
        end if
    end subroutine stream_close

    pure function stream_is_open(me) result(is_open)
        !! True if the stream's socket is open.
        class(socket_stream_type), intent(in) :: me !! the stream
        logical :: is_open !! true until `close`

        is_open = me%sock%is_open()
    end function stream_is_open

    pure function stream_buffered(me) result(n)
        !! Number of received bytes waiting in the read buffer. A selector
        !! does not see them: read them before waiting for more.
        class(socket_stream_type), intent(in) :: me !! the stream
        integer :: n !! bytes that can be read without calling `recv`

        n = max(0, me%rend - me%rstart + 1)
    end function stream_buffered

    pure function to_bytes(text) result(bytes)
        !! The bytes of a string (one at a time: no stack temporary).
        character(len=*), intent(in) :: text !! the string
        integer(int8), allocatable :: bytes(:) !! its bytes

        integer :: i

        allocate (bytes(len(text)))
        do i = 1, len(text)
            bytes(i) = transfer(text(i:i), bytes(i))
        end do
    end function to_bytes

    pure function to_text(bytes) result(text)
        !! A string with the given bytes (one at a time: no stack temporary).
        integer(int8), intent(in) :: bytes(:) !! the bytes
        character(len=:), allocatable :: text !! the string

        integer :: i

        allocate (character(len=size(bytes)) :: text)
        do i = 1, size(bytes)
            text(i:i) = transfer(bytes(i), text(i:i))
        end do
    end function to_text

end module sf_stream
