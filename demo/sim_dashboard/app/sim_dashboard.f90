program sim_dashboard
    !! A running simulation that serves a live dashboard to a web browser,
    !! with its plots drawn in Fortran by fplotlib.
    !!
    !! Usage: `sim_dashboard [port [frame_seconds [max_frames]]]`
    !!
    !! * `port`: port to listen on (default 8080; 0 lets the OS choose)
    !! * `frame_seconds`: time between frames (default 0.1), only so that the
    !!   run is slow enough to watch; see below
    !! * `max_frames`: stop after this many frames (default 300, a run of
    !!   about 35 s; 0 runs until the program is interrupted)
    !!
    !! Prints `listening on <address>`; then open `http://127.0.0.1:<port>/`
    !! in a browser on the same machine. The server listens on 127.0.0.1
    !! only, so other machines cannot connect.
    !!
    !! The model is the Gray-Scott reaction-diffusion system on a periodic
    !! `M` x `M` grid: two chemicals `u` and `v` react (`u + 2v -> 3v`) and
    !! diffuse, `u` is fed in and `v` is removed. With these rates, three
    !! small seeds of `v` grow into spots that divide again and again until
    !! they fill the grid ("mitosis"). After every
    !! frame of `STEPS_PER_FRAME` steps the program serves the browsers, and
    !! it never waits for one:
    !!
    !! * `GET /`: the dashboard page (HTML and JavaScript, embedded below)
    !! * `GET /plot.svg`: the current state, drawn by fplotlib as an SVG
    !!   image: the concentration of `v`, and how much of the grid the
    !!   spots cover, frame by frame. It is drawn when first asked for in
    !!   a frame, so the drawing costs nothing while no browser is watching.
    !! * `GET /status`: the current state as JSON, e.g. for scripts
    !! * `GET /events`: a Server-Sent Events stream with one small JSON update
    !!   per frame. The page reads it with `EventSource`, and on each update
    !!   loads the new plot, skipping frames that came while it was loading.
    !!
    !! The listener and every connection are non-blocking and registered with
    !! a `selector_type`. Requests are read through a `socket_stream_type`
    !! with a timeout of 0, so a request that arrives in pieces stays in the
    !! stream's buffer until it is complete. Replies go into a queue for each
    !! connection, which is sent as the socket takes it (the plot is about
    !! 100 kB, more than a socket takes at once). A real simulation would
    !! call `serve(0.0_dp)` between steps: one round of the server that
    !! returns at once.

    use, intrinsic :: iso_fortran_env, only: output_unit, error_unit, int64
    use socket_fortran
    use fplotlib, only: figure, subplot, suptitle, imshow, colorbar, axis, title, plot, &
                        xlim, ylim, xlabel, ylabel, grid, style_use, render_svg, &
                        close_figures => close

    implicit none

    character(len=*), parameter :: CRLF = char(13)//char(10) !! HTTP line ending
    character(len=*), parameter :: LF = char(10) !! line feed
    integer, parameter :: M = 128 !! grid points on each side
    integer, parameter :: STEPS_PER_FRAME = 50 !! time steps between updates
    real(dp), parameter :: DU = 0.21_dp !! diffusion rate of `u`
    real(dp), parameter :: DV = 0.105_dp !! diffusion rate of `v`
    real(dp), parameter :: FEED = 0.0367_dp !! rate at which `u` is fed in
    real(dp), parameter :: KILL = 0.0649_dp !! rate at which `v` is removed
    real(dp), parameter :: SPOT = 0.2_dp !! a point is part of a spot where `v` exceeds this
    real(dp), parameter :: LINGER = 2.0_dp !! seconds to keep serving after the last frame
    integer, parameter :: LISTENER = 0 !! selector data value of the listening socket
    integer, parameter :: FREE = 0 !! client state: unused slot
    integer, parameter :: READING = 1 !! client state: reading the request headers
    integer, parameter :: STREAMING = 2 !! client state: receiving the event stream
    integer, parameter :: CLOSING = 3 !! client state: sending its reply, then closed
    integer, parameter :: MAX_LINE = 8192 !! longest request line or header accepted
    integer, parameter :: MAX_BACKLOG = 1048576 !! a streaming browser this far behind is dropped

    type :: client_type
        !! One browser connection.
        type(socket_stream_type) :: stream !! the connection (read through the stream)
        integer :: state = FREE !! `FREE`, `READING`, `STREAMING` or `CLOSING`
        character(len=:), allocatable :: request_line !! e.g. `GET /status HTTP/1.1`
        character(len=:), allocatable :: outbuf !! reply text the socket has not taken yet
    end type client_type

    type(socket_type) :: server
    type(selector_type) :: sel
    type(client_type), allocatable :: clients(:)
    real(dp) :: u(M, M) !! concentration of `u`
    real(dp) :: v(M, M) !! concentration of `v`
    real(dp), allocatable :: history_steps(:) !! step of each frame so far
    real(dp), allocatable :: history_coverage(:) !! coverage of each frame so far
    character(len=:), allocatable :: svg !! the plot, drawn for frame `svg_frame`
    real(dp) :: coverage !! percentage of the grid covered by spots
    real(dp) :: frame_seconds
    integer :: step !! time steps taken
    integer :: frame
    integer :: svg_frame
    integer :: max_frames
    integer :: port
    integer :: i
    logical :: done

    call get_arguments(port, frame_seconds, max_frames)
    call start_server(port)
    allocate (clients(8))
    call style_use("dark_background")

    call seed()
    step = 0
    frame = 0
    svg_frame = -1
    coverage = 0.0_dp
    done = .false.
    allocate (history_steps(0), history_coverage(0))

    do
        do i = 1, STEPS_PER_FRAME
            call advance()
        end do
        frame = frame + 1
        coverage = 100.0_dp * count(v > SPOT) / real(M * M, dp)
        history_steps = [history_steps, real(step, dp)]
        history_coverage = [history_coverage, coverage]
        if (max_frames > 0) then
            if (frame >= max_frames) done = .true.
        end if
        call publish()
        if (done) exit
        call serve(frame_seconds)
    end do

    ! give open pages time to fetch the final plot
    call serve(LINGER)
    do i = 1, size(clients)
        if (clients(i)%state /= FREE) call drop(i)
    end do
    call sel%close()
    call server%close()
    write (output_unit, "(a, i0, a)") "finished after ", step, " steps, coverage "//fixed(coverage)//"%"

contains

    subroutine seed()
        !! The starting state: no `v` except in a few small squares, placed
        !! by a fixed pseudo-random sequence so that every run is the same.
        integer, parameter :: SEEDS = 3 !! number of squares
        integer, parameter :: HALF = 4 !! half the side of a square
        integer :: state
        integer :: k
        integer :: ci
        integer :: cj

        u = 1.0_dp
        v = 0.0_dp
        state = 12345
        do k = 1, SEEDS
            ci = next_point(state)
            cj = next_point(state)
            u(ci - HALF:ci + HALF, cj - HALF:cj + HALF) = 0.5_dp
            v(ci - HALF:ci + HALF, cj - HALF:cj + HALF) = 0.25_dp
        end do
    end subroutine seed

    function next_point(state) result(point)
        !! The next grid index from a linear congruential generator, at least
        !! `HALF + 1` from each edge.
        integer, intent(inout) :: state !! the generator's state
        integer :: point !! the index, in 10 to `M - 9`

        state = modulo(1103 * state + 12345, 65536)
        point = 10 + modulo(state, M - 18)
    end function next_point

    subroutine advance()
        !! One explicit Euler step of `u_t = DU lap(u) - u v^2 + FEED (1 - u)`
        !! and `v_t = DV lap(v) + u v^2 - (FEED + KILL) v`, with time step 1
        !! and grid spacing 1.
        real(dp) :: reaction(M, M)

        reaction = u * v * v
        u = u + DU * laplacian(u) - reaction + FEED * (1.0_dp - u)
        v = v + DV * laplacian(v) + reaction - (FEED + KILL) * v
        step = step + 1
    end subroutine advance

    pure function laplacian(f) result(lap)
        !! The five-point Laplacian of `f`, with periodic edges.
        real(dp), intent(in) :: f(:, :) !! the field
        real(dp) :: lap(size(f, 1), size(f, 2)) !! its Laplacian

        lap = cshift(f, 1, 1) + cshift(f, -1, 1) + cshift(f, 1, 2) + cshift(f, -1, 2) - 4.0_dp * f
    end function laplacian

    subroutine draw()
        !! Draw the current state with fplotlib into `svg`, unless it is
        !! already drawn for this frame.
        real(dp) :: last

        if (svg_frame == frame) return
        call figure(figsize=[11.0_dp, 4.6_dp])
        call suptitle("Gray-Scott reaction-diffusion, step "//itoa(step), fontsize=15.0_dp)
        call subplot(1, 2, 1)
        call imshow(v, cmap="magma", vmin=0.0_dp, vmax=0.4_dp, interpolation="bilinear")
        call axis("off")
        call colorbar()
        call title("concentration of v")
        call subplot(1, 2, 2)
        call plot(history_steps / 1000.0_dp, history_coverage, color="#f2c14e", lw=2.5_dp)
        last = real(max(max_frames, frame) * STEPS_PER_FRAME, dp) / 1000.0_dp
        call xlim(0.0_dp, last)
        call ylim(0.0_dp, max(10.0_dp, 10.0_dp * ceiling(maxval(history_coverage) / 10.0_dp)))
        call grid(.true.)
        call xlabel("step (thousands)")
        call ylabel("grid covered by spots (%)")
        call title("growth")
        svg = render_svg(bbox_inches="tight")
        call close_figures(all=.true.)
        svg_frame = frame
    end subroutine draw

    ! ------------------------------------------------------------------
    ! the server
    ! ------------------------------------------------------------------

    subroutine start_server(listen_port)
        !! Listen on 127.0.0.1 and register the listener with the selector.
        integer, intent(in) :: listen_port !! port, 0 for any

        type(sockaddr_type) :: addr

        call create_server(server, "127.0.0.1", listen_port)
        call server%setblocking(.false.)
        call sel%register(server, EVENT_READ, LISTENER)
        call server%getsockname(addr)
        write (output_unit, "(a)") "listening on "//addr%to_string()
        write (output_unit, "(a, i0, a)") "open http://127.0.0.1:", addr%port(), "/ in a browser"
        flush (output_unit)
    end subroutine start_server

    subroutine serve(seconds)
        !! Answer browsers for `seconds` (0: handle what is waiting and
        !! return at once).
        real(dp), intent(in) :: seconds !! how long to serve

        type(selector_key_type), allocatable :: ready(:)
        integer(int64) :: start
        integer(int64) :: now
        integer(int64) :: rate
        real(dp) :: left
        integer :: k
        integer :: slot

        call system_clock(start, rate)
        do
            call system_clock(now)
            left = seconds - real(now - start, dp) / real(rate, dp)
            call sel%select(ready, timeout=max(left, 0.0_dp))
            do k = 1, size(ready)
                slot = ready(k)%data
                if (slot == LISTENER) then
                    call accept_clients()
                    cycle
                end if
                ! (a client may have been dropped earlier in this round)
                if (clients(slot)%state == FREE) cycle
                if (iand(ready(k)%ready, EVENT_WRITE) /= 0) call flush_client(slot)
                if (clients(slot)%state == FREE) cycle
                if (iand(ready(k)%ready, EVENT_READ) /= 0) call read_client(slot)
            end do
            if (left <= 0.0_dp) exit
        end do
    end subroutine serve

    subroutine accept_clients()
        !! Accept every waiting connection (the listener is non-blocking).
        type(socket_type) :: conn
        type(socket_error_type) :: err
        integer :: slot

        do
            call server%accept(conn, err=err)
            if (err%is_would_block()) return
            if (.not. err%ok()) return ! e.g. the browser gave up before it was accepted
            slot = free_slot()
            call socket_stream(clients(slot)%stream, conn)
            call clients(slot)%stream%sock%settimeout(0.0_dp)
            clients(slot)%state = READING
            if (allocated(clients(slot)%request_line)) deallocate (clients(slot)%request_line)
            clients(slot)%outbuf = ""
            call sel%register(clients(slot)%stream%sock, EVENT_READ, slot)
        end do
    end subroutine accept_clients

    subroutine read_client(slot)
        !! Read what a client sent: the request headers, line by line, or,
        !! once it is streaming, only the end of the connection.
        integer, intent(in) :: slot !! the client's slot

        type(socket_error_type) :: err
        character(len=:), allocatable :: line
        logical :: eof

        if (clients(slot)%state == STREAMING) then
            ! a streaming browser sends nothing more; readable means it left
            call clients(slot)%stream%read_available(line, err=err)
            if (err%is_would_block()) return
            if (.not. err%ok()) then
                call drop(slot)
            else if (len(line) == 0) then
                call drop(slot)
            end if
            return
        end if
        do
            call clients(slot)%stream%read_line(line, eof=eof, max_len=MAX_LINE, err=err)
            if (err%is_would_block()) return ! the rest has not arrived yet
            if (eof) then
                call drop(slot)
                return
            end if
            if (.not. err%ok()) then
                call drop(slot)
                return
            end if
            if (.not. allocated(clients(slot)%request_line)) then
                if (len(line) > 0) clients(slot)%request_line = line
            else if (len(line) == 0) then
                call handle_request(slot)
                return
            end if
        end do
    end subroutine read_client

    subroutine handle_request(slot)
        !! Answer a complete request.
        integer, intent(in) :: slot !! the client's slot

        character(len=:), allocatable :: method
        character(len=:), allocatable :: path
        integer :: first
        integer :: second

        associate (line => clients(slot)%request_line)
            first = index(line, " ")
            second = 0
            if (first > 0) second = index(line(first + 1:), " ")
            if (second == 0) then
                method = ""
                path = ""
            else
                method = line(1:first - 1)
                path = line(first + 1:first + second - 1)
            end if
        end associate
        if (index(path, "?") > 0) path = path(1:index(path, "?") - 1)
        write (output_unit, "(a)") clients(slot)%request_line
        flush (output_unit)

        if (method /= "GET") then
            call respond(slot, "405 Method Not Allowed", "text/plain", "only GET is supported"//LF)
        else if (path == "/") then
            call respond(slot, "200 OK", "text/html; charset=utf-8", page())
        else if (path == "/plot.svg") then
            call draw()
            call respond(slot, "200 OK", "image/svg+xml", svg)
        else if (path == "/status") then
            call respond(slot, "200 OK", "application/json", status_json()//LF)
        else if (path == "/events") then
            call start_events(slot)
        else
            call respond(slot, "404 Not Found", "text/plain", "not found: "//path//LF)
        end if
    end subroutine handle_request

    subroutine respond(slot, status, content_type, body)
        !! Queue a complete response; the connection is closed once it is sent.
        integer, intent(in) :: slot !! the client's slot
        character(len=*), intent(in) :: status !! status code and reason, e.g. `200 OK`
        character(len=*), intent(in) :: content_type !! the body's media type
        character(len=*), intent(in) :: body !! the body

        clients(slot)%state = CLOSING
        call queue(slot, "HTTP/1.1 "//status//CRLF// &
                   "Content-Type: "//content_type//CRLF// &
                   "Content-Length: "//itoa(len(body))//CRLF// &
                   "Cache-Control: no-store"//CRLF// &
                   "Connection: close"//CRLF//CRLF//body)
    end subroutine respond

    subroutine start_events(slot)
        !! Start a Server-Sent Events stream and send the current state.
        integer, intent(in) :: slot !! the client's slot

        clients(slot)%state = STREAMING
        call queue(slot, "HTTP/1.1 200 OK"//CRLF// &
                   "Content-Type: text/event-stream"//CRLF// &
                   "Cache-Control: no-store"//CRLF//CRLF// &
                   "retry: 1000"//LF//LF// &
                   "data: "//status_json()//LF//LF)
    end subroutine start_events

    subroutine publish()
        !! Send the current state to every streaming browser.
        character(len=:), allocatable :: event
        integer :: slot

        event = "data: "//status_json()//LF//LF
        do slot = 1, size(clients)
            if (clients(slot)%state /= STREAMING) cycle
            if (len(clients(slot)%outbuf) > MAX_BACKLOG) then
                call drop(slot) ! not reading; it reconnects by itself if it can
            else
                call queue(slot, event)
            end if
        end do
    end subroutine publish

    subroutine queue(slot, text)
        !! Add text to a client's output and send what the socket takes now.
        integer, intent(in) :: slot !! the client's slot
        character(len=*), intent(in) :: text !! the text to send

        clients(slot)%outbuf = clients(slot)%outbuf//text
        call flush_client(slot)
    end subroutine queue

    subroutine flush_client(slot)
        !! Send as much waiting output as the socket takes, and watch for
        !! `EVENT_WRITE` only while some is left. A client whose reply is
        !! complete is closed.
        integer, intent(in) :: slot !! the client's slot

        type(socket_error_type) :: err
        integer :: nsent
        integer :: events

        do while (len(clients(slot)%outbuf) > 0)
            call clients(slot)%stream%sock%send(clients(slot)%outbuf, nsent, err=err)
            if (err%is_would_block()) exit
            if (.not. err%ok()) then
                call drop(slot) ! e.g. the browser has gone
                return
            end if
            clients(slot)%outbuf = clients(slot)%outbuf(nsent + 1:)
        end do
        if (clients(slot)%state == CLOSING) then
            if (len(clients(slot)%outbuf) == 0) then
                call drop(slot)
                return
            end if
            events = EVENT_WRITE ! nothing more is read from it
        else if (len(clients(slot)%outbuf) > 0) then
            events = ior(EVENT_READ, EVENT_WRITE)
        else
            events = EVENT_READ
        end if
        call sel%modify(clients(slot)%stream%sock, events, err=err)
    end subroutine flush_client

    subroutine drop(slot)
        !! Unregister and close a client, freeing its slot.
        integer, intent(in) :: slot !! the client's slot

        type(socket_error_type) :: err

        call sel%unregister(clients(slot)%stream%sock, err)
        call clients(slot)%stream%close(err)
        clients(slot)%state = FREE
        clients(slot)%outbuf = ""
    end subroutine drop

    function free_slot() result(slot)
        !! A free client slot, growing the table if every slot is in use.
        integer :: slot !! index into `clients`

        type(client_type), allocatable :: grown(:)

        do slot = 1, size(clients)
            if (clients(slot)%state == FREE) return
        end do
        slot = size(clients) + 1
        allocate (grown(2 * size(clients)))
        grown(1:size(clients)) = clients
        call move_alloc(grown, clients)
    end function free_slot

    ! ------------------------------------------------------------------
    ! content
    ! ------------------------------------------------------------------

    function status_json() result(json)
        !! The current state as JSON: `frame`, `max_frames`, `step`,
        !! `coverage` (percent) and `done`.
        character(len=:), allocatable :: json !! a JSON object

        json = '{"frame":'//itoa(frame)//',"max_frames":'//itoa(max_frames)//',"step":'//itoa(step)// &
               ',"coverage":'//num(coverage)//',"done":'//trim(merge("true ", "false", done))//"}"
    end function status_json

    function page() result(html)
        !! The dashboard: it subscribes to `/events` and shows `/plot.svg`,
        !! loading a new one for each update (one at a time, always the
        !! latest frame).
        character(len=:), allocatable :: html !! the HTML document

        html = ""
        call add(html, "<!DOCTYPE html>")
        call add(html, "<html lang='en'><head><meta charset='utf-8'><title>sim_dashboard</title>")
        call add(html, "<style>")
        call add(html, "body { font-family: system-ui, sans-serif; margin: 0; padding: 2em;")
        call add(html, "       background: #000; color: #ddd; }")
        call add(html, "h1 { margin: 0 0 0.3em; font-weight: 600; color: #fff; }")
        call add(html, "#state { font-weight: bold; color: #f2c14e; }")
        call add(html, "a { color: #f2c14e; }")
        call add(html, "progress { width: 16em; vertical-align: middle; accent-color: #f2c14e; }")
        call add(html, "#plot { display: block; width: 100%; max-width: 1100px; margin-top: 1em; }")
        call add(html, ".note { color: #888; font-size: 0.9em; }")
        call add(html, "</style></head><body>")
        call add(html, "<h1>Fortran simulation dashboard</h1>")
        call add(html, "<p>Status: <span id='state'>connecting</span> &middot; frame <span id='frame'>-</span>")
        call add(html, " <progress id='progress' max='1' value='0'></progress>")
        call add(html, " &middot; step <span id='step'>-</span>")
        call add(html, " &middot; spots cover <span id='cov'>-</span>% of the grid</p>")
        call add(html, "<img id='plot' alt='the simulation, drawn by fplotlib'>")
        call add(html, "<p class='note'>Simulated, drawn (as SVG, by fplotlib) and served (by socket-fortran) in Fortran.")
        call add(html, "The page loads <a href='/plot.svg'>/plot.svg</a> again on each update from /events.</p>")
        call add(html, "<script>")
        call add(html, "const $ = id => document.getElementById(id);")
        call add(html, "let wanted = -1, shown = -1, loading = false;")
        call add(html, "// load the latest plot off-screen, then swap it in: no flicker, and frames")
        call add(html, "// that arrive while one is loading are skipped")
        call add(html, "function load() {")
        call add(html, "  if (loading || wanted === shown) return;")
        call add(html, "  loading = true;")
        call add(html, "  const frame = wanted, next = new Image();")
        call add(html, "  next.onload = () => {")
        call add(html, "    next.id = 'plot'; next.alt = $('plot').alt; $('plot').replaceWith(next);")
        call add(html, "    shown = frame; loading = false; load();")
        call add(html, "  };")
        call add(html, "  next.onerror = () => { loading = false; };")
        call add(html, "  next.src = '/plot.svg?frame=' + frame;")
        call add(html, "}")
        call add(html, "const es = new EventSource('/events');")
        call add(html, "es.onopen = () => { $('state').textContent = 'running'; };")
        call add(html, "es.onmessage = e => {")
        call add(html, "  const s = JSON.parse(e.data);")
        call add(html, "  $('frame').textContent = s.max_frames ? s.frame + ' of ' + s.max_frames : s.frame;")
        call add(html, "  $('progress').value = s.max_frames ? s.frame / s.max_frames : 0;")
        call add(html, "  $('step').textContent = s.step;")
        call add(html, "  $('cov').textContent = s.coverage.toFixed(1);")
        call add(html, "  wanted = s.frame; load();")
        call add(html, "  if (s.done) { $('state').textContent = 'finished'; es.close(); }")
        call add(html, "};")
        call add(html, "es.onerror = () => {")
        call add(html, "  if ($('state').textContent !== 'finished') $('state').textContent = 'disconnected';")
        call add(html, "};")
        call add(html, "</script></body></html>")
    end function page

    subroutine add(text, line)
        !! Append a line to a text.
        character(len=:), allocatable, intent(inout) :: text !! the text so far
        character(len=*), intent(in) :: line !! the line to append

        text = text//line//LF
    end subroutine add

    function num(value) result(text)
        !! A real number as JSON text, e.g. `3.1415927E+000`.
        real(dp), intent(in) :: value !! the number
        character(len=:), allocatable :: text !! its text

        character(len=32) :: buf

        write (buf, "(es15.7e3)") value
        text = trim(adjustl(buf))
    end function num

    function fixed(value) result(text)
        !! A real number with one decimal, e.g. `42.5`.
        real(dp), intent(in) :: value !! the number
        character(len=:), allocatable :: text !! its text

        character(len=32) :: buf

        write (buf, "(f0.1)") value
        text = trim(adjustl(buf))
    end function fixed

    function itoa(value) result(text)
        !! An integer as text.
        integer, intent(in) :: value !! the integer
        character(len=:), allocatable :: text !! its decimal digits

        character(len=16) :: buf

        write (buf, "(i0)") value
        text = trim(buf)
    end function itoa

    subroutine get_arguments(listen_port, seconds, frames)
        !! Read the optional command-line arguments.
        integer, intent(out) :: listen_port !! port to listen on
        real(dp), intent(out) :: seconds !! time between frames
        integer, intent(out) :: frames !! frames to run, 0 for no limit

        character(len=256) :: arg
        integer :: ios

        listen_port = 8080
        seconds = 0.1_dp
        frames = 300
        ios = 0
        if (command_argument_count() >= 1) then
            call get_command_argument(1, arg)
            read (arg, *, iostat=ios) listen_port
        end if
        if (command_argument_count() >= 2) then
            if (ios == 0) call get_command_argument(2, arg)
            if (ios == 0) read (arg, *, iostat=ios) seconds
        end if
        if (command_argument_count() >= 3) then
            if (ios == 0) call get_command_argument(3, arg)
            if (ios == 0) read (arg, *, iostat=ios) frames
        end if
        if (ios /= 0) then
            write (error_unit, "(a)") "usage: sim_dashboard [port [frame_seconds [max_frames]]]"
            error stop 2
        end if
    end subroutine get_arguments

end program sim_dashboard
