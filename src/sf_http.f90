module sf_http
    !! A small HTTP/1.1 server for a program that serves a browser or
    !! scripts on the same machine: dashboards, controls and job APIs
    !! (plan.md §6.7). Programs use it through `socket_fortran_http`.
    !!
    !! **A polling API.** The server never calls back into the program. The
    !! program calls `serve` from its own loop, which accepts connections,
    !! reads requests and sends replies without blocking. Complete requests
    !! wait in a queue; the program takes each with `next_request` and
    !! answers it with `reply` (or `start_events`), at once or later:
    !!
    !!```fortran
    !! call http%listen("127.0.0.1", 8080)
    !! do
    !!     call advance()                    ! the program's own work
    !!     call http%serve(0.0_dp)           ! network I/O; never waits
    !!     do while (http%next_request(req))
    !!         select case (req%path)
    !!         case ("/status")
    !!             call http%reply(req, status_json(), content_type="application/json")
    !!         case default
    !!             call http%reply(req, "not found", status=404)
    !!         end select
    !!     end do
    !! end do
    !!```
    !!
    !! **Replies** are queued for each connection and sent as the socket
    !! takes them, so a large reply or a slow client never blocks the
    !! program. A reply to a client that has gone is dropped without an
    !! error: a browser closing a tab must not stop the program. While a
    !! request waits for its reply, its connection is not read.
    !!
    !! **HTTP handled here:** the request line and headers (bounded by
    !! `max_line` and `max_headers`), bodies with `Content-Length` (bounded by
    !! `max_body`), keep-alive and pipelining for HTTP/1.1, HTTP/1.0 (closed
    !! after the reply), `Expect: 100-continue`, `HEAD`, no body for 204 and
    !! 304, and a `Date` header. A request the server cannot accept gets an
    !! error reply (400, 413, 414, 431, 501 or 505) and its connection is
    !! closed; the program never sees it. There is no TLS, no chunked request
    !! body and no JSON parser.
    !!
    !! **Server-Sent Events:** `start_events` answers a request with an event
    !! stream that stays open, and `send_event` sends an event to all such
    !! streams, to those of one path, or to one.

    use sf_kinds, only: dp, int64
    use sf_platform, only: IPPROTO_TCP, TCP_NODELAY
    use sf_errors, only: socket_error_type, sf_raise, sf_forward, SF_EINVAL, SF_ECLOSED, SF_EMSGSIZE, &
                         SF_KIND_INVALID_ARG, SF_KIND_CLOSED
    use sf_sockaddr, only: sockaddr_type
    use sf_socket, only: socket_type
    use sf_selector, only: selector_type, selector_key_type, EVENT_READ, EVENT_WRITE
    use sf_stream, only: socket_stream_type, socket_stream
    use sf_helpers, only: create_server

    implicit none

    private

    character(len=*), parameter :: CRLF = char(13)//char(10) !! HTTP line ending
    character(len=*), parameter :: LF = char(10) !! line feed
    character(len=*), parameter :: CR = char(13) !! carriage return
    character(len=*), parameter :: TAB = char(9) !! horizontal tab
    integer, parameter :: LISTENER = 0 !! selector data value of the listening socket

    ! connection states
    integer, parameter :: FREE = 0 !! unused slot
    integer, parameter :: HEADERS = 1 !! reading a request line and headers
    integer, parameter :: BODY = 2 !! reading a request body
    integer, parameter :: WAITING = 3 !! the request is complete and waits for the program's reply
    integer, parameter :: SENDING = 4 !! sending a reply; then `HEADERS` again (keep-alive) or closed
    integer, parameter :: STREAMING = 5 !! an open event stream (Server-Sent Events)

    type, public :: http_header_type
        !! One request header.
        character(len=:), allocatable :: name !! the name as received, e.g. `Content-Type`
        character(len=:), allocatable :: value !! the value, without surrounding spaces
    end type http_header_type

    type, public :: http_request_type
        !! A complete HTTP request, from `http_server_type%next_request`.
        !! Answer it with `reply` or `start_events` on the same server.
        character(len=:), allocatable :: method !! e.g. `GET` or `POST` (case-sensitive, as sent)
        character(len=:), allocatable :: target !! the request target as sent, e.g. `/run?n=10`
        character(len=:), allocatable :: path !! the target's path, percent-decoded, e.g. `/run`
        character(len=:), allocatable :: query !! the target's query string, not decoded (`""` if none)
        character(len=:), allocatable :: version !! `HTTP/1.1` or `HTTP/1.0`
        character(len=:), allocatable :: body !! the request body (`""` if none)
        type(http_header_type), allocatable :: headers(:) !! the headers, in the order received
        type(sockaddr_type) :: peer !! the client's address
        integer, private :: slot = 0 !! the connection's slot in the server
        integer(int64), private :: serial = 0 !! unique number of the request (0: not from `next_request`)
        logical, private :: answered = .false. !! true once `reply` or `start_events` was called with it
    contains
        procedure :: header => request_header !! the value of a header (case-insensitive name)
        procedure :: param => request_param !! a query or form parameter as text
        procedure, private :: get_param_char => request_get_param_char !! `get_param` into a string
        procedure, private :: get_param_int => request_get_param_int !! `get_param` into an integer
        procedure, private :: get_param_real => request_get_param_real !! `get_param` into a `real(dp)`
        procedure, private :: get_param_logical => request_get_param_logical !! `get_param` into a logical
        generic :: get_param => get_param_char, get_param_int, get_param_real, get_param_logical !! a typed parameter
    end type http_request_type

    type :: connection_type
        !! One client connection (private to the server).
        type(socket_stream_type) :: stream !! the connection; requests are read through the stream
        integer :: state = FREE !! `FREE`, `HEADERS`, `BODY`, `WAITING`, `SENDING` or `STREAMING`
        integer :: watched = 0 !! events registered with the selector (0: not registered)
        logical :: keep_alive = .false. !! keep the connection open after the reply
        logical :: close_after = .false. !! close once the queued output is sent
        integer :: body_length = 0 !! length of the request body being read
        type(sockaddr_type) :: peer !! the client's address
        type(http_request_type) :: req !! the request being read, waiting or answered
        character(len=:), allocatable :: out !! output buffer; what the socket has not taken is `out(first:last)`
        integer :: first = 1 !! position of the first byte not yet sent in `out`
        integer :: last = 0 !! position of the last byte queued in `out`
        character(len=:), allocatable :: events_path !! path of an event stream
    end type connection_type

    type, public :: http_server_type
        !! An HTTP/1.1 server driven by the program's own loop (see the
        !! module documentation). The limits can be changed at any time.
        integer :: max_body = 1048576 !! largest request body accepted, in bytes (larger: 413)
        integer :: max_line = 8192 !! longest request line or header line, in bytes (longer: 414 or 431)
        integer :: max_headers = 100 !! most headers in one request (more: 431)
        integer :: max_connections = 256 !! most open connections; more are closed at once
        integer :: max_backlog = 4194304 !! an event stream with more output waiting than this is closed
        type(socket_type), private :: listener !! the listening socket
        type(selector_type), private :: sel !! watches the listener and the connections
        type(connection_type), allocatable, private :: conns(:) !! the connections, by slot
        integer, allocatable, private :: queue(:) !! slots whose requests wait for `next_request`, oldest first
        integer(int64), private :: last_serial = 0 !! serial number of the last complete request
    contains
        procedure :: listen => server_listen !! start listening
        procedure :: port => server_port !! the port the server listens on
        procedure :: serve => server_serve !! accept, read and send for a while
        procedure :: next_request => server_next_request !! take the next complete request
        procedure :: reply => server_reply !! answer a request
        procedure :: start_events => server_start_events !! answer a request with an event stream
        procedure :: send_event => server_send_event !! send an event to event streams
        procedure :: subscribers => server_subscribers !! number of open event streams
        procedure :: close => server_close !! close every connection and stop listening
    end type http_server_type

contains

    ! ------------------------------------------------------------------
    ! the server
    ! ------------------------------------------------------------------

    subroutine server_listen(me, host, port, backlog, err)
        !! Listen for connections on `host`:`port` (TCP; IPv6 if `host` is a
        !! numeric IPv6 address). Use `"127.0.0.1"` unless the program checks
        !! who is asking: anyone who can reach the port can send requests.
        class(http_server_type), intent(inout) :: me !! the server (not already listening)
        character(len=*), intent(in) :: host !! local address, e.g. `"127.0.0.1"`; `""` for any
        integer, intent(in) :: port !! port number; 0 lets the OS choose (see `port`)
        integer, intent(in), optional :: backlog !! length of the queue of connections not yet accepted
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        type(socket_error_type) :: local

        if (me%listener%is_open()) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "http listen: the server is already listening")
            return
        end if
        call create_server(me%listener, host, port, backlog=backlog, err=local)
        if (local%ok()) call me%listener%setblocking(.false., local)
        if (local%ok()) call me%sel%register(me%listener, EVENT_READ, LISTENER, local)
        if (.not. local%ok()) then
            call me%listener%close()
            call sf_forward(err, local)
            return
        end if
        if (allocated(me%conns)) deallocate (me%conns)
        allocate (me%conns(8))
        me%queue = [integer ::]
    end subroutine server_listen

    function server_port(me) result(port)
        !! The port the server listens on (useful after listening on port 0).
        class(http_server_type), intent(in) :: me !! the server
        integer :: port !! the port number; 0 if the server is not listening

        type(sockaddr_type) :: addr
        type(socket_error_type) :: err

        port = 0
        if (.not. me%listener%is_open()) return
        call me%listener%getsockname(addr, err)
        if (err%ok()) port = addr%port()
    end function server_port

    subroutine server_serve(me, timeout, err)
        !! Accept connections, read requests and send replies for up to
        !! `timeout` seconds, returning as soon as a complete request waits
        !! for `next_request`. With `timeout` 0 it does what can be done now
        !! and returns: the call to make between the steps of a computation.
        !! Without `timeout` it waits until a request is complete.
        class(http_server_type), intent(inout) :: me !! the server
        real(dp), intent(in), optional :: timeout !! seconds to serve at most; absent: until a request is complete
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        type(selector_key_type), allocatable :: ready(:)
        type(socket_error_type) :: local
        integer(int64) :: start
        integer(int64) :: now
        integer(int64) :: rate
        real(dp) :: left
        real(dp) :: wait
        integer :: k
        integer :: slot

        if (.not. me%listener%is_open()) then
            call sf_raise(err, SF_ECLOSED, SF_KIND_CLOSED, "http serve: the server is not listening")
            return
        end if
        call system_clock(start, rate)
        do
            call read_buffered(me)
            call system_clock(now)
            left = huge(1.0_dp)
            if (present(timeout)) left = timeout - real(now - start, dp) / real(rate, dp)
            wait = max(left, 0.0_dp)
            if (.not. present(timeout)) wait = -1.0_dp
            if (size(me%queue) > 0) wait = 0.0_dp
            call me%sel%select(ready, timeout=wait, err=local)
            if (.not. local%ok()) then
                call sf_forward(err, local)
                return
            end if
            do k = 1, size(ready)
                slot = ready(k)%data
                if (slot == LISTENER) then
                    call accept_all(me)
                    cycle
                end if
                ! (a connection may have been closed earlier in this round)
                if (me%conns(slot)%state == FREE) cycle
                if (iand(ready(k)%ready, EVENT_WRITE) /= 0) call flush_output(me, slot)
                if (me%conns(slot)%state == FREE) cycle
                if (iand(ready(k)%ready, EVENT_READ) /= 0) call on_readable(me, slot)
            end do
            if (size(me%queue) > 0) exit
            if (left <= 0.0_dp) exit
        end do
    end subroutine server_serve

    function server_next_request(me, req) result(found)
        !! Take the oldest complete request, if any. Answer it with `reply`
        !! or `start_events`, at once or later; until then its connection is
        !! not read.
        class(http_server_type), intent(inout) :: me !! the server
        type(http_request_type), intent(out) :: req !! the request (unchanged default if none)
        logical :: found !! true if there was a request

        integer :: slot

        found = .false.
        if (.not. allocated(me%queue)) return
        do while (size(me%queue) > 0)
            slot = me%queue(1)
            me%queue = me%queue(2:)
            if (me%conns(slot)%state == WAITING) then
                req = me%conns(slot)%req
                me%conns(slot)%req%body = "" ! the program has it now
                found = .true.
                return
            end if
        end do
    end function server_next_request

    subroutine server_reply(me, req, body, status, content_type, headers, err)
        !! Answer a request from `next_request`: queue the response and send
        !! what the socket takes now. The rest is sent by later `serve` calls.
        !! If the client has gone, the reply is dropped without an error.
        !! Answering a request twice is an error.
        !!
        !! The response has `Date`, `Content-Type` and `Content-Length`
        !! headers (none of the last two for 204 and 304), then `headers`. A
        !! `HEAD` request gets the headers only.
        class(http_server_type), intent(inout) :: me !! the server the request came from
        type(http_request_type), intent(inout) :: req !! the request; marked as answered
        character(len=*), intent(in) :: body !! the body (any bytes)
        integer, intent(in), optional :: status !! status code, 200 to 999 (default 200)
        character(len=*), intent(in), optional :: content_type !! default `text/plain; charset=utf-8`
        character(len=*), intent(in), optional :: headers(:) !! more headers, each `Name: value` (blank ones are skipped)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        character(len=:), allocatable :: extra
        integer :: code
        logical :: ok
        logical :: live

        code = 200
        if (present(status)) code = status
        if (code < 200 .or. code > 999) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "http reply: status must be from 200 to 999")
            return
        end if
        extra = ""
        if (present(headers)) then
            call join_headers(headers, extra, ok)
            if (.not. ok) then
                call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, &
                              "http reply: a header must not contain a line break, and needs a name and a colon")
                return
            end if
        end if
        call take_request(me, req, "http reply", live, ok, err)
        if (.not. ok) return
        if (.not. live) return
        if (present(content_type)) then
            call send_response(me, req%slot, code, content_type, body, extra)
        else
            call send_response(me, req%slot, code, "text/plain; charset=utf-8", body, extra)
        end if
    end subroutine server_reply

    subroutine server_start_events(me, req, retry, err)
        !! Answer a request with a Server-Sent Events stream (`text/event-stream`)
        !! that stays open: events from `send_event` go to it until the
        !! client leaves or the server closes. If the client has gone, this
        !! does nothing. A browser reads the stream with `EventSource`.
        class(http_server_type), intent(inout) :: me !! the server the request came from
        type(http_request_type), intent(inout) :: req !! the request; marked as answered
        integer, intent(in), optional :: retry !! milliseconds a browser waits before reconnecting
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        character(len=:), allocatable :: head
        logical :: ok
        logical :: live

        if (present(retry)) then
            if (retry < 0) then
                call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "http start_events: retry must not be negative")
                return
            end if
        end if
        call take_request(me, req, "http start_events", live, ok, err)
        if (.not. ok) return
        if (.not. live) return
        head = "HTTP/1.1 200 OK"//CRLF//"Date: "//http_date()//CRLF// &
               "Content-Type: text/event-stream"//CRLF//"Cache-Control: no-store"//CRLF//CRLF
        associate (conn => me%conns(req%slot))
            if (req%method == "HEAD") then
                conn%state = SENDING
                conn%close_after = .true.
                call queue_output(me, req%slot, head)
                return
            end if
            conn%state = STREAMING
            conn%events_path = req%path
            if (present(retry)) head = head//"retry: "//itoa(retry)//LF//LF
        end associate
        call queue_output(me, req%slot, head)
    end subroutine server_start_events

    subroutine server_send_event(me, data, event, id, path, to)
        !! Send one event to the open event streams: all of them, those
        !! started for `path`, or the one started for the request `to`. Each
        !! line of `data` becomes a `data:` line. A stream whose client
        !! reads too slowly (more than `max_backlog` bytes waiting) is closed;
        !! browsers reconnect by themselves.
        class(http_server_type), intent(inout) :: me !! the server
        character(len=*), intent(in) :: data !! the event data; may have several lines
        character(len=*), intent(in), optional :: event !! the event type (`EventSource` listeners by name)
        character(len=*), intent(in), optional :: id !! the event id (a reconnecting browser sends the last one)
        character(len=*), intent(in), optional :: path !! only streams started for this path
        type(http_request_type), intent(in), optional :: to !! only the stream started for this request

        character(len=:), allocatable :: message
        integer :: slot
        integer :: start
        integer :: stop
        logical :: wanted

        message = ""
        if (present(event)) message = message//"event: "//one_line(event)//LF
        if (present(id)) message = message//"id: "//one_line(id)//LF
        start = 1
        do
            stop = index(data(start:), LF)
            if (stop == 0) then
                message = message//"data: "//without_cr(data(start:))//LF
                exit
            end if
            message = message//"data: "//without_cr(data(start:start + stop - 2))//LF
            start = start + stop
        end do
        message = message//LF
        if (.not. allocated(me%conns)) return
        do slot = 1, size(me%conns)
            if (me%conns(slot)%state /= STREAMING) cycle
            wanted = .true.
            if (present(path)) wanted = me%conns(slot)%events_path == path
            if (present(to)) wanted = me%conns(slot)%req%serial == to%serial
            if (.not. wanted) cycle
            if (pending(me%conns(slot)) > me%max_backlog) then
                call drop(me, slot)
            else
                call queue_output(me, slot, message)
            end if
        end do
    end subroutine server_send_event

    function server_subscribers(me, path) result(n)
        !! Number of open event streams, or of those started for `path`.
        class(http_server_type), intent(in) :: me !! the server
        character(len=*), intent(in), optional :: path !! count only streams started for this path
        integer :: n !! the number of streams

        integer :: slot

        n = 0
        if (.not. allocated(me%conns)) return
        do slot = 1, size(me%conns)
            if (me%conns(slot)%state /= STREAMING) cycle
            if (present(path)) then
                if (me%conns(slot)%events_path /= path) cycle
            end if
            n = n + 1
        end do
    end function server_subscribers

    subroutine server_close(me)
        !! Close every connection (output not yet sent is lost) and stop
        !! listening. The server can listen again afterwards.
        class(http_server_type), intent(inout) :: me !! the server

        integer :: slot

        if (allocated(me%conns)) then
            do slot = 1, size(me%conns)
                if (me%conns(slot)%state /= FREE) call drop(me, slot)
            end do
            deallocate (me%conns)
        end if
        call me%sel%close()
        call me%listener%close()
        me%queue = [integer ::]
    end subroutine server_close

    ! ------------------------------------------------------------------
    ! connections
    ! ------------------------------------------------------------------

    subroutine accept_all(me)
        !! Accept every waiting connection (the listener is non-blocking). A
        !! connection beyond `max_connections`, or one that fails to set up,
        !! is closed at once.
        type(http_server_type), intent(inout) :: me !! the server

        type(socket_type) :: sock
        type(sockaddr_type) :: peer
        type(socket_error_type) :: err
        integer :: slot

        do
            call me%listener%accept(sock, peer, err)
            if (.not. err%ok()) return ! would block, or the client gave up before it was accepted
            if (count(me%conns%state /= FREE) >= me%max_connections) then
                call sock%close()
                cycle
            end if
            slot = free_slot(me)
            call socket_stream(me%conns(slot)%stream, sock, err=err)
            if (err%ok()) call me%conns(slot)%stream%sock%settimeout(0.0_dp, err)
            if (.not. err%ok()) then
                call sock%close()
                call me%conns(slot)%stream%close(err)
                cycle
            end if
            ! small replies and events should go out at once
            call me%conns(slot)%stream%sock%setsockopt(IPPROTO_TCP, TCP_NODELAY, .true., err)
            me%conns(slot)%state = HEADERS
            me%conns(slot)%watched = 0
            me%conns(slot)%peer = peer
            call clear_output(me%conns(slot))
            call new_request(me, slot)
            call update_watch(me, slot)
        end do
    end subroutine accept_all

    function free_slot(me) result(slot)
        !! A free connection slot, growing the table if every slot is in use.
        type(http_server_type), intent(inout) :: me !! the server
        integer :: slot !! index into `conns`

        type(connection_type), allocatable :: grown(:)

        do slot = 1, size(me%conns)
            if (me%conns(slot)%state == FREE) return
        end do
        slot = size(me%conns) + 1
        allocate (grown(2*size(me%conns)))
        grown(1:size(me%conns)) = me%conns
        call move_alloc(grown, me%conns)
    end function free_slot

    subroutine new_request(me, slot)
        !! Start reading a new request on a connection.
        type(http_server_type), intent(inout) :: me !! the server
        integer, intent(in) :: slot !! the connection

        type(http_request_type) :: empty

        me%conns(slot)%req = empty
        me%conns(slot)%body_length = 0
        me%conns(slot)%keep_alive = .false.
        me%conns(slot)%close_after = .false.
    end subroutine new_request

    subroutine on_readable(me, slot)
        !! Handle a connection the selector reports readable.
        type(http_server_type), intent(inout) :: me !! the server
        integer, intent(in) :: slot !! the connection

        character(len=:), allocatable :: data
        type(socket_error_type) :: err

        select case (me%conns(slot)%state)
        case (HEADERS, BODY)
            call read_request(me, slot)
        case (STREAMING)
            ! an event stream's client sends nothing more: readable means it left
            call me%conns(slot)%stream%read_available(data, err=err)
            if (err%is_would_block()) return
            if (.not. err%ok()) then
                call drop(me, slot)
            else if (len(data) == 0) then
                call drop(me, slot)
            end if
        end select
    end subroutine on_readable

    subroutine read_buffered(me)
        !! Read the requests already in a stream's buffer: a request
        !! pipelined behind one that has now been answered. The selector does
        !! not see buffered data.
        type(http_server_type), intent(inout) :: me !! the server

        integer :: slot

        do slot = 1, size(me%conns)
            if (me%conns(slot)%state /= HEADERS) cycle
            if (me%conns(slot)%stream%buffered() > 0) call read_request(me, slot)
        end do
    end subroutine read_buffered

    subroutine read_request(me, slot)
        !! Read as much of a request as has arrived: the request line and
        !! headers line by line, then the body. A complete request goes into
        !! the queue for `next_request`.
        type(http_server_type), intent(inout) :: me !! the server
        integer, intent(in) :: slot !! the connection

        character(len=:), allocatable :: line
        type(socket_error_type) :: err
        logical :: eof

        do
            if (me%conns(slot)%state == BODY) then
                call me%conns(slot)%stream%read_exact(line, me%conns(slot)%body_length, eof=eof, err=err)
                if (err%is_would_block()) return ! the rest of the body has not arrived yet
                if (eof) then
                    call drop(me, slot)
                    return
                end if
                if (.not. err%ok()) then
                    call drop(me, slot) ! including a body cut short by the client
                    return
                end if
                me%conns(slot)%req%body = line
                call complete(me, slot)
                return
            end if
            call me%conns(slot)%stream%read_line(line, eof=eof, max_len=me%max_line, err=err)
            if (err%is_would_block()) return ! the rest has not arrived yet
            if (eof) then
                call drop(me, slot) ! the client closed the connection between requests
                return
            end if
            if (err%code == SF_EMSGSIZE) then
                if (allocated(me%conns(slot)%req%method)) then
                    call fail(me, slot, 431, "header line too long")
                else
                    call fail(me, slot, 414, "request line too long")
                end if
                return
            end if
            if (.not. err%ok()) then
                call drop(me, slot)
                return
            end if
            if (.not. allocated(me%conns(slot)%req%method)) then
                if (len(line) == 0) cycle ! empty lines before a request are allowed
                call parse_request_line(me, slot, line)
                if (me%conns(slot)%state /= HEADERS) return
            else if (len(line) == 0) then
                call end_of_headers(me, slot)
                if (me%conns(slot)%state /= BODY) return
            else
                call add_header(me, slot, line)
                if (me%conns(slot)%state /= HEADERS) return
            end if
        end do
    end subroutine read_request

    subroutine parse_request_line(me, slot, line)
        !! Parse `METHOD target HTTP/1.x` into the connection's request, or
        !! answer 400 or 505.
        type(http_server_type), intent(inout) :: me !! the server
        integer, intent(in) :: slot !! the connection
        character(len=*), intent(in) :: line !! the request line, without its line ending

        integer :: first
        integer :: second
        character(len=:), allocatable :: target
        character(len=:), allocatable :: version

        first = index(line, " ")
        second = 0
        if (first > 1) second = index(line(first + 1:), " ")
        if (second <= 1) then
            call fail(me, slot, 400, "malformed request line")
            return
        end if
        target = line(first + 1:first + second - 1)
        version = line(first + second + 1:)
        if (.not. is_token(line(1:first - 1))) then
            call fail(me, slot, 400, "malformed method")
            return
        end if
        if (version /= "HTTP/1.1" .and. version /= "HTTP/1.0") then
            if (index(version, "HTTP/") == 1) then
                call fail(me, slot, 505, "only HTTP/1.0 and HTTP/1.1 are supported")
            else
                call fail(me, slot, 400, "malformed request line")
            end if
            return
        end if
        associate (req => me%conns(slot)%req)
            req%method = line(1:first - 1)
            req%version = version
            call split_target(target, req%target, req%path, req%query)
            allocate (req%headers(0))
            req%body = ""
        end associate
        if (len(me%conns(slot)%req%path) == 0) call fail(me, slot, 400, "malformed request target")
    end subroutine parse_request_line

    subroutine add_header(me, slot, line)
        !! Add one header line to the connection's request, or answer 400
        !! or 431.
        type(http_server_type), intent(inout) :: me !! the server
        integer, intent(in) :: slot !! the connection
        character(len=*), intent(in) :: line !! the header line, without its line ending

        integer :: colon
        type(http_header_type) :: header

        if (line(1:1) == " " .or. line(1:1) == TAB) then
            call fail(me, slot, 400, "folded header lines are not allowed")
            return
        end if
        colon = index(line, ":")
        if (colon <= 1) then
            call fail(me, slot, 400, "malformed header")
            return
        end if
        if (.not. is_token(line(1:colon - 1))) then
            call fail(me, slot, 400, "malformed header name")
            return
        end if
        if (size(me%conns(slot)%req%headers) >= me%max_headers) then
            call fail(me, slot, 431, "too many headers")
            return
        end if
        header%name = line(1:colon - 1)
        header%value = strip(line(colon + 1:))
        me%conns(slot)%req%headers = [me%conns(slot)%req%headers, header]
    end subroutine add_header

    subroutine end_of_headers(me, slot)
        !! The headers are complete: work out the body length and whether
        !! the connection stays open, then read the body or finish.
        type(http_server_type), intent(inout) :: me !! the server
        integer, intent(in) :: slot !! the connection

        character(len=:), allocatable :: value
        integer :: length
        integer :: ios

        associate (conn => me%conns(slot))
            if (len(conn%req%header("Transfer-Encoding")) > 0) then
                call fail(me, slot, 501, "Transfer-Encoding in requests is not supported; send Content-Length")
                return
            end if
            length = 0
            value = conn%req%header("Content-Length")
            if (len(value) > 0) then
                ios = 1
                if (len(value) <= 9) then
                    if (verify(value, "0123456789") == 0) read (value, *, iostat=ios) length
                end if
                if (ios /= 0) then
                    call fail(me, slot, 400, "malformed Content-Length")
                    return
                end if
                if (length > me%max_body) then
                    call fail(me, slot, 413, "request body too large")
                    return
                end if
            end if
            conn%body_length = length
            conn%keep_alive = conn%req%version == "HTTP/1.1"
            if (has_token(conn%req%header("Connection"), "close")) conn%keep_alive = .false.
            if (length == 0) then
                call complete(me, slot)
                return
            end if
            conn%state = BODY
            if (lower(conn%req%header("Expect")) == "100-continue") then
                call queue_output(me, slot, "HTTP/1.1 100 Continue"//CRLF//CRLF)
            end if
        end associate
    end subroutine end_of_headers

    subroutine complete(me, slot)
        !! A request is complete: give it a serial number and queue it for
        !! `next_request`. The connection is not read until it is answered.
        type(http_server_type), intent(inout) :: me !! the server
        integer, intent(in) :: slot !! the connection

        me%last_serial = me%last_serial + 1
        me%conns(slot)%req%serial = me%last_serial
        me%conns(slot)%req%slot = slot
        me%conns(slot)%req%peer = me%conns(slot)%peer
        me%conns(slot)%state = WAITING
        me%queue = [me%queue, slot]
        call update_watch(me, slot)
    end subroutine complete

    subroutine take_request(me, req, context, live, ok, err)
        !! Check that `req` can be answered and mark it answered. `live` is
        !! false if its client has gone (or the server was closed).
        type(http_server_type), intent(inout) :: me !! the server
        type(http_request_type), intent(inout) :: req !! the request
        character(len=*), intent(in) :: context !! the caller, for error messages
        logical, intent(out) :: live !! true if the connection still waits for this reply
        logical, intent(out) :: ok !! false if `req` cannot be answered (error raised)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        live = .false.
        ok = .false.
        if (req%serial == 0) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, context//": the request did not come from next_request")
            return
        end if
        if (req%answered) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, context//": the request was already answered")
            return
        end if
        ok = .true.
        req%answered = .true.
        if (.not. allocated(me%conns)) return
        if (req%slot < 1 .or. req%slot > size(me%conns)) return
        if (me%conns(req%slot)%state /= WAITING) return
        if (me%conns(req%slot)%req%serial /= req%serial) return
        live = .true.
    end subroutine take_request

    subroutine send_response(me, slot, status, content_type, body, extra)
        !! Queue a complete response on a connection that waits for one.
        type(http_server_type), intent(inout) :: me !! the server
        integer, intent(in) :: slot !! the connection
        integer, intent(in) :: status !! status code
        character(len=*), intent(in) :: content_type !! the body's media type
        character(len=*), intent(in) :: body !! the body
        character(len=*), intent(in) :: extra !! more header lines, each ending in CRLF

        character(len=:), allocatable :: head
        logical :: with_body

        with_body = status /= 204 .and. status /= 304
        head = "HTTP/1.1 "//itoa(status)//" "//reason(status)//CRLF//"Date: "//http_date()//CRLF
        if (with_body) then
            head = head//"Content-Type: "//content_type//CRLF//"Content-Length: "//itoa(len(body))//CRLF
        end if
        head = head//extra
        associate (conn => me%conns(slot))
            if (.not. conn%keep_alive) head = head//"Connection: close"//CRLF
            head = head//CRLF
            conn%state = SENDING
            conn%close_after = .not. conn%keep_alive
            if (allocated(conn%req%method)) then
                if (conn%req%method == "HEAD") with_body = .false.
            end if
        end associate
        call append_output(me%conns(slot), head)
        if (with_body) call append_output(me%conns(slot), body) ! (separately: no copy of a large body)
        call flush_output(me, slot)
    end subroutine send_response

    subroutine fail(me, slot, status, message)
        !! Answer a request the server cannot accept with an error, then
        !! close the connection.
        type(http_server_type), intent(inout) :: me !! the server
        integer, intent(in) :: slot !! the connection
        integer, intent(in) :: status !! status code, e.g. 400
        character(len=*), intent(in) :: message !! the body

        me%conns(slot)%keep_alive = .false.
        call send_response(me, slot, status, "text/plain; charset=utf-8", message//LF, "")
    end subroutine fail

    subroutine queue_output(me, slot, text)
        !! Add text to a connection's output and send what the socket takes now.
        type(http_server_type), intent(inout) :: me !! the server
        integer, intent(in) :: slot !! the connection
        character(len=*), intent(in) :: text !! the text to send

        call append_output(me%conns(slot), text)
        call flush_output(me, slot)
    end subroutine queue_output

    subroutine append_output(conn, text)
        !! Add text to a connection's output buffer, growing it if needed.
        !! Data is only ever copied by substring assignment between distinct
        !! buffers: no large temporary, which ifx would put on the stack
        !! (plan.md F26).
        type(connection_type), intent(inout) :: conn !! the connection
        character(len=*), intent(in) :: text !! the text to queue

        character(len=:), allocatable :: grown
        integer :: n

        if (len(text) == 0) return
        if (.not. allocated(conn%out)) then
            allocate (character(len=max(4096, len(text))) :: conn%out)
            conn%first = 1
            conn%last = 0
        end if
        if (conn%last + len(text) > len(conn%out)) then
            n = pending(conn)
            allocate (character(len=max(2*len(conn%out), n + len(text))) :: grown)
            if (n > 0) grown(1:n) = conn%out(conn%first:conn%last)
            call move_alloc(grown, conn%out)
            conn%first = 1
            conn%last = n
        end if
        conn%out(conn%last + 1:conn%last + len(text)) = text
        conn%last = conn%last + len(text)
    end subroutine append_output

    pure function pending(conn) result(n)
        !! Number of queued bytes the socket has not taken yet.
        type(connection_type), intent(in) :: conn !! the connection
        integer :: n !! the number of bytes

        n = conn%last - conn%first + 1
    end function pending

    subroutine clear_output(conn)
        !! Empty a connection's output buffer, freeing it if it grew large.
        type(connection_type), intent(inout) :: conn !! the connection

        conn%first = 1
        conn%last = 0
        if (allocated(conn%out)) then
            if (len(conn%out) > 65536) deallocate (conn%out)
        end if
    end subroutine clear_output

    subroutine flush_output(me, slot)
        !! Send as much queued output as the socket takes. A reply that is
        !! sent completely ends with the connection closed, or ready for the
        !! next request (keep-alive).
        type(http_server_type), intent(inout) :: me !! the server
        integer, intent(in) :: slot !! the connection

        type(socket_error_type) :: err
        integer :: nsent

        associate (conn => me%conns(slot))
            do while (pending(conn) > 0)
                call conn%stream%sock%send(conn%out(conn%first:conn%last), nsent, err=err)
                if (err%is_would_block()) exit
                if (.not. err%ok()) then
                    call drop(me, slot) ! e.g. the client has gone
                    return
                end if
                conn%first = conn%first + nsent
            end do
            if (pending(conn) == 0) then
                call clear_output(conn)
                if (conn%state == SENDING) then
                    if (conn%close_after) then
                        call drop(me, slot)
                        return
                    end if
                    conn%state = HEADERS ! a pipelined request is read by `serve` (`read_buffered`)
                    call new_request(me, slot)
                end if
            end if
        end associate
        call update_watch(me, slot)
    end subroutine flush_output

    subroutine update_watch(me, slot)
        !! Register, change or remove a connection's selector events to
        !! match its state: read while reading a request or streaming, write
        !! while output is queued, nothing while the program has its request.
        type(http_server_type), intent(inout) :: me !! the server
        integer, intent(in) :: slot !! the connection

        integer :: events
        type(socket_error_type) :: err

        associate (conn => me%conns(slot))
            events = 0
            select case (conn%state)
            case (HEADERS, BODY, STREAMING)
                events = EVENT_READ
            end select
            if (pending(conn) > 0) events = ior(events, EVENT_WRITE)
            if (events == conn%watched) return
            if (events == 0) then
                call me%sel%unregister(conn%stream%sock, err)
            else if (conn%watched == 0) then
                call me%sel%register(conn%stream%sock, events, slot, err)
            else
                call me%sel%modify(conn%stream%sock, events, err=err)
            end if
            conn%watched = events
        end associate
    end subroutine update_watch

    subroutine drop(me, slot)
        !! Close a connection and free its slot.
        type(http_server_type), intent(inout) :: me !! the server
        integer, intent(in) :: slot !! the connection

        type(socket_error_type) :: err

        associate (conn => me%conns(slot))
            if (conn%watched /= 0) call me%sel%unregister(conn%stream%sock, err)
            call conn%stream%close(err)
            conn%watched = 0
            conn%state = FREE
            call clear_output(conn)
        end associate
        call new_request(me, slot)
    end subroutine drop

    ! ------------------------------------------------------------------
    ! requests
    ! ------------------------------------------------------------------

    function request_header(me, name) result(value)
        !! The value of the first header called `name` (any case), or `""`.
        class(http_request_type), intent(in) :: me !! the request
        character(len=*), intent(in) :: name !! the header name, e.g. `"Content-Type"`
        character(len=:), allocatable :: value !! its value

        integer :: k

        value = ""
        if (.not. allocated(me%headers)) return
        do k = 1, size(me%headers)
            if (lower(me%headers(k)%name) == lower(name)) then
                value = me%headers(k)%value
                return
            end if
        end do
    end function request_header

    function request_param(me, name, default) result(value)
        !! A parameter from the query string or, for a form `POST`
        !! (`application/x-www-form-urlencoded`), the body, percent-decoded.
        !! The query string is searched first.
        class(http_request_type), intent(in) :: me !! the request
        character(len=*), intent(in) :: name !! the parameter name
        character(len=*), intent(in), optional :: default !! returned if there is no such parameter (default `""`)
        character(len=:), allocatable :: value !! the value

        logical :: found

        call find_param(me, name, value, found)
        if (.not. found) then
            value = ""
            if (present(default)) value = default
        end if
    end function request_param

    subroutine request_get_param_char(me, name, value, found, err)
        !! A parameter (see `param`) as text. `value` is unchanged if there
        !! is no such parameter.
        class(http_request_type), intent(in) :: me !! the request
        character(len=*), intent(in) :: name !! the parameter name
        character(len=:), allocatable, intent(inout) :: value !! the value
        logical, intent(out), optional :: found !! true if the parameter was there
        type(socket_error_type), intent(out), optional :: err !! error status (always success: text always converts)

        character(len=:), allocatable :: text
        logical :: there

        call find_param(me, name, text, there)
        if (there) value = text
        if (present(found)) found = there
    end subroutine request_get_param_char

    subroutine request_get_param_int(me, name, value, found, err)
        !! A parameter (see `param`) as an integer. `value` is unchanged if
        !! there is no such parameter; a value that is not an integer is an
        !! `SF_EINVAL` error (pass `err` and answer 400).
        class(http_request_type), intent(in) :: me !! the request
        character(len=*), intent(in) :: name !! the parameter name
        integer, intent(inout) :: value !! the value
        logical, intent(out), optional :: found !! true if the parameter was there
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        character(len=:), allocatable :: text
        logical :: there
        integer :: number
        integer :: ios

        call find_param(me, name, text, there)
        if (present(found)) found = there
        if (.not. there) return
        ios = 1
        if (is_number(text, "+-0123456789")) read (text, *, iostat=ios) number
        if (ios /= 0) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "parameter "//name//" is not an integer: "//text)
            return
        end if
        value = number
    end subroutine request_get_param_int

    subroutine request_get_param_real(me, name, value, found, err)
        !! A parameter (see `param`) as a `real(dp)`. `value` is unchanged if
        !! there is no such parameter; a value that is not a number is an
        !! `SF_EINVAL` error (pass `err` and answer 400).
        class(http_request_type), intent(in) :: me !! the request
        character(len=*), intent(in) :: name !! the parameter name
        real(dp), intent(inout) :: value !! the value
        logical, intent(out), optional :: found !! true if the parameter was there
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        character(len=:), allocatable :: text
        logical :: there
        real(dp) :: number
        integer :: ios

        call find_param(me, name, text, there)
        if (present(found)) found = there
        if (.not. there) return
        ios = 1
        if (is_number(text, "+-.0123456789eEdD")) read (text, *, iostat=ios) number
        if (ios /= 0) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "parameter "//name//" is not a number: "//text)
            return
        end if
        value = number
    end subroutine request_get_param_real

    subroutine request_get_param_logical(me, name, value, found, err)
        !! A parameter (see `param`) as a logical: `true`, `yes`, `on` or `1`,
        !! or `false`, `no`, `off` or `0`, in any case (an HTML checkbox sends
        !! `on`). `value` is unchanged if there is no such parameter; any
        !! other value is an `SF_EINVAL` error.
        class(http_request_type), intent(in) :: me !! the request
        character(len=*), intent(in) :: name !! the parameter name
        logical, intent(inout) :: value !! the value
        logical, intent(out), optional :: found !! true if the parameter was there
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        character(len=:), allocatable :: text
        logical :: there

        call find_param(me, name, text, there)
        if (present(found)) found = there
        if (.not. there) return
        select case (lower(text))
        case ("true", "yes", "on", "1")
            value = .true.
        case ("false", "no", "off", "0")
            value = .false.
        case default
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "parameter "//name//" is not true or false: "//text)
            return
        end select
    end subroutine request_get_param_logical

    subroutine find_param(req, name, value, found)
        !! Look up a parameter in the query string, then in a form body.
        type(http_request_type), intent(in) :: req !! the request
        character(len=*), intent(in) :: name !! the parameter name
        character(len=:), allocatable, intent(out) :: value !! the decoded value (`""` if not found)
        logical, intent(out) :: found !! true if the parameter was there

        value = ""
        found = .false.
        if (allocated(req%query)) call lookup(req%query, name, value, found)
        if (found) return
        if (.not. allocated(req%body)) return
        if (index(lower(req%header("Content-Type")), "application/x-www-form-urlencoded") == 1) then
            call lookup(req%body, name, value, found)
        end if
    end subroutine find_param

    subroutine lookup(text, name, value, found)
        !! Find `name` in `name=value&name=value` text (`+` is a space, `%XX`
        !! a byte). A name without `=` has the value `""`.
        character(len=*), intent(in) :: text !! the encoded pairs
        character(len=*), intent(in) :: name !! the decoded name to find
        character(len=:), allocatable, intent(out) :: value !! the decoded value of the first match
        logical, intent(out) :: found !! true if `name` was there

        integer :: start
        integer :: stop
        integer :: equals
        character(len=:), allocatable :: pair

        value = ""
        found = .false.
        start = 1
        do while (start <= len(text))
            stop = index(text(start:), "&")
            if (stop == 0) then
                pair = text(start:)
                start = len(text) + 1
            else
                pair = text(start:start + stop - 2)
                start = start + stop
            end if
            equals = index(pair, "=")
            if (equals == 0) then
                if (url_decode(pair, .true.) == name) then
                    found = .true.
                    return
                end if
            else if (url_decode(pair(1:equals - 1), .true.) == name) then
                value = url_decode(pair(equals + 1:), .true.)
                found = .true.
                return
            end if
        end do
    end subroutine lookup

    ! ------------------------------------------------------------------
    ! text helpers
    ! ------------------------------------------------------------------

    subroutine split_target(target, raw, path, query)
        !! Split a request target into its decoded path and its query string.
        !! An absolute target (`http://host/path`) keeps only the path.
        character(len=*), intent(in) :: target !! the target as sent
        character(len=:), allocatable, intent(out) :: raw !! the target as sent
        character(len=:), allocatable, intent(out) :: path !! the decoded path (`""` if the target is malformed)
        character(len=:), allocatable, intent(out) :: query !! the query string (`""` if none)

        character(len=:), allocatable :: rest
        integer :: k

        raw = target
        rest = target
        k = index(rest, "#")
        if (k > 0) rest = rest(1:k - 1)
        k = index(rest, "://")
        if (k > 0) then
            if (index(rest(k + 3:), "/") == 0) then
                rest = "/"
            else
                rest = rest(k + 3 + index(rest(k + 3:), "/") - 1:)
            end if
        end if
        query = ""
        k = index(rest, "?")
        if (k > 0) then
            query = rest(k + 1:)
            rest = rest(1:k - 1)
        end if
        path = ""
        if (rest == "*") then
            path = rest
        else if (len(rest) > 0) then
            if (rest(1:1) == "/") path = url_decode(rest, .false.)
        end if
    end subroutine split_target

    function url_decode(text, plus_is_space) result(decoded)
        !! Decode `%XX` escapes (and `+` as a space in query strings). A `%`
        !! not followed by two hex digits is kept as it is.
        character(len=*), intent(in) :: text !! the encoded text
        logical, intent(in) :: plus_is_space !! decode `+` as a space
        character(len=:), allocatable :: decoded !! the decoded text

        character(len=*), parameter :: HEX = "0123456789abcdef" !! hex digits, for `index`
        integer :: k
        integer :: n
        integer :: hi
        integer :: lo

        allocate (character(len=len(text)) :: decoded)
        n = 0
        k = 1
        do while (k <= len(text))
            n = n + 1
            decoded(n:n) = text(k:k)
            if (text(k:k) == "+") then
                if (plus_is_space) decoded(n:n) = " "
            else if (text(k:k) == "%") then
                if (k + 2 <= len(text)) then
                    hi = index(HEX, lower(text(k + 1:k + 1)))
                    lo = index(HEX, lower(text(k + 2:k + 2)))
                    if (hi > 0) then
                        if (lo > 0) then
                            decoded(n:n) = achar(16*(hi - 1) + lo - 1)
                            k = k + 2
                        end if
                    end if
                end if
            end if
            k = k + 1
        end do
        decoded = decoded(1:n)
    end function url_decode

    subroutine join_headers(headers, joined, ok)
        !! Check extra response headers and join them, each with a CRLF.
        character(len=*), intent(in) :: headers(:) !! the headers, `Name: value`; blank ones are skipped
        character(len=:), allocatable, intent(out) :: joined !! the header lines
        logical, intent(out) :: ok !! false if one has a line break or no `Name:`

        integer :: k
        integer :: colon

        joined = ""
        ok = .false.
        do k = 1, size(headers)
            if (len_trim(headers(k)) == 0) cycle
            if (scan(headers(k), CR//LF) > 0) return
            colon = index(headers(k), ":")
            if (colon <= 1) return
            if (.not. is_token(headers(k) (1:colon - 1))) return
            joined = joined//trim(headers(k))//CRLF
        end do
        ok = .true.
    end subroutine join_headers

    pure function is_token(text) result(ok)
        !! True if `text` is an HTTP token (a method or header name): one or
        !! more letters, digits or ``!#$%&'*+-.^_`|~``.
        character(len=*), intent(in) :: text !! the text
        logical :: ok !! true if it is a token

        character(len=*), parameter :: TCHAR = "!#$%&'*+-.^_`|~0123456789"// &
                                       "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ" !! allowed characters

        ok = len(text) > 0
        if (ok) ok = verify(text, TCHAR) == 0
    end function is_token

    pure function is_number(text, allowed) result(ok)
        !! True if `text` is not empty and has only `allowed` characters
        !! (list-directed `read` alone would accept `1,2` or `3 apples`).
        character(len=*), intent(in) :: text !! the text
        character(len=*), intent(in) :: allowed !! the characters a number may have
        logical :: ok !! true if it may be a number

        ok = len(text) > 0
        if (ok) ok = verify(text, allowed) == 0
    end function is_number

    function has_token(list, token) result(found)
        !! True if a comma-separated header value contains `token` (any case).
        character(len=*), intent(in) :: list !! the header value, e.g. `keep-alive, Upgrade`
        character(len=*), intent(in) :: token !! the token, in lower case
        logical :: found !! true if it is there

        integer :: start
        integer :: stop
        character(len=:), allocatable :: item

        found = .false.
        start = 1
        do while (start <= len(list))
            stop = index(list(start:), ",")
            if (stop == 0) then
                item = list(start:)
                start = len(list) + 1
            else
                item = list(start:start + stop - 2)
                start = start + stop
            end if
            if (lower(strip(item)) == token) then
                found = .true.
                return
            end if
        end do
    end function has_token

    pure function strip(text) result(stripped)
        !! `text` without leading and trailing spaces and tabs.
        character(len=*), intent(in) :: text !! the text
        character(len=:), allocatable :: stripped !! the text, stripped

        integer :: first
        integer :: last

        first = verify(text, " "//TAB)
        last = verify(text, " "//TAB, back=.true.)
        if (first == 0) then
            stripped = ""
        else
            stripped = text(first:last)
        end if
    end function strip

    pure function lower(text) result(lowered)
        !! `text` with ASCII letters in lower case.
        character(len=*), intent(in) :: text !! the text
        character(len=len(text)) :: lowered !! the text in lower case

        integer :: k

        lowered = text
        do k = 1, len(text)
            if (text(k:k) >= "A") then
                if (text(k:k) <= "Z") lowered(k:k) = achar(iachar(text(k:k)) + 32)
            end if
        end do
    end function lower

    pure function one_line(text) result(line)
        !! `text` with any line breaks replaced by spaces (for event fields).
        character(len=*), intent(in) :: text !! the text
        character(len=len(text)) :: line !! the text on one line

        integer :: k

        line = text
        do k = 1, len(line)
            if (line(k:k) == CR .or. line(k:k) == LF) line(k:k) = " "
        end do
    end function one_line

    pure function without_cr(text) result(cleaned)
        !! `text` with any carriage returns removed (for event data lines).
        character(len=*), intent(in) :: text !! the text
        character(len=:), allocatable :: cleaned !! the text without CR

        integer :: k

        cleaned = ""
        do k = 1, len(text)
            if (text(k:k) /= CR) cleaned = cleaned//text(k:k)
        end do
    end function without_cr

    pure function itoa(value) result(text)
        !! An integer as decimal text.
        integer, intent(in) :: value !! the integer
        character(len=:), allocatable :: text !! its digits

        character(len=16) :: buf

        write (buf, "(i0)") value
        text = trim(buf)
    end function itoa

    pure function reason(status) result(text)
        !! The standard reason phrase of a status code (`"Unknown"` for
        !! codes without one here; clients ignore the phrase).
        integer, intent(in) :: status !! the status code
        character(len=:), allocatable :: text !! e.g. `"Not Found"`

        select case (status)
        case (100); text = "Continue"
        case (200); text = "OK"
        case (201); text = "Created"
        case (202); text = "Accepted"
        case (204); text = "No Content"
        case (301); text = "Moved Permanently"
        case (302); text = "Found"
        case (303); text = "See Other"
        case (304); text = "Not Modified"
        case (307); text = "Temporary Redirect"
        case (308); text = "Permanent Redirect"
        case (400); text = "Bad Request"
        case (401); text = "Unauthorized"
        case (403); text = "Forbidden"
        case (404); text = "Not Found"
        case (405); text = "Method Not Allowed"
        case (406); text = "Not Acceptable"
        case (408); text = "Request Timeout"
        case (409); text = "Conflict"
        case (410); text = "Gone"
        case (411); text = "Length Required"
        case (413); text = "Content Too Large"
        case (414); text = "URI Too Long"
        case (415); text = "Unsupported Media Type"
        case (422); text = "Unprocessable Content"
        case (429); text = "Too Many Requests"
        case (431); text = "Request Header Fields Too Large"
        case (500); text = "Internal Server Error"
        case (501); text = "Not Implemented"
        case (503); text = "Service Unavailable"
        case (505); text = "HTTP Version Not Supported"
        case default; text = "Unknown"
        end select
    end function reason

    function http_date() result(text)
        !! The current time as an HTTP date in UTC, e.g.
        !! `Fri, 18 Dec 2026 08:55:00 GMT` (RFC 9110 `IMF-fixdate`).
        character(len=29) :: text !! the date

        character(len=3), parameter :: DAYS(0:6) = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"] !! week days
        character(len=3), parameter :: MONTHS(12) = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", &
                                                     "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"] !! months
        integer :: values(8)
        integer :: offset
        integer(int64) :: seconds
        integer(int64) :: day
        integer :: year
        integer :: month
        integer :: mday
        integer :: secs

        call date_and_time(values=values)
        offset = values(4) ! minutes east of UTC
        if (offset == -huge(offset)) offset = 0 ! not known: assume the clock is in UTC
        seconds = days_from_civil(values(1), values(2), values(3))*86400_int64 + &
                  values(5)*3600_int64 + values(6)*60_int64 + values(7) - offset*60_int64
        day = seconds / 86400_int64
        secs = int(seconds - day*86400_int64)
        call civil_from_days(day, year, month, mday)
        write (text, "(a3, ', ', i2.2, 1x, a3, 1x, i4.4, 1x, i2.2, ':', i2.2, ':', i2.2, ' GMT')") &
            DAYS(int(modulo(day + 4_int64, 7_int64))), mday, MONTHS(month), year, &
            secs / 3600, modulo(secs / 60, 60), modulo(secs, 60)
    end function http_date

    pure function days_from_civil(year, month, day) result(days)
        !! Days from 1970-01-01 to a date of the proleptic Gregorian
        !! calendar (H. Hinnant's algorithm), for years after 1970.
        integer, intent(in) :: year !! the year
        integer, intent(in) :: month !! the month, 1 to 12
        integer, intent(in) :: day !! the day of the month
        integer(int64) :: days !! days since 1970-01-01

        integer(int64) :: y
        integer(int64) :: era
        integer(int64) :: yoe
        integer(int64) :: doy
        integer(int64) :: doe

        y = year
        if (month <= 2) y = y - 1
        era = y / 400
        yoe = y - era*400
        if (month > 2) then
            doy = (153*(month - 3) + 2) / 5 + day - 1
        else
            doy = (153*(month + 9) + 2) / 5 + day - 1
        end if
        doe = yoe*365 + yoe / 4 - yoe / 100 + doy
        days = era*146097 + doe - 719468
    end function days_from_civil

    pure subroutine civil_from_days(days, year, month, day)
        !! The date of a day counted from 1970-01-01 (the inverse of
        !! `days_from_civil`), for days after 1970.
        integer(int64), intent(in) :: days !! days since 1970-01-01
        integer, intent(out) :: year !! the year
        integer, intent(out) :: month !! the month, 1 to 12
        integer, intent(out) :: day !! the day of the month

        integer(int64) :: z
        integer(int64) :: era
        integer(int64) :: doe
        integer(int64) :: yoe
        integer(int64) :: doy
        integer(int64) :: mp

        z = days + 719468
        era = z / 146097
        doe = z - era*146097
        yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
        doy = doe - (365*yoe + yoe / 4 - yoe / 100)
        mp = (5*doy + 2) / 153
        day = int(doy - (153*mp + 2) / 5 + 1)
        if (mp < 10) then
            month = int(mp + 3)
        else
            month = int(mp - 9)
        end if
        year = int(yoe + era*400)
        if (month <= 2) year = year + 1
    end subroutine civil_from_days

end module sf_http
