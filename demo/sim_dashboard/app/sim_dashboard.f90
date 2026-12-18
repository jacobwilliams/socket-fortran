program sim_dashboard
    !! A running simulation that serves a live dashboard to a web browser,
    !! with its plots drawn in Fortran by fplotlib and its web server from
    !! `socket_fortran_http`. The page can also pause, resume and restart
    !! the run.
    !!
    !! Usage: `sim_dashboard [port [frame_seconds [max_frames]]]`
    !!
    !! * `port`: port to listen on (default 8080; 0 lets the OS choose)
    !! * `frame_seconds`: time between frames (default 0.1), only so that the
    !!   run is slow enough to watch
    !! * `max_frames`: stop after this many frames of a run (default 300,
    !!   about 35 s; 0 runs until the program is interrupted)
    !!
    !! Prints `listening on <address>`; then open `http://127.0.0.1:<port>/`
    !! in a browser on the same machine. The server listens on 127.0.0.1
    !! only, so other machines cannot connect.
    !!
    !! The model is the Gray-Scott reaction-diffusion system on a periodic
    !! `M` x `M` grid: two chemicals `u` and `v` react (`u + 2v -> 3v`) and
    !! diffuse, `u` is fed in and `v` is removed. Three small seeds of `v`
    !! grow into a pattern that depends on the feed and removal rates: with
    !! the `mitosis` preset, spots that divide until they fill the grid.
    !!
    !! After every frame of `STEPS_PER_FRAME` steps the program serves the
    !! browsers until the frame's time is up; it never waits for one:
    !!
    !! * `GET /`: the dashboard page (HTML and JavaScript, embedded below)
    !! * `GET /plot.svg`: the current state drawn by fplotlib as SVG: the
    !!   concentration of `v`, and how much of the grid the pattern covers,
    !!   frame by frame. It is drawn when first asked for in a frame, so
    !!   drawing costs nothing while no browser is watching.
    !! * `GET /status`: the current state as JSON, e.g. for scripts
    !! * `GET /events`: Server-Sent Events, one small JSON update per frame;
    !!   on each, the page loads the new plot (skipping frames that came
    !!   while it was loading)
    !! * `POST /pause`, `POST /resume`: stop and continue the run
    !! * `POST /restart` with an optional `preset`: start again from the
    !!   seeds, with the rates of `mitosis` (spots that divide), `coral` (a
    !!   growing labyrinth) or `pulsing` (spots that keep appearing and dying)

    use, intrinsic :: iso_fortran_env, only: output_unit, error_unit, int64
    use socket_fortran_http, only: dp, http_server_type, http_request_type
    use fplotlib, only: figure, subplot, suptitle, imshow, colorbar, axis, title, plot, &
                        xlim, ylim, xlabel, ylabel, grid, style_use, render_svg, &
                        close_figures => close

    implicit none

    character(len=*), parameter :: LF = char(10) !! line feed
    integer, parameter :: M = 128 !! grid points on each side
    integer, parameter :: STEPS_PER_FRAME = 50 !! time steps between updates
    real(dp), parameter :: DU = 0.21_dp !! diffusion rate of `u`
    real(dp), parameter :: DV = 0.105_dp !! diffusion rate of `v`
    real(dp), parameter :: SPOT = 0.2_dp !! a point is part of the pattern where `v` exceeds this
    real(dp), parameter :: LINGER = 2.0_dp !! seconds to keep serving after the last frame
    character(len=*), parameter :: NO_STORE(1) = ["Cache-Control: no-store"] !! header for changing content

    type(http_server_type) :: http
    real(dp) :: u(M, M) !! concentration of `u`
    real(dp) :: v(M, M) !! concentration of `v`
    real(dp), allocatable :: history_steps(:) !! step of each frame so far
    real(dp), allocatable :: history_coverage(:) !! coverage of each frame so far
    character(len=:), allocatable :: svg !! the plot, drawn for frame `svg_frame` of run `svg_run`
    character(len=:), allocatable :: preset !! name of the feed and removal rates in use
    real(dp) :: feed !! rate at which `u` is fed in
    real(dp) :: kill !! rate at which `v` is removed
    real(dp) :: coverage !! percentage of the grid covered by the pattern
    real(dp) :: frame_seconds
    integer :: step !! time steps taken in this run
    integer :: frame !! frames done in this run
    integer :: run !! number of the run: 1, then one more for each restart
    integer :: svg_frame
    integer :: svg_run
    integer :: max_frames
    integer :: port
    integer :: i
    logical :: paused
    logical :: done

    call get_arguments(port, frame_seconds, max_frames)
    call http%listen("127.0.0.1", port)
    write (output_unit, "(a, i0)") "listening on 127.0.0.1:", http%port()
    write (output_unit, "(a, i0, a)") "open http://127.0.0.1:", http%port(), "/ in a browser"
    flush (output_unit)
    call style_use("dark_background")

    run = 0
    svg_run = 0
    paused = .false.
    call restart("mitosis")
    do
        if (.not. paused) then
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
            call http%send_event(status_json())
        end if
        if (done) exit
        call serve_for(frame_seconds)
    end do

    call serve_for(LINGER) ! give open pages time to fetch the final plot
    call http%close()
    write (output_unit, "(a, i0, a)") "finished after ", step, " steps, coverage "//fixed(coverage)//"%"

contains

    ! ------------------------------------------------------------------
    ! the model
    ! ------------------------------------------------------------------

    subroutine restart(name)
        !! Start a new run from the seeds with the rates of a preset.
        character(len=*), intent(in) :: name !! `mitosis`, `coral` or `pulsing` (checked by `is_preset`)

        preset = name
        select case (name)
        case ("coral")
            feed = 0.0545_dp
            kill = 0.062_dp
        case ("pulsing")
            feed = 0.025_dp
            kill = 0.06_dp
        case default
            feed = 0.0367_dp
            kill = 0.0649_dp
        end select
        call seed()
        run = run + 1
        step = 0
        frame = 0
        coverage = 100.0_dp * count(v > SPOT) / real(M * M, dp)
        done = .false.
        history_steps = [real(dp) ::]
        history_coverage = [real(dp) ::]
    end subroutine restart

    pure function is_preset(name) result(ok)
        !! True if `name` is one of the presets.
        character(len=*), intent(in) :: name !! the name to check
        logical :: ok !! true if it is a preset

        ok = name == "mitosis" .or. name == "coral" .or. name == "pulsing"
    end function is_preset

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
        !! One explicit Euler step of `u_t = DU lap(u) - u v^2 + feed (1 - u)`
        !! and `v_t = DV lap(v) + u v^2 - (feed + kill) v`, with time step 1
        !! and grid spacing 1.
        real(dp) :: reaction(M, M)

        reaction = u * v * v
        u = u + DU * laplacian(u) - reaction + feed * (1.0_dp - u)
        v = v + DV * laplacian(v) + reaction - (feed + kill) * v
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
        !! already drawn for this frame of this run.
        real(dp) :: last
        real(dp) :: top

        if (svg_frame == frame) then
            if (svg_run == run) return
        end if
        call figure(figsize=[11.0_dp, 4.6_dp])
        call suptitle("Gray-Scott reaction-diffusion ("//preset//"), step "//itoa(step), fontsize=15.0_dp)
        call subplot(1, 2, 1)
        call imshow(v, cmap="magma", vmin=0.0_dp, vmax=0.4_dp, interpolation="bilinear")
        call axis("off")
        call colorbar()
        call title("concentration of v")
        call subplot(1, 2, 2)
        if (size(history_steps) > 0) then
            call plot(history_steps / 1000.0_dp, history_coverage, color="#f2c14e", lw=2.5_dp)
        end if
        last = real(max(max_frames, frame, 1) * STEPS_PER_FRAME, dp) / 1000.0_dp
        call xlim(0.0_dp, last)
        top = 10.0_dp
        if (size(history_coverage) > 0) top = max(top, 10.0_dp * ceiling(maxval(history_coverage) / 10.0_dp))
        call ylim(0.0_dp, top)
        call grid(.true.)
        call xlabel("step (thousands)")
        call ylabel("grid covered by the pattern (%)")
        call title("growth")
        svg = render_svg(bbox_inches="tight")
        call close_figures(all=.true.)
        svg_frame = frame
        svg_run = run
    end subroutine draw

    ! ------------------------------------------------------------------
    ! the server
    ! ------------------------------------------------------------------

    subroutine serve_for(seconds)
        !! Answer browsers for `seconds`.
        real(dp), intent(in) :: seconds !! how long to serve

        type(http_request_type) :: req
        integer(int64) :: start
        integer(int64) :: now
        integer(int64) :: rate
        real(dp) :: left

        call system_clock(start, rate)
        do
            call system_clock(now)
            left = seconds - real(now - start, dp) / real(rate, dp)
            call http%serve(max(left, 0.0_dp)) ! returns early when a request is waiting
            do while (http%next_request(req))
                call handle(req)
            end do
            if (left <= 0.0_dp) exit
        end do
    end subroutine serve_for

    subroutine handle(req)
        !! Answer one request.
        type(http_request_type), intent(inout) :: req !! the request

        character(len=:), allocatable :: name

        write (output_unit, "(a)") req%method//" "//req%target
        flush (output_unit)
        select case (req%path)
        case ("/", "/plot.svg", "/status", "/events")
            if (req%method /= "GET") then
                call http%reply(req, "use GET"//LF, status=405, headers=["Allow: GET"])
                return
            end if
        case ("/pause", "/resume", "/restart")
            if (req%method /= "POST") then
                call http%reply(req, "use POST"//LF, status=405, headers=["Allow: POST"])
                return
            end if
        case default
            call http%reply(req, "not found: "//req%path//LF, status=404)
            return
        end select

        select case (req%path)
        case ("/")
            call http%reply(req, page(), content_type="text/html; charset=utf-8")
        case ("/plot.svg")
            call draw()
            call http%reply(req, svg, content_type="image/svg+xml", headers=NO_STORE)
        case ("/status")
            call http%reply(req, status_json()//LF, content_type="application/json", headers=NO_STORE)
        case ("/events")
            call http%start_events(req, retry=1000)
            call http%send_event(status_json(), to=req) ! the current state, at once
        case ("/pause", "/resume")
            paused = req%path == "/pause"
            call http%send_event(status_json())
            call http%reply(req, status_json()//LF, content_type="application/json")
        case ("/restart")
            name = req%param("preset", preset)
            if (.not. is_preset(name)) then
                call http%reply(req, "unknown preset: "//name//LF, status=400)
                return
            end if
            call restart(name)
            call http%send_event(status_json())
            call http%reply(req, status_json()//LF, content_type="application/json")
        end select
    end subroutine handle

    function status_json() result(json)
        !! The current state as JSON: `run`, `frame`, `max_frames`, `step`,
        !! `coverage` (percent), `preset`, `paused` and `done`.
        character(len=:), allocatable :: json !! a JSON object

        json = '{"run":'//itoa(run)//',"frame":'//itoa(frame)//',"max_frames":'//itoa(max_frames)// &
               ',"step":'//itoa(step)//',"coverage":'//num(coverage)//',"preset":"'//preset// &
               '","paused":'//trim(merge("true ", "false", paused))// &
               ',"done":'//trim(merge("true ", "false", done))//"}"
    end function status_json

    function page() result(html)
        !! The dashboard: it subscribes to `/events`, shows `/plot.svg` (a new
        !! one for each update, one at a time, always the latest frame), and
        !! has buttons that post to `/pause`, `/resume` and `/restart` and show
        !! the reply. A hidden tab closes its event stream, because a browser's
        !! six connections to a server are shared by all its tabs.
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
        call add(html, "button, select { background: #222; color: #ddd; border: 1px solid #555;")
        call add(html, "                 border-radius: 4px; padding: 0.3em 0.9em; font: inherit; }")
        call add(html, "button:hover { border-color: #f2c14e; }")
        call add(html, "button:disabled { opacity: 0.4; border-color: #555; }")
        call add(html, "#plot { display: block; width: 100%; max-width: 1100px; margin-top: 1em; }")
        call add(html, ".note { color: #888; font-size: 0.9em; }")
        call add(html, "</style></head><body>")
        call add(html, "<h1>Fortran simulation dashboard</h1>")
        call add(html, "<p>Status: <span id='state'>connecting</span> &middot; frame <span id='frame'>-</span>")
        call add(html, " <progress id='progress' max='1' value='0'></progress>")
        call add(html, " &middot; step <span id='step'>-</span>")
        call add(html, " &middot; the pattern covers <span id='cov'>-</span>% of the grid</p>")
        call add(html, "<p><button id='toggle'>Pause</button>")
        call add(html, " <select id='preset'><option>mitosis</option><option>coral</option><option>pulsing</option></select>")
        call add(html, " <button id='restart'>Restart</button></p>")
        call add(html, "<img id='plot' alt='the simulation, drawn by fplotlib'>")
        call add(html, "<p class='note'>Simulated, drawn (as SVG, by fplotlib) and served (by socket-fortran) in Fortran.")
        call add(html, "The page loads <a href='/plot.svg'>/plot.svg</a> again on each update from /events.</p>")
        call add(html, "<script>")
        call add(html, "const $ = id => document.getElementById(id);")
        call add(html, "let wanted = '', shown = '', loading = false, paused = false;")
        call add(html, "// load the latest plot off-screen, then swap it in: no flicker, and frames")
        call add(html, "// that arrive while one is loading are skipped")
        call add(html, "function load() {")
        call add(html, "  if (loading || wanted === shown) return;")
        call add(html, "  loading = true;")
        call add(html, "  const key = wanted, next = new Image();")
        call add(html, "  next.onload = () => {")
        call add(html, "    next.id = 'plot'; next.alt = $('plot').alt; $('plot').replaceWith(next);")
        call add(html, "    shown = key; loading = false; load();")
        call add(html, "  };")
        call add(html, "  next.onerror = () => { loading = false; };")
        call add(html, "  next.src = '/plot.svg?frame=' + key;")
        call add(html, "}")
        call add(html, "// change text only when it differs: Safari drops a click if the text node")
        call add(html, "// under the pointer is replaced between mouse down and up")
        call add(html, "const put = (id, text) => { if ($(id).textContent !== text) $(id).textContent = text; };")
        call add(html, "let run = -1;")
        call add(html, "function show(s) {")
        call add(html, "  paused = s.paused;")
        call add(html, "  put('state', s.done ? 'finished' : s.paused ? 'paused' : 'running');")
        call add(html, "  put('toggle', s.paused ? 'Resume' : 'Pause');")
        call add(html, "  // the menu follows a new run only, so it keeps a choice not yet restarted")
        call add(html, "  if (s.run !== run) { run = s.run; $('preset').value = s.preset; }")
        call add(html, "  $('frame').textContent = s.max_frames ? s.frame + ' of ' + s.max_frames : s.frame;")
        call add(html, "  $('progress').value = s.max_frames ? s.frame / s.max_frames : 0;")
        call add(html, "  $('step').textContent = s.step;")
        call add(html, "  $('cov').textContent = s.coverage.toFixed(1);")
        call add(html, "  wanted = s.run + '.' + s.frame; load();")
        call add(html, "  if (s.done) { finished = true; disconnect(); $('toggle').disabled = $('restart').disabled = true; }")
        call add(html, "}")
        call add(html, "// a button shows the reply to its own POST, so it works even when no events arrive")
        call add(html, "function post(path, body) {")
        call add(html, "  $('state').textContent = 'sending ' + path;")
        call add(html, "  fetch(path, {method: 'POST', body: body})")
        call add(html, "    .then(r => r.ok ? r.json() : Promise.reject(new Error(r.status + ' ' + r.statusText)))")
        call add(html, "    .then(show)")
        call add(html, "    .catch(e => { $('state').textContent = path + ' failed: ' + e.message; });")
        call add(html, "}")
        call add(html, "$('toggle').onclick = () => post(paused ? '/resume' : '/pause');")
        call add(html, "$('restart').onclick = () => post('/restart', new URLSearchParams({preset: $('preset').value}));")
        call add(html, "// a browser opens at most six connections to one server, shared by all its tabs,")
        call add(html, "// and an open event stream holds one: so a hidden tab gives its stream back, or")
        call add(html, "// a few forgotten tabs would leave none for this one's requests")
        call add(html, "let es = null, finished = false;")
        call add(html, "function connect() {")
        call add(html, "  if (es || finished) return;")
        call add(html, "  es = new EventSource('/events');")
        call add(html, "  es.onopen = () => { $('state').textContent = 'running'; };")
        call add(html, "  es.onmessage = e => show(JSON.parse(e.data));")
        call add(html, "  es.onerror = () => { if (!finished) $('state').textContent = 'disconnected'; };")
        call add(html, "}")
        call add(html, "function disconnect() { if (es) { es.close(); es = null; } }")
        call add(html, "document.addEventListener('visibilitychange', () => document.hidden ? disconnect() : connect());")
        call add(html, "window.addEventListener('pagehide', disconnect);")
        call add(html, "window.addEventListener('pageshow', () => { if (!document.hidden) connect(); });")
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
