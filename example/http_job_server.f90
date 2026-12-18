program http_job_server
    !! A browser interface to a computation, built on `socket_fortran_http`.
    !!
    !! Usage: `http_job_server [port [max_jobs]]`
    !!
    !! * `port`: port to listen on (default 8080; 0 lets the OS choose)
    !! * `max_jobs`: exit once this many jobs have finished (default 0: run
    !!   until interrupted)
    !!
    !! Open `http://127.0.0.1:<port>/`, choose a number of samples and press
    !! Run. Each job estimates pi by Monte Carlo: the fraction of random
    !! points in the unit square that fall inside the quarter circle. The
    !! program computes every running job a chunk at a time, calling `serve`
    !! between chunks, so it answers requests while it computes and several
    !! jobs run side by side. Nothing waits for a browser.
    !!
    !! The API (JSON replies):
    !!
    !! * `POST /jobs` with `samples` and an optional `seed`, as a form body
    !!   or a query string: starts a job; `202 Accepted` with `{"id": n}`
    !! * `GET /jobs`: every job; `GET /jobs/<n>`: one job
    !! * `POST /jobs/<n>/cancel`: stops a running job
    !! * `GET /events`: Server-Sent Events, one job as JSON per event, sent
    !!   when a job starts, every 0.1 s while it runs, and when it ends
    !! * `GET /`: the page that uses all of the above

    use, intrinsic :: iso_fortran_env, only: output_unit, error_unit, int64
    use socket_fortran, only: socket_error_type
    use socket_fortran_http, only: dp, http_server_type, http_request_type

    implicit none

    character(len=*), parameter :: LF = char(10) !! line feed
    integer, parameter :: CHUNK = 100000 !! samples of each running job per round of the main loop
    integer, parameter :: MAX_SAMPLES = 2000000000 !! the most samples a job may ask for
    integer(int64), parameter :: MODULUS = 2147483647_int64 !! the random generator's modulus (2**31 - 1)
    real(dp), parameter :: PROGRESS_SECONDS = 0.1_dp !! time between progress events
    real(dp), parameter :: LINGER = 1.0_dp !! seconds to keep serving after the last job (with `max_jobs`)
    integer, parameter :: RUNNING = 1 !! job state: computing
    integer, parameter :: FINISHED = 2 !! job state: all samples done
    integer, parameter :: CANCELLED = 3 !! job state: stopped by a request

    type :: job_type
        !! One Monte Carlo job.
        integer :: id = 0 !! the job number, from 1
        integer :: state = RUNNING !! `RUNNING`, `FINISHED` or `CANCELLED`
        integer(int64) :: samples = 0 !! points to draw
        integer(int64) :: done = 0 !! points drawn so far
        integer(int64) :: inside = 0 !! points inside the quarter circle so far
        integer(int64) :: rng = 1 !! the job's random generator state, 1 to `MODULUS - 1`
    end type job_type

    type(http_server_type) :: http
    type(http_request_type) :: req
    type(job_type), allocatable :: jobs(:)
    integer :: port
    integer :: max_jobs
    integer :: ended
    integer(int64) :: last_report
    integer(int64) :: now
    integer(int64) :: rate
    integer(int64) :: stop_at
    logical :: stopping

    call get_arguments(port, max_jobs)
    call http%listen("127.0.0.1", port)
    write (output_unit, "(a, i0)") "listening on 127.0.0.1:", http%port()
    write (output_unit, "(a, i0, a)") "open http://127.0.0.1:", http%port(), "/ in a browser"
    flush (output_unit)

    allocate (jobs(0))
    ended = 0
    stopping = .false.
    stop_at = 0
    call system_clock(last_report, rate)
    do
        if (count(jobs%state == RUNNING) > 0) then
            call http%serve(0.0_dp) ! busy: just handle what is waiting
        else
            call http%serve(0.25_dp) ! idle: wait for a request
        end if
        do while (http%next_request(req))
            call handle(req)
        end do
        call work()
        call system_clock(now)
        if (real(now - last_report, dp) / real(rate, dp) >= PROGRESS_SECONDS) call report()
        if (stopping) then
            if (now >= stop_at) exit
        else if (max_jobs > 0) then
            if (ended >= max_jobs) then
                stopping = .true.
                stop_at = now + int(LINGER * real(rate, dp), int64)
            end if
        end if
    end do
    call http%close()
    write (output_unit, "(a, i0, a)") "finished after ", ended, " jobs"

contains

    subroutine handle(request)
        !! Answer one request.
        type(http_request_type), intent(inout) :: request !! the request

        write (output_unit, "(a)") request%method//" "//request%target
        flush (output_unit)
        select case (request%path)
        case ("/")
            if (is_get(request)) then
                call http%reply(request, page(), content_type="text/html; charset=utf-8")
            else
                call not_allowed(request, "GET, HEAD")
            end if
        case ("/events")
            if (request%method == "GET") then
                call http%start_events(request, retry=1000)
            else
                call not_allowed(request, "GET")
            end if
        case ("/jobs")
            if (request%method == "POST") then
                call start_job(request)
            else if (is_get(request)) then
                call http%reply(request, jobs_json(), content_type="application/json")
            else
                call not_allowed(request, "GET, HEAD, POST")
            end if
        case default
            call handle_job(request)
        end select
    end subroutine handle

    subroutine handle_job(request)
        !! Answer `/jobs/<n>` and `/jobs/<n>/cancel`, or 404.
        type(http_request_type), intent(inout) :: request !! the request

        character(len=:), allocatable :: rest
        integer :: id
        integer :: ios
        logical :: cancel

        if (index(request%path, "/jobs/") /= 1) then
            call http%reply(request, "not found: "//request%path//LF, status=404)
            return
        end if
        rest = request%path(7:)
        cancel = index(rest, "/cancel") > 0
        if (cancel) rest = rest(1:index(rest, "/cancel") - 1)
        id = 0
        ios = 1
        if (len(rest) > 0) then
            if (verify(rest, "0123456789") == 0) read (rest, *, iostat=ios) id
        end if
        if (ios /= 0 .or. id < 1 .or. id > size(jobs)) then
            call http%reply(request, "no such job: "//request%path//LF, status=404)
            return
        end if
        if (cancel) then
            if (request%method /= "POST") then
                call not_allowed(request, "POST")
                return
            end if
            if (jobs(id)%state == RUNNING) then
                jobs(id)%state = CANCELLED
                ended = ended + 1
                call http%send_event(job_json(jobs(id)))
            end if
            call http%reply(request, job_json(jobs(id)), content_type="application/json")
        else if (is_get(request)) then
            call http%reply(request, job_json(jobs(id)), content_type="application/json")
        else
            call not_allowed(request, "GET, HEAD")
        end if
    end subroutine handle_job

    subroutine start_job(request)
        !! Start a job from the `samples` and `seed` parameters, or answer 400.
        type(http_request_type), intent(inout) :: request !! the `POST /jobs` request

        type(socket_error_type) :: err
        type(job_type) :: job
        integer :: samples
        integer :: seed

        samples = 10000000
        seed = size(jobs) + 1
        call request%get_param("samples", samples, err=err)
        if (err%ok()) then
            if (len(request%param("seed")) > 0) call request%get_param("seed", seed, err=err)
        end if
        if (.not. err%ok()) then
            call http%reply(request, err%message//LF, status=400)
            return
        end if
        if (samples < 1 .or. samples > MAX_SAMPLES) then
            call http%reply(request, "samples must be from 1 to 2000000000"//LF, status=400)
            return
        end if
        job%id = size(jobs) + 1
        job%samples = samples
        job%rng = 1 + modulo(int(seed, int64), MODULUS - 1)
        jobs = [jobs, job]
        call http%reply(request, '{"id":'//itoa(int(job%id, int64))//'}', status=202, &
                        content_type="application/json", headers=["Location: /jobs/"//itoa(int(job%id, int64))])
        call http%send_event(job_json(job))
    end subroutine start_job

    subroutine work()
        !! Compute one chunk of every running job; announce jobs that finish.
        integer :: k
        integer(int64) :: n
        integer(int64) :: i
        real(dp) :: x
        real(dp) :: y

        do k = 1, size(jobs)
            if (jobs(k)%state /= RUNNING) cycle
            n = min(int(CHUNK, int64), jobs(k)%samples - jobs(k)%done)
            do i = 1, n
                x = uniform(jobs(k)%rng)
                y = uniform(jobs(k)%rng)
                if (x*x + y*y <= 1.0_dp) jobs(k)%inside = jobs(k)%inside + 1
            end do
            jobs(k)%done = jobs(k)%done + n
            if (jobs(k)%done == jobs(k)%samples) then
                jobs(k)%state = FINISHED
                ended = ended + 1
                call http%send_event(job_json(jobs(k)))
            end if
        end do
    end subroutine work

    subroutine report()
        !! Send the progress of every running job.
        integer :: k

        do k = 1, size(jobs)
            if (jobs(k)%state == RUNNING) call http%send_event(job_json(jobs(k)))
        end do
        call system_clock(last_report)
    end subroutine report

    function uniform(state) result(u)
        !! The next number of the Park-Miller "minimal standard" generator,
        !! in (0, 1). Each job has its own state, so its result depends
        !! only on its seed. (`48271 * state` fits in 64 bits.)
        integer(int64), intent(inout) :: state !! the generator state, 1 to `MODULUS - 1`
        real(dp) :: u !! the random number

        state = modulo(48271_int64 * state, MODULUS)
        u = real(state, dp) / real(MODULUS, dp)
    end function uniform

    function is_get(request) result(get)
        !! True for `GET` and `HEAD` (the server leaves out the body for `HEAD`).
        type(http_request_type), intent(in) :: request !! the request
        logical :: get !! true if it reads

        get = request%method == "GET" .or. request%method == "HEAD"
    end function is_get

    subroutine not_allowed(request, allow)
        !! Answer 405 with the methods the path does allow.
        type(http_request_type), intent(inout) :: request !! the request
        character(len=*), intent(in) :: allow !! e.g. `"GET, POST"`

        call http%reply(request, "method not allowed"//LF, status=405, headers=["Allow: "//allow])
    end subroutine not_allowed

    function job_json(job) result(json)
        !! A job as JSON: `id`, `state`, `samples`, `done`, `estimate` (of
        !! pi, 0 before the first sample) and `error` (its distance from pi).
        type(job_type), intent(in) :: job !! the job
        character(len=:), allocatable :: json !! a JSON object

        character(len=*), parameter :: STATES(3) = [character(len=9) :: "running", "finished", "cancelled"] !! names
        real(dp) :: estimate

        estimate = 0.0_dp
        if (job%done > 0) estimate = 4.0_dp * real(job%inside, dp) / real(job%done, dp)
        json = '{"id":'//itoa(int(job%id, int64))//',"state":"'//trim(STATES(job%state))// &
               '","samples":'//itoa(job%samples)//',"done":'//itoa(job%done)// &
               ',"estimate":'//num(estimate)//',"error":'//num(abs(estimate - acos(-1.0_dp)))//'}'
    end function job_json

    function jobs_json() result(json)
        !! Every job, oldest first, as a JSON array.
        character(len=:), allocatable :: json !! a JSON array

        integer :: k

        json = "["
        do k = 1, size(jobs)
            if (k > 1) json = json//","
            json = json//job_json(jobs(k))
        end do
        json = json//"]"
    end function jobs_json

    function page() result(html)
        !! The page: a form that starts jobs, and a table that `/events` keeps
        !! up to date.
        character(len=:), allocatable :: html !! the HTML document

        html = ""
        call add(html, "<!DOCTYPE html>")
        call add(html, "<html lang='en'><head><meta charset='utf-8'><title>http_job_server</title>")
        call add(html, "<style>")
        call add(html, "body { font-family: system-ui, sans-serif; margin: 2em; max-width: 56em; color: #222; background: #fff; }")
        call add(html, "table { border-collapse: collapse; width: 100%; margin-top: 1em; }")
        call add(html, "th, td { padding: 0.3em 0.6em; border-bottom: 1px solid #ddd; text-align: right; }")
        call add(html, "progress { width: 10em; accent-color: #734f96; }")
        call add(html, "button { background: #734f96; color: #fff; border: 0; padding: 0.3em 1em; border-radius: 4px; }")
        call add(html, "button:disabled { background: #ccc; }")
        call add(html, "#msg { color: #b00; }")
        call add(html, "</style></head><body>")
        call add(html, "<h1>Monte Carlo jobs</h1>")
        call add(html, "<p>Each job estimates &pi; from random points in the unit square. The jobs run in the")
        call add(html, "Fortran program; this page starts them and shows their progress.</p>")
        call add(html, "<form id='run'>")
        call add(html, "<label>samples <input name='samples' type='number' value='20000000' min='1'></label>")
        call add(html, "<label>seed <input name='seed' type='number' min='1' placeholder='job number'></label>")
        call add(html, "<button>Run</button> <span id='msg'></span></form>")
        call add(html, "<table><thead><tr><th>job</th><th>samples</th><th>progress</th><th>estimate</th>")
        call add(html, "<th>error</th><th>state</th><th></th></tr></thead><tbody id='jobs'></tbody></table>")
        call add(html, "<script>")
        call add(html, "const $ = id => document.getElementById(id);")
        call add(html, "function show(j) {")
        call add(html, "  let row = $('job' + j.id);")
        call add(html, "  if (!row) {")
        call add(html, "    row = document.createElement('tr');")
        call add(html, "    row.id = 'job' + j.id;")
        call add(html, "    row.innerHTML = '<td></td><td></td><td><progress max=1></progress></td>' +")
        call add(html, "      '<td></td><td></td><td></td><td><button>cancel</button></td>';")
        call add(html, "    row.querySelector('button').onclick = () => fetch('/jobs/' + j.id + '/cancel', {method: 'POST'});")
        call add(html, "    $('jobs').prepend(row);")
        call add(html, "  }")
        call add(html, "  const c = row.cells;")
        call add(html, "  c[0].textContent = j.id;")
        call add(html, "  c[1].textContent = j.samples.toLocaleString();")
        call add(html, "  c[2].firstChild.value = j.done / j.samples;")
        call add(html, "  c[3].textContent = j.done ? j.estimate.toFixed(6) : '-';")
        call add(html, "  c[4].textContent = j.done ? j.error.toExponential(2) : '-';")
        call add(html, "  c[5].textContent = j.state;")
        call add(html, "  c[6].firstChild.disabled = j.state !== 'running';")
        call add(html, "}")
        call add(html, "$('run').onsubmit = async e => {")
        call add(html, "  e.preventDefault();")
        call add(html, "  const r = await fetch('/jobs', {method: 'POST', body: new URLSearchParams(new FormData($('run')))});")
        call add(html, "  $('msg').textContent = r.ok ? '' : await r.text();")
        call add(html, "};")
        call add(html, "fetch('/jobs').then(r => r.json()).then(list => list.forEach(show));")
        call add(html, "new EventSource('/events').onmessage = e => show(JSON.parse(e.data));")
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

        write (buf, "(es16.8e3)") value
        text = trim(adjustl(buf))
    end function num

    function itoa(value) result(text)
        !! An integer as text.
        integer(int64), intent(in) :: value !! the integer
        character(len=:), allocatable :: text !! its decimal digits

        character(len=24) :: buf

        write (buf, "(i0)") value
        text = trim(buf)
    end function itoa

    subroutine get_arguments(listen_port, jobs_to_run)
        !! Read the optional command-line arguments.
        integer, intent(out) :: listen_port !! port to listen on
        integer, intent(out) :: jobs_to_run !! exit after this many jobs have ended, 0 for never

        character(len=256) :: arg
        integer :: ios

        listen_port = 8080
        jobs_to_run = 0
        ios = 0
        if (command_argument_count() >= 1) then
            call get_command_argument(1, arg)
            read (arg, *, iostat=ios) listen_port
        end if
        if (command_argument_count() >= 2) then
            if (ios == 0) call get_command_argument(2, arg)
            if (ios == 0) read (arg, *, iostat=ios) jobs_to_run
        end if
        if (ios /= 0) then
            write (error_unit, "(a)") "usage: http_job_server [port [max_jobs]]"
            error stop 2
        end if
    end subroutine get_arguments

end program http_job_server
