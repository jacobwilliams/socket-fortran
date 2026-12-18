module test_http
    !! Tests for the HTTP server (`socket_fortran_http`). Each test runs a
    !! server on 127.0.0.1 and talks to it with raw TCP clients from the
    !! same thread: the helpers alternate `serve` calls with client reads,
    !! so nothing waits on the other side.

    use testdrive, only: new_unittest, unittest_type, error_type, check, test_failed
    use socket_fortran
    use socket_fortran_http, only: http_server_type, http_request_type
    use test_util, only: error_text

    implicit none

    private

    public :: collect_http

    character(len=*), parameter :: CRLF = char(13)//char(10) !! HTTP line ending
    character(len=*), parameter :: LF = char(10) !! line feed
    real(dp), parameter :: TEST_TIMEOUT = 5.0_dp !! timeout for connecting
    real(dp), parameter :: POLL = 0.02_dp !! client read timeout in the helpers' loops
    integer, parameter :: ROUNDS = 250 !! rounds of the helpers' loops (about 5 s)

contains

    subroutine collect_http(testsuite)
        !! Register the HTTP server tests with test-drive.
        type(unittest_type), allocatable, intent(out) :: testsuite(:) !! the tests in this suite

        testsuite = [ &
                    new_unittest("get_request", test_get_request), &
                    new_unittest("typed_params", test_typed_params), &
                    new_unittest("keep_alive", test_keep_alive), &
                    new_unittest("pipelining", test_pipelining), &
                    new_unittest("body_in_pieces", test_body_in_pieces), &
                    new_unittest("expect_continue", test_expect_continue), &
                    new_unittest("head_and_204", test_head_and_204), &
                    new_unittest("bad_requests", test_bad_requests), &
                    new_unittest("late_reply", test_late_reply), &
                    new_unittest("reply_errors", test_reply_errors), &
                    new_unittest("large_reply", test_large_reply), &
                    new_unittest("events", test_events), &
                    new_unittest("slow_subscriber", test_slow_subscriber), &
                    new_unittest("max_connections", test_max_connections), &
                    new_unittest("serve_and_close", test_serve_and_close), &
                    new_unittest("server_errors", test_server_errors), &
                    new_unittest("targets_and_tokens", test_targets_and_tokens), &
                    new_unittest("many_connections", test_many_connections), &
                    new_unittest("reason_phrases", test_reason_phrases), &
                    new_unittest("body_cut_short", test_body_cut_short) &
                    ]
    end subroutine collect_http

    ! ------------------------------------------------------------------
    ! helpers
    ! ------------------------------------------------------------------

    subroutine start(error, http)
        !! Start a server on 127.0.0.1 and a port the OS chooses.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        type(http_server_type), intent(inout) :: http !! the server

        type(socket_error_type) :: err

        call http%listen("127.0.0.1", 0, err=err)
        call check(error, err%ok(), "listen: "//error_text(err))
    end subroutine start

    subroutine connect(error, http, client)
        !! Connect a client to the server. Its timeout is `POLL`, so the
        !! helpers' reads return quickly when nothing has arrived.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        type(http_server_type), intent(in) :: http !! the server
        type(socket_type), intent(out) :: client !! the connected client

        type(socket_error_type) :: err

        call create_connection(client, "127.0.0.1", http%port(), timeout=TEST_TIMEOUT, err=err)
        if (err%ok()) call client%settimeout(POLL, err)
        call check(error, err%ok(), "connect: "//error_text(err))
    end subroutine connect

    subroutine send_text(error, client, text)
        !! Send text from a client.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        type(socket_type), intent(inout) :: client !! the client
        character(len=*), intent(in) :: text !! what to send

        type(socket_error_type) :: err

        call client%sendall(text, err=err)
        call check(error, err%ok(), "client send: "//error_text(err))
    end subroutine send_text

    subroutine wait_request(error, http, req)
        !! Serve until a request is complete, and take it.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        type(http_server_type), intent(inout) :: http !! the server
        type(http_request_type), intent(out) :: req !! the request

        type(socket_error_type) :: err
        integer :: k

        do k = 1, ROUNDS
            call http%serve(POLL, err)
            if (.not. err%ok()) then
                call test_failed(error, "serve: "//error_text(err))
                return
            end if
            if (http%next_request(req)) return
        end do
        call test_failed(error, "no request arrived")
    end subroutine wait_request

    subroutine no_request(error, http)
        !! Serve for a moment and check that no request is complete.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        type(http_server_type), intent(inout) :: http !! the server

        type(http_request_type) :: req
        integer :: k

        do k = 1, 5
            call http%serve(POLL)
            if (http%next_request(req)) then
                call test_failed(error, "unexpected request: "//req%method//" "//req%target)
                return
            end if
        end do
    end subroutine no_request

    subroutine pump(http, client, data, closed)
        !! One round: let the server send, then read what the client has
        !! (waiting up to `POLL`).
        type(http_server_type), intent(inout) :: http !! the server
        type(socket_type), intent(inout) :: client !! the client
        character(len=:), allocatable, intent(inout) :: data !! received data; new data is appended
        logical, intent(inout) :: closed !! set to true when the server closed the connection

        character(len=:), allocatable :: piece
        type(socket_error_type) :: err

        call http%serve(0.0_dp, err) ! (an error here: the server was closed on purpose)
        if (closed) return
        call client%recv(piece, 65536, err=err)
        if (err%ok()) then
            if (len(piece) == 0) then
                closed = .true.
            else
                call append(data, piece)
            end if
        else if (.not. err%is_timeout()) then
            closed = .true. ! e.g. reset
        end if
    end subroutine pump

    subroutine append(data, piece)
        !! Append `piece` to `data` by copying into a new, larger buffer
        !! (`data = data//piece` may build a stack temporary with ifx: F26).
        character(len=:), allocatable, intent(inout) :: data !! the data so far
        character(len=*), intent(in) :: piece !! what to add

        character(len=:), allocatable :: joined

        allocate (character(len=len(data) + len(piece)) :: joined)
        joined(1:len(data)) = data
        joined(len(data) + 1:) = piece
        call move_alloc(joined, data)
    end subroutine append

    subroutine receive_text(error, http, client, marker, data)
        !! Read on a client until the data received contains `marker`.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        type(http_server_type), intent(inout) :: http !! the server
        type(socket_type), intent(inout) :: client !! the client
        character(len=*), intent(in) :: marker !! the text to wait for
        character(len=:), allocatable, intent(out) :: data !! everything received

        logical :: closed
        integer :: k

        data = ""
        closed = .false.
        do k = 1, ROUNDS
            if (index(data, marker) > 0) return
            if (closed) exit
            call pump(http, client, data, closed)
        end do
        call test_failed(error, "did not receive "//marker//"; got: "//data)
    end subroutine receive_text

    subroutine response(error, http, client, text, head_only)
        !! Read one complete response on a client: its header, then a body
        !! of `Content-Length` bytes, none (for 204, 304, or `head_only`), or
        !! up to the end of the connection.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        type(http_server_type), intent(inout) :: http !! the server
        type(socket_type), intent(inout) :: client !! the client
        character(len=:), allocatable, intent(out) :: text !! the response
        logical, intent(in), optional :: head_only !! the response has no body (a `HEAD` request)

        logical :: closed
        logical :: no_body
        integer :: k
        integer :: head_end
        integer :: length
        character(len=:), allocatable :: value

        text = ""
        closed = .false.
        no_body = .false.
        if (present(head_only)) no_body = head_only
        do k = 1, ROUNDS
            head_end = index(text, CRLF//CRLF)
            if (head_end > 0) then
                if (no_body) exit
                if (status_of(text) == 204) exit
                if (status_of(text) == 304) exit
                value = header_of(text, "Content-Length")
                if (len(value) > 0) then
                    read (value, *) length
                    if (len(text) >= head_end + 3 + length) exit
                else if (closed) then
                    exit
                end if
            end if
            if (closed) then
                call test_failed(error, "the connection closed before the response was complete: "//text)
                return
            end if
            call pump(http, client, text, closed)
        end do
        if (k > ROUNDS) call test_failed(error, "incomplete response: "//text)
    end subroutine response

    subroutine expect_closed(error, http, client)
        !! Check that the server closes a client's connection (any data
        !! still arriving is ignored).
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        type(http_server_type), intent(inout) :: http !! the server
        type(socket_type), intent(inout) :: client !! the client

        character(len=:), allocatable :: data
        logical :: closed
        integer :: k

        data = ""
        closed = .false.
        do k = 1, ROUNDS
            call pump(http, client, data, closed)
            if (closed) return
        end do
        call test_failed(error, "the server did not close the connection")
    end subroutine expect_closed

    function status_of(text) result(status)
        !! The status code of a response.
        character(len=*), intent(in) :: text !! the response
        integer :: status !! its status code (0 if malformed)

        integer :: ios

        status = 0
        if (len(text) < 12) return
        read (text(10:12), *, iostat=ios) status
    end function status_of

    function header_of(text, name) result(value)
        !! The value of a response header (`""` if there is none).
        character(len=*), intent(in) :: text !! the response
        character(len=*), intent(in) :: name !! the header name, exactly as sent
        character(len=:), allocatable :: value !! the value, without leading spaces

        integer :: start
        integer :: stop

        value = ""
        start = index(text(1:max(index(text, CRLF//CRLF), 1)), CRLF//name//":")
        if (start == 0) return
        start = start + len(CRLF//name//":")
        stop = index(text(start:), CRLF)
        value = adjustl(text(start:start + stop - 2))
        value = trim(value)
    end function header_of

    function body_of(text) result(body)
        !! The body of a response: everything after the header.
        character(len=*), intent(in) :: text !! the response
        character(len=:), allocatable :: body !! the body

        body = text(index(text, CRLF//CRLF) + 4:)
    end function body_of

    subroutine ask(error, http, client, request, req)
        !! Send a request from a client and take it at the server.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        type(http_server_type), intent(inout) :: http !! the server
        type(socket_type), intent(inout) :: client !! the client
        character(len=*), intent(in) :: request !! the raw request
        type(http_request_type), intent(out) :: req !! the request at the server

        call send_text(error, client, request)
        if (allocated(error)) return
        call wait_request(error, http, req)
    end subroutine ask

    ! ------------------------------------------------------------------
    ! tests
    ! ------------------------------------------------------------------

    subroutine test_get_request(error)
        !! A GET request: its parts, headers, decoded path and parameters,
        !! and the response's status line and headers.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(http_server_type) :: http
        type(socket_type) :: client
        type(http_request_type) :: req
        character(len=:), allocatable :: text

        call start(error, http)
        if (allocated(error)) return
        call connect(error, http, client)
        if (allocated(error)) return
        call ask(error, http, client, "GET /hello%20world?x=1&y=two+words&z=%26 HTTP/1.1"//CRLF// &
                 "Host: localhost"//CRLF//"X-Test:  spaced value "//CRLF//CRLF, req)
        if (allocated(error)) return
        call check(error, req%method, "GET")
        if (allocated(error)) return
        call check(error, req%target, "/hello%20world?x=1&y=two+words&z=%26")
        if (allocated(error)) return
        call check(error, req%path, "/hello world")
        if (allocated(error)) return
        call check(error, req%query, "x=1&y=two+words&z=%26")
        if (allocated(error)) return
        call check(error, req%version, "HTTP/1.1")
        if (allocated(error)) return
        call check(error, size(req%headers), 2)
        if (allocated(error)) return
        call check(error, req%headers(2)%name, "X-Test")
        if (allocated(error)) return
        call check(error, req%header("x-test"), "spaced value")
        if (allocated(error)) return
        call check(error, req%header("HOST"), "localhost")
        if (allocated(error)) return
        call check(error, req%header("Missing"), "")
        if (allocated(error)) return
        call check(error, req%peer%host(), "127.0.0.1")
        if (allocated(error)) return
        call check(error, req%param("x"), "1")
        if (allocated(error)) return
        call check(error, req%param("y"), "two words")
        if (allocated(error)) return
        call check(error, req%param("z"), "&")
        if (allocated(error)) return
        call check(error, req%param("missing", "default"), "default")
        if (allocated(error)) return
        call check(error, req%body, "")
        if (allocated(error)) return

        call http%reply(req, "hi")
        call response(error, http, client, text)
        if (allocated(error)) return
        call check(error, text(1:17), "HTTP/1.1 200 OK"//CRLF)
        if (allocated(error)) return
        call check(error, header_of(text, "Content-Length"), "2")
        if (allocated(error)) return
        call check(error, header_of(text, "Content-Type"), "text/plain; charset=utf-8")
        if (allocated(error)) return
        call check(error, len(header_of(text, "Date")), 29)
        if (allocated(error)) return
        call check(error, index(header_of(text, "Date"), " GMT") == 26, "Date: "//header_of(text, "Date"))
        if (allocated(error)) return
        call check(error, header_of(text, "Connection"), "")
        if (allocated(error)) return
        call check(error, body_of(text), "hi")
        call client%close()
        call http%close()
    end subroutine test_get_request

    subroutine test_typed_params(error)
        !! `get_param` for each type, from the query string and a form body;
        !! absent parameters and values that do not convert.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(http_server_type) :: http
        type(socket_type) :: client
        type(http_request_type) :: req
        type(socket_error_type) :: err
        character(len=:), allocatable :: text
        integer :: n
        real(dp) :: x
        logical :: flag
        logical :: found

        call start(error, http)
        if (allocated(error)) return
        call connect(error, http, client)
        if (allocated(error)) return
        call ask(error, http, client, "POST /p?n=42&x=-1.5e3&flag=on&bad=abc&empty=&name=J%C3%B6rg HTTP/1.1"//CRLF// &
                 "Content-Type: application/x-www-form-urlencoded"//CRLF//"Content-Length: 11"//CRLF//CRLF// &
                 "f=3&n=7&g=x", req)
        if (allocated(error)) return

        n = 0
        call req%get_param("n", n, found)
        call check(error, n == 42 .and. found, "n from the query string (not the body)")
        if (allocated(error)) return
        call req%get_param("f", n)
        call check(error, n, 3, "f from the form body")
        if (allocated(error)) return
        x = 0.0_dp
        call req%get_param("x", x)
        call check(error, x, -1500.0_dp)
        if (allocated(error)) return
        flag = .false.
        call req%get_param("flag", flag)
        call check(error, flag, "flag=on")
        if (allocated(error)) return
        text = "old"
        call req%get_param("name", text)
        call check(error, text, "J"//char(195)//char(182)//"rg")
        if (allocated(error)) return

        n = 5
        call req%get_param("absent", n, found)
        call check(error, n == 5 .and. .not. found, "an absent parameter leaves the value unchanged")
        if (allocated(error)) return
        call req%get_param("bad", n, err=err)
        call check(error, err%code == SF_EINVAL .and. n == 5, "bad=abc as an integer")
        if (allocated(error)) return
        call req%get_param("empty", x, err=err)
        call check(error, err%code, SF_EINVAL, "empty= as a number")
        if (allocated(error)) return
        call req%get_param("x", flag, err=err)
        call check(error, err%code, SF_EINVAL, "x as a logical")
        if (allocated(error)) return
        call req%get_param("x", n, err=err)
        call check(error, err%code, SF_EINVAL, "x=-1.5e3 as an integer")
        if (allocated(error)) return

        call http%reply(req, "ok")
        call response(error, http, client, text)
        call client%close()
        call http%close()
    end subroutine test_typed_params

    subroutine test_keep_alive(error)
        !! HTTP/1.1 connections stay open; `Connection: close` and HTTP/1.0
        !! close them after the reply.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(http_server_type) :: http
        type(socket_type) :: client
        type(http_request_type) :: req
        character(len=:), allocatable :: text

        call start(error, http)
        if (allocated(error)) return
        call connect(error, http, client)
        if (allocated(error)) return
        call ask(error, http, client, "GET /one HTTP/1.1"//CRLF//CRLF, req)
        if (allocated(error)) return
        call http%reply(req, "1")
        call response(error, http, client, text)
        if (allocated(error)) return
        call check(error, body_of(text), "1")
        if (allocated(error)) return
        call ask(error, http, client, "GET /two HTTP/1.1"//CRLF//CRLF, req)
        if (allocated(error)) return
        call check(error, req%path, "/two")
        if (allocated(error)) return
        call http%reply(req, "2")
        call response(error, http, client, text)
        if (allocated(error)) return
        call check(error, body_of(text), "2")
        if (allocated(error)) return
        call ask(error, http, client, "GET /three HTTP/1.1"//CRLF//"Connection: close"//CRLF//CRLF, req)
        if (allocated(error)) return
        call http%reply(req, "3")
        call response(error, http, client, text)
        if (allocated(error)) return
        call check(error, header_of(text, "Connection"), "close")
        if (allocated(error)) return
        call expect_closed(error, http, client)
        if (allocated(error)) return
        call client%close()

        call connect(error, http, client)
        if (allocated(error)) return
        call ask(error, http, client, "GET /old HTTP/1.0"//CRLF//CRLF, req)
        if (allocated(error)) return
        call check(error, req%version, "HTTP/1.0")
        if (allocated(error)) return
        call http%reply(req, "old")
        call response(error, http, client, text)
        if (allocated(error)) return
        call check(error, header_of(text, "Connection"), "close")
        if (allocated(error)) return
        call expect_closed(error, http, client)
        call client%close()
        call http%close()
    end subroutine test_keep_alive

    subroutine test_pipelining(error)
        !! Two requests sent at once are answered in order; the second is
        !! not read until the first is answered.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(http_server_type) :: http
        type(socket_type) :: client
        type(http_request_type) :: req
        character(len=:), allocatable :: text

        call start(error, http)
        if (allocated(error)) return
        call connect(error, http, client)
        if (allocated(error)) return
        call ask(error, http, client, "GET /first HTTP/1.1"//CRLF//CRLF//"GET /second HTTP/1.1"//CRLF//CRLF, req)
        if (allocated(error)) return
        call check(error, req%path, "/first")
        if (allocated(error)) return
        call no_request(error, http)
        if (allocated(error)) return
        call http%reply(req, "first-body")
        call wait_request(error, http, req)
        if (allocated(error)) return
        call check(error, req%path, "/second")
        if (allocated(error)) return
        call http%reply(req, "second-body")
        call receive_text(error, http, client, "second-body", text)
        if (allocated(error)) return
        call check(error, index(text, "first-body") > 0, "first response")
        if (allocated(error)) return
        call check(error, index(text, "first-body") < index(text, "second-body"), "responses in order")
        call client%close()
        call http%close()
    end subroutine test_pipelining

    subroutine test_body_in_pieces(error)
        !! A body that arrives in two pieces (with a NUL byte) is complete
        !! only when all of it has arrived.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(http_server_type) :: http
        type(socket_type) :: client
        type(http_request_type) :: req
        character(len=:), allocatable :: text
        character(len=10) :: body

        body = "ab"//achar(0)//"cdefghi"
        call start(error, http)
        if (allocated(error)) return
        call connect(error, http, client)
        if (allocated(error)) return
        call send_text(error, client, "POST /upload HTTP/1.1"//CRLF//"Content-Length: 10"//CRLF//CRLF//body(1:3))
        if (allocated(error)) return
        call no_request(error, http)
        if (allocated(error)) return
        call ask(error, http, client, body(4:), req)
        if (allocated(error)) return
        call check(error, req%method, "POST")
        if (allocated(error)) return
        call check(error, req%body == body, "the body")
        if (allocated(error)) return
        call http%reply(req, "ok")
        call response(error, http, client, text)
        call client%close()
        call http%close()
    end subroutine test_body_in_pieces

    subroutine test_expect_continue(error)
        !! `Expect: 100-continue` gets an interim response before the body
        !! is sent; the final reply has a non-default status.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(http_server_type) :: http
        type(socket_type) :: client
        type(http_request_type) :: req
        character(len=:), allocatable :: text

        call start(error, http)
        if (allocated(error)) return
        call connect(error, http, client)
        if (allocated(error)) return
        call send_text(error, client, "PUT /data HTTP/1.1"//CRLF//"Content-Length: 5"//CRLF// &
                       "Expect: 100-continue"//CRLF//CRLF)
        if (allocated(error)) return
        call receive_text(error, http, client, CRLF//CRLF, text)
        if (allocated(error)) return
        call check(error, text, "HTTP/1.1 100 Continue"//CRLF//CRLF)
        if (allocated(error)) return
        call ask(error, http, client, "hello", req)
        if (allocated(error)) return
        call check(error, req%body, "hello")
        if (allocated(error)) return
        call http%reply(req, "made", status=201)
        call response(error, http, client, text)
        if (allocated(error)) return
        call check(error, text(1:22), "HTTP/1.1 201 Created"//CRLF)
        call client%close()
        call http%close()
    end subroutine test_expect_continue

    subroutine test_head_and_204(error)
        !! A HEAD reply has the length but no body; a 204 reply has neither.
        !! A following request on the same connection shows no stray bytes.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(http_server_type) :: http
        type(socket_type) :: client
        type(http_request_type) :: req
        character(len=:), allocatable :: text

        call start(error, http)
        if (allocated(error)) return
        call connect(error, http, client)
        if (allocated(error)) return
        call ask(error, http, client, "HEAD /x HTTP/1.1"//CRLF//CRLF, req)
        if (allocated(error)) return
        call http%reply(req, "abcdef")
        call response(error, http, client, text, head_only=.true.)
        if (allocated(error)) return
        call check(error, header_of(text, "Content-Length"), "6")
        if (allocated(error)) return
        call check(error, body_of(text), "")
        if (allocated(error)) return

        call ask(error, http, client, "GET /y HTTP/1.1"//CRLF//CRLF, req)
        if (allocated(error)) return
        call http%reply(req, "ignored", status=204)
        call response(error, http, client, text)
        if (allocated(error)) return
        call check(error, status_of(text), 204)
        if (allocated(error)) return
        call check(error, header_of(text, "Content-Length"), "")
        if (allocated(error)) return
        call check(error, body_of(text), "")
        if (allocated(error)) return

        call ask(error, http, client, "GET /z HTTP/1.1"//CRLF//CRLF, req)
        if (allocated(error)) return
        call http%reply(req, "zz")
        call response(error, http, client, text)
        if (allocated(error)) return
        call check(error, text(1:17), "HTTP/1.1 200 OK"//CRLF)
        if (allocated(error)) return
        call check(error, body_of(text), "zz")
        call client%close()
        call http%close()
    end subroutine test_head_and_204

    subroutine bad_request(error, http, request, status)
        !! Send a request the server must refuse: it answers `status` with
        !! `Connection: close`, closes, and the program never sees it.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        type(http_server_type), intent(inout) :: http !! the server
        character(len=*), intent(in) :: request !! the raw request
        integer, intent(in) :: status !! the expected status

        type(socket_type) :: client
        character(len=:), allocatable :: text

        call connect(error, http, client)
        if (allocated(error)) return
        call send_text(error, client, request)
        if (allocated(error)) return
        call response(error, http, client, text)
        if (allocated(error)) return
        call check(error, status_of(text), status, "status for "//request)
        if (allocated(error)) return
        call check(error, header_of(text, "Connection"), "close")
        if (allocated(error)) return
        call expect_closed(error, http, client)
        if (allocated(error)) return
        call no_request(error, http)
        call client%close()
    end subroutine bad_request

    subroutine test_bad_requests(error)
        !! Malformed or unsupported requests get 400, 413, 414, 431, 501 or 505.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(http_server_type) :: http

        call start(error, http)
        if (allocated(error)) return
        call bad_request(error, http, "garbage"//CRLF//CRLF, 400)
        if (allocated(error)) return
        call bad_request(error, http, "GET / HTTP/2.0"//CRLF//CRLF, 505)
        if (allocated(error)) return
        call bad_request(error, http, "GET relative HTTP/1.1"//CRLF//CRLF, 400)
        if (allocated(error)) return
        call bad_request(error, http, "G(T / HTTP/1.1"//CRLF//CRLF, 400)
        if (allocated(error)) return
        call bad_request(error, http, "GET / FOO/1.1"//CRLF//CRLF, 400)
        if (allocated(error)) return
        call bad_request(error, http, "GET / HTTP/1.1"//CRLF//"Bad Name: x"//CRLF//CRLF, 400)
        if (allocated(error)) return
        call bad_request(error, http, "GET / HTTP/1.1"//CRLF//" folded"//CRLF//CRLF, 400)
        if (allocated(error)) return
        call bad_request(error, http, "GET / HTTP/1.1"//CRLF//"NoColon"//CRLF//CRLF, 400)
        if (allocated(error)) return
        call bad_request(error, http, "POST / HTTP/1.1"//CRLF//"Transfer-Encoding: chunked"//CRLF//CRLF, 501)
        if (allocated(error)) return
        call bad_request(error, http, "POST / HTTP/1.1"//CRLF//"Content-Length: 1x"//CRLF//CRLF, 400)
        if (allocated(error)) return
        http%max_body = 1000
        call bad_request(error, http, "POST / HTTP/1.1"//CRLF//"Content-Length: 1001"//CRLF//CRLF, 413)
        if (allocated(error)) return
        http%max_line = 100
        call bad_request(error, http, "GET /"//repeat("a", 200)//" HTTP/1.1"//CRLF//CRLF, 414)
        if (allocated(error)) return
        call bad_request(error, http, "GET / HTTP/1.1"//CRLF//"X: "//repeat("b", 200)//CRLF//CRLF, 431)
        if (allocated(error)) return
        http%max_headers = 3
        call bad_request(error, http, "GET / HTTP/1.1"//CRLF//"A: 1"//CRLF//"B: 2"//CRLF//"C: 3"//CRLF// &
                         "D: 4"//CRLF//CRLF, 431)
        call http%close()
    end subroutine test_bad_requests

    subroutine test_late_reply(error)
        !! Requests can be answered in any order and later; a reply to a
        !! client that has gone is dropped without an error.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(http_server_type) :: http
        type(socket_type) :: a
        type(socket_type) :: b
        type(socket_type) :: c
        type(http_request_type) :: ra
        type(http_request_type) :: rb
        type(http_request_type) :: rc
        type(socket_error_type) :: err
        character(len=:), allocatable :: text

        call start(error, http)
        if (allocated(error)) return
        call connect(error, http, a)
        if (allocated(error)) return
        call connect(error, http, b)
        if (allocated(error)) return
        call ask(error, http, a, "GET /a HTTP/1.1"//CRLF//CRLF, ra)
        if (allocated(error)) return
        call ask(error, http, b, "GET /b HTTP/1.1"//CRLF//CRLF, rb)
        if (allocated(error)) return
        call http%reply(rb, "b")
        call response(error, http, b, text)
        if (allocated(error)) return
        call check(error, body_of(text), "b")
        if (allocated(error)) return
        call no_request(error, http)
        if (allocated(error)) return
        call http%reply(ra, "a")
        call response(error, http, a, text)
        if (allocated(error)) return
        call check(error, body_of(text), "a")
        if (allocated(error)) return

        call connect(error, http, c)
        if (allocated(error)) return
        call ask(error, http, c, "GET /c HTTP/1.1"//CRLF//CRLF, rc)
        if (allocated(error)) return
        call c%close()
        call no_request(error, http)
        if (allocated(error)) return
        call http%reply(rc, "nobody is listening", err=err)
        call check(error, err%ok(), "reply to a departed client: "//error_text(err))
        if (allocated(error)) return
        call no_request(error, http)
        call a%close()
        call b%close()
        call http%close()
    end subroutine test_late_reply

    subroutine test_reply_errors(error)
        !! Errors in using `reply`: a second reply, a request not from
        !! `next_request`, a bad status or header. Extra headers are sent.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(http_server_type) :: http
        type(socket_type) :: client
        type(http_request_type) :: req
        type(http_request_type) :: made_up
        type(socket_error_type) :: err
        character(len=:), allocatable :: text

        call start(error, http)
        if (allocated(error)) return
        call connect(error, http, client)
        if (allocated(error)) return
        call ask(error, http, client, "GET / HTTP/1.1"//CRLF//CRLF, req)
        if (allocated(error)) return
        call http%reply(made_up, "x", err=err)
        call check(error, err%code, SF_EINVAL, "a request not from next_request")
        if (allocated(error)) return
        call http%reply(req, "x", status=99, err=err)
        call check(error, err%code, SF_EINVAL, "status 99")
        if (allocated(error)) return
        call http%reply(req, "x", headers=[character(len=20) :: "X-Bad: 1"//CRLF//"Y: 2"], err=err)
        call check(error, err%code, SF_EINVAL, "a header with a line break")
        if (allocated(error)) return
        call http%reply(req, "x", headers=[character(len=20) :: "no colon"], err=err)
        call check(error, err%code, SF_EINVAL, "a header without a colon")
        if (allocated(error)) return
        call http%reply(req, "fine", headers=[character(len=20) :: "X-Extra: 1", "", "Cache-Control: none"], err=err)
        call check(error, err%ok(), "reply after the refused ones: "//error_text(err))
        if (allocated(error)) return
        call http%reply(req, "again", err=err)
        call check(error, err%code, SF_EINVAL, "a second reply")
        if (allocated(error)) return
        call response(error, http, client, text)
        if (allocated(error)) return
        call check(error, header_of(text, "X-Extra"), "1")
        if (allocated(error)) return
        call check(error, header_of(text, "Cache-Control"), "none")
        if (allocated(error)) return
        call check(error, body_of(text), "fine")
        call client%close()
        call http%close()
    end subroutine test_reply_errors

    subroutine test_large_reply(error)
        !! A reply much larger than the socket buffers arrives whole; the
        !! server sends it over several `serve` calls.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(http_server_type) :: http
        type(socket_type) :: client
        type(http_request_type) :: req
        character(len=:), allocatable :: text
        character(len=:), allocatable :: big
        character(len=:), allocatable :: body
        integer :: k

        allocate (character(len=3000000) :: big) ! filled, not built with `repeat` (plan.md F26)
        do k = 1, len(big), 10
            big(k:k + 9) = "0123456789"
        end do
        call start(error, http)
        if (allocated(error)) return
        call connect(error, http, client)
        if (allocated(error)) return
        call ask(error, http, client, "GET /big HTTP/1.1"//CRLF//CRLF, req)
        if (allocated(error)) return
        call http%reply(req, big, content_type="application/octet-stream")
        call response(error, http, client, text)
        if (allocated(error)) return
        body = body_of(text)
        call check(error, len(body), len(big))
        if (allocated(error)) return
        call check(error, body == big, "the body arrived intact")
        call client%close()
        call http%close()
    end subroutine test_large_reply

    subroutine test_events(error)
        !! Event streams: the response header and `retry`, events to all,
        !! by path and to one stream, multi-line data, and a stream whose
        !! client leaves.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(http_server_type) :: http
        type(socket_type) :: s1
        type(socket_type) :: s2
        type(socket_type) :: s3
        type(http_request_type) :: r1
        type(http_request_type) :: r2
        type(http_request_type) :: r3
        character(len=:), allocatable :: text
        character(len=*), parameter :: TICK = "event: tick"//LF//"id: 7"//LF//"data: a"//LF//"data: b"//LF//LF !! expected
        integer :: k

        call start(error, http)
        if (allocated(error)) return
        call connect(error, http, s1)
        if (allocated(error)) return
        call connect(error, http, s2)
        if (allocated(error)) return
        call connect(error, http, s3)
        if (allocated(error)) return
        call ask(error, http, s1, "GET /events HTTP/1.1"//CRLF//CRLF, r1)
        if (allocated(error)) return
        call http%start_events(r1, retry=500)
        call ask(error, http, s2, "GET /events HTTP/1.1"//CRLF//CRLF, r2)
        if (allocated(error)) return
        call http%start_events(r2)
        call ask(error, http, s3, "GET /other HTTP/1.1"//CRLF//CRLF, r3)
        if (allocated(error)) return
        call http%start_events(r3)
        call receive_text(error, http, s1, "retry: 500"//LF//LF, text)
        if (allocated(error)) return
        call check(error, header_of(text, "Content-Type"), "text/event-stream")
        if (allocated(error)) return
        call receive_text(error, http, s2, CRLF//CRLF, text)
        if (allocated(error)) return
        call receive_text(error, http, s3, CRLF//CRLF, text)
        if (allocated(error)) return
        call check(error, http%subscribers(), 3)
        if (allocated(error)) return
        call check(error, http%subscribers("/events"), 2)
        if (allocated(error)) return

        call http%send_event("a"//LF//"b", event="tick", id="7")
        call receive_text(error, http, s1, "data: b"//LF//LF, text)
        if (allocated(error)) return
        call check(error, text, TICK)
        if (allocated(error)) return
        call receive_text(error, http, s2, "data: b"//LF//LF, text)
        if (allocated(error)) return
        call check(error, text, TICK)
        if (allocated(error)) return
        call receive_text(error, http, s3, "data: b"//LF//LF, text)
        if (allocated(error)) return

        call http%send_event("only-other", path="/other")
        call http%send_event("only-first", to=r1)
        call http%send_event("all")
        call receive_text(error, http, s1, "data: all"//LF//LF, text)
        if (allocated(error)) return
        call check(error, text, "data: only-first"//LF//LF//"data: all"//LF//LF)
        if (allocated(error)) return
        call receive_text(error, http, s2, "data: all"//LF//LF, text)
        if (allocated(error)) return
        call check(error, text, "data: all"//LF//LF)
        if (allocated(error)) return
        call receive_text(error, http, s3, "data: all"//LF//LF, text)
        if (allocated(error)) return
        call check(error, text, "data: only-other"//LF//LF//"data: all"//LF//LF)
        if (allocated(error)) return

        call s1%close()
        do k = 1, ROUNDS
            call http%serve(POLL)
            if (http%subscribers() == 2) exit
        end do
        call check(error, http%subscribers(), 2, "after a client left")
        call s2%close()
        call s3%close()
        call http%close()
    end subroutine test_events

    subroutine test_slow_subscriber(error)
        !! An event stream whose client does not read is closed once more
        !! than `max_backlog` bytes wait for it.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(http_server_type) :: http
        type(socket_type) :: client
        type(http_request_type) :: req
        integer :: k

        call start(error, http)
        if (allocated(error)) return
        http%max_backlog = 10000
        call connect(error, http, client)
        if (allocated(error)) return
        call ask(error, http, client, "GET /events HTTP/1.1"//CRLF//CRLF, req)
        if (allocated(error)) return
        call http%start_events(req)
        do k = 1, 100000
            call http%send_event(repeat("x", 1000))
            if (http%subscribers() == 0) exit
        end do
        call check(error, http%subscribers(), 0, "the stream was not closed")
        call client%close()
        call http%close()
    end subroutine test_slow_subscriber

    subroutine test_max_connections(error)
        !! Connections beyond `max_connections` are closed at once; the
        !! others are served.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(http_server_type) :: http
        type(socket_type) :: c1
        type(socket_type) :: c2
        type(socket_type) :: c3
        type(http_request_type) :: req
        character(len=:), allocatable :: text

        call start(error, http)
        if (allocated(error)) return
        http%max_connections = 2
        call connect(error, http, c1)
        if (allocated(error)) return
        call connect(error, http, c2)
        if (allocated(error)) return
        call connect(error, http, c3)
        if (allocated(error)) return
        call expect_closed(error, http, c3)
        if (allocated(error)) return
        call ask(error, http, c2, "GET / HTTP/1.1"//CRLF//CRLF, req)
        if (allocated(error)) return
        call http%reply(req, "still served")
        call response(error, http, c2, text)
        if (allocated(error)) return
        call check(error, body_of(text), "still served")
        call c1%close()
        call c2%close()
        call c3%close()
        call http%close()
    end subroutine test_max_connections

    subroutine test_serve_and_close(error)
        !! `serve` waits for its timeout when idle and returns early for a
        !! request; after `close` it is an error, and the server can listen
        !! again.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(http_server_type) :: http
        type(socket_type) :: client
        type(http_request_type) :: req
        type(socket_error_type) :: err
        integer(int64) :: t0
        integer(int64) :: t1
        integer(int64) :: rate
        real(dp) :: elapsed

        call start(error, http)
        if (allocated(error)) return
        call system_clock(t0, rate)
        call http%serve(0.2_dp)
        call system_clock(t1)
        elapsed = real(t1 - t0, dp) / real(rate, dp)
        call check(error, elapsed > 0.15_dp .and. elapsed < 2.0_dp, "idle serve(0.2) took too long or too short")
        if (allocated(error)) return

        call connect(error, http, client)
        if (allocated(error)) return
        call send_text(error, client, "GET / HTTP/1.1"//CRLF//CRLF)
        if (allocated(error)) return
        call system_clock(t0)
        call http%serve(10.0_dp)
        call system_clock(t1)
        elapsed = real(t1 - t0, dp) / real(rate, dp)
        call check(error, elapsed < 5.0_dp, "serve did not return when a request arrived")
        if (allocated(error)) return
        call check(error, http%next_request(req), "the request is waiting")
        if (allocated(error)) return

        call http%close()
        call check(error, http%port(), 0)
        if (allocated(error)) return
        call http%serve(0.0_dp, err)
        call check(error, err%code, SF_ECLOSED, "serve after close")
        if (allocated(error)) return
        call http%reply(req, "too late", err=err)
        call check(error, err%ok(), "reply after close: "//error_text(err))
        if (allocated(error)) return
        call expect_closed(error, http, client)
        if (allocated(error)) return
        call client%close()

        call http%listen("127.0.0.1", 0, err=err)
        call check(error, err%ok(), "listen again: "//error_text(err))
        if (allocated(error)) return
        call check(error, http%port() > 0, "a port after listening again")
        call http%close()
    end subroutine test_serve_and_close

    subroutine test_server_errors(error)
        !! `listen` refuses a server that listens already and a port in use;
        !! `start_events` refuses a negative `retry`; a `HEAD` request for
        !! an event stream gets the header only, and the connection closes.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(http_server_type) :: http
        type(http_server_type) :: other
        type(socket_type) :: client
        type(http_request_type) :: req
        type(socket_error_type) :: err
        character(len=:), allocatable :: text

        call check(error, http%subscribers(), 0, "subscribers before listen")
        if (allocated(error)) return
        call start(error, http)
        if (allocated(error)) return
        call http%listen("127.0.0.1", 0, err=err)
        call check(error, err%code, SF_EINVAL, "listen twice: "//error_text(err))
        if (allocated(error)) return
        call other%listen("127.0.0.1", http%port(), err=err)
        call check(error, .not. err%ok(), "listen on a port in use should fail")
        if (allocated(error)) return
        call check(error, other%port(), 0, "the failed server is not listening")
        if (allocated(error)) return

        call connect(error, http, client)
        if (allocated(error)) return
        call ask(error, http, client, "GET /events HTTP/1.1"//CRLF//CRLF, req)
        if (allocated(error)) return
        call http%start_events(req, retry=-1, err=err)
        call check(error, err%code, SF_EINVAL, "start_events(retry=-1): "//error_text(err))
        if (allocated(error)) return
        call http%reply(req, "no stream")
        call response(error, http, client, text)
        if (allocated(error)) return
        call check(error, body_of(text), "no stream")
        if (allocated(error)) return

        call ask(error, http, client, "HEAD /events HTTP/1.1"//CRLF//CRLF, req)
        if (allocated(error)) return
        call http%start_events(req)
        call response(error, http, client, text, head_only=.true.)
        if (allocated(error)) return
        call check(error, header_of(text, "Content-Type"), "text/event-stream")
        if (allocated(error)) return
        call check(error, http%subscribers(), 0, "a HEAD request does not subscribe")
        if (allocated(error)) return
        call expect_closed(error, http, client)
        call client%close()
        call http%close()
    end subroutine test_server_errors

    subroutine test_targets_and_tokens(error)
        !! Absolute-form targets and `*`, a query parameter without a value,
        !! a logical parameter set to `off`, and a `Connection` header that
        !! lists several tokens.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(http_server_type) :: http
        type(socket_type) :: client
        type(http_request_type) :: req
        character(len=:), allocatable :: text
        logical :: flag
        logical :: found

        call start(error, http)
        if (allocated(error)) return
        call connect(error, http, client)
        if (allocated(error)) return

        call ask(error, http, client, "GET http://example.com/a%20b?x=1 HTTP/1.1"//CRLF//CRLF, req)
        if (allocated(error)) return
        call check(error, req%path, "/a b")
        if (allocated(error)) return
        call check(error, req%query, "x=1")
        if (allocated(error)) return
        call http%reply(req, "")
        call response(error, http, client, text)
        if (allocated(error)) return

        call ask(error, http, client, "GET http://example.com HTTP/1.1"//CRLF//CRLF, req)
        if (allocated(error)) return
        call check(error, req%path, "/")
        if (allocated(error)) return
        call http%reply(req, "")
        call response(error, http, client, text)
        if (allocated(error)) return

        call ask(error, http, client, "OPTIONS * HTTP/1.1"//CRLF//CRLF, req)
        if (allocated(error)) return
        call check(error, req%path, "*")
        if (allocated(error)) return
        call http%reply(req, "", status=204, headers=["Allow: GET, OPTIONS"])
        call response(error, http, client, text)
        if (allocated(error)) return

        call ask(error, http, client, "GET /p?verbose&flag=off HTTP/1.1"//CRLF//"Connection: ,close"//CRLF//CRLF, req)
        if (allocated(error)) return
        call check(error, req%param("verbose", "absent"), "", "a parameter without a value")
        if (allocated(error)) return
        flag = .true.
        call req%get_param("flag", flag, found)
        call check(error, found, "flag was found")
        if (allocated(error)) return
        call check(error, .not. flag, "flag=off is false")
        if (allocated(error)) return
        call http%reply(req, "bye")
        call response(error, http, client, text)
        if (allocated(error)) return
        call check(error, header_of(text, "Connection"), "close")
        if (allocated(error)) return
        call expect_closed(error, http, client)
        call client%close()
        call http%close()
    end subroutine test_targets_and_tokens

    subroutine test_many_connections(error)
        !! More open connections than the server's first table holds (8):
        !! the table grows, and every client gets its own answer.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        integer, parameter :: N = 12
        type(http_server_type) :: http
        type(socket_type) :: clients(N)
        type(http_request_type) :: req
        character(len=:), allocatable :: text
        character(len=8) :: name
        integer :: i

        call start(error, http)
        if (allocated(error)) return
        do i = 1, N
            call connect(error, http, clients(i))
            if (allocated(error)) return
        end do
        do i = 1, N
            write (name, "(a, i0)") "/c", i
            call ask(error, http, clients(i), "GET "//trim(name)//" HTTP/1.1"//CRLF//CRLF, req)
            if (allocated(error)) return
            call http%reply(req, req%path)
        end do
        do i = 1, N
            write (name, "(a, i0)") "/c", i
            call response(error, http, clients(i), text)
            if (allocated(error)) return
            call check(error, body_of(text), trim(name))
            if (allocated(error)) return
            call clients(i)%close()
        end do
        call http%close()
    end subroutine test_many_connections

    subroutine test_reason_phrases(error)
        !! Each status code goes out with its standard reason phrase.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        integer, parameter :: CODES(*) = [201, 202, 301, 302, 303, 304, 307, 308, 401, 403, 404, 405, 406, &
                                          408, 409, 410, 411, 415, 422, 429, 500, 503, 599]
        character(len=*), parameter :: PHRASES(*) = [character(len=22) :: "Created", "Accepted", &
                                                                        "Moved Permanently", "Found", "See Other", "Not Modified", &
                                                                       "Temporary Redirect", "Permanent Redirect", "Unauthorized", &
                                                                                   "Forbidden", "Not Found", "Method Not Allowed", &
                                                                          "Not Acceptable", "Request Timeout", "Conflict", "Gone", &
                                                                                      "Length Required", "Unsupported Media Type", &
                                                                                     "Unprocessable Content", "Too Many Requests", &
                                                                          "Internal Server Error", "Service Unavailable", "Unknown"]
        type(http_server_type) :: http
        type(socket_type) :: client
        type(http_request_type) :: req
        character(len=:), allocatable :: text
        character(len=3) :: number
        integer :: i

        call start(error, http)
        if (allocated(error)) return
        call connect(error, http, client)
        if (allocated(error)) return
        do i = 1, size(CODES)
            call ask(error, http, client, "GET / HTTP/1.1"//CRLF//CRLF, req)
            if (allocated(error)) return
            call http%reply(req, "r", status=CODES(i))
            call response(error, http, client, text)
            if (allocated(error)) return
            write (number, "(i3)") CODES(i)
            call check(error, text(1:index(text, CRLF) - 1), "HTTP/1.1 "//number//" "//trim(PHRASES(i)))
            if (allocated(error)) return
        end do
        call client%close()
        call http%close()
    end subroutine test_reason_phrases

    subroutine test_body_cut_short(error)
        !! A client that leaves before sending its whole body is dropped
        !! without a request; the server goes on serving others.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(http_server_type) :: http
        type(socket_type) :: client
        type(http_request_type) :: req
        character(len=:), allocatable :: text

        call start(error, http)
        if (allocated(error)) return
        call connect(error, http, client)
        if (allocated(error)) return
        call send_text(error, client, "POST /upload HTTP/1.1"//CRLF//"Content-Length: 10"//CRLF//CRLF//"abc")
        if (allocated(error)) return
        call no_request(error, http)
        if (allocated(error)) return
        call client%close()
        call no_request(error, http)
        if (allocated(error)) return

        call connect(error, http, client)
        if (allocated(error)) return
        call ask(error, http, client, "GET /next HTTP/1.1"//CRLF//CRLF, req)
        if (allocated(error)) return
        call http%reply(req, "still here")
        call response(error, http, client, text)
        if (allocated(error)) return
        call check(error, body_of(text), "still here")
        call client%close()
        call http%close()
    end subroutine test_body_cut_short

end module test_http
