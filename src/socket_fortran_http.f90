module socket_fortran_http
    !! The public API of socket-fortran's HTTP/1.1 server: `http_server_type`,
    !! `http_request_type` and `http_header_type` (see `sf_http` for how it
    !! works). It is separate from `socket_fortran`, which does not export
    !! it; `dp` is exported here too, for `serve` timeouts.
    !!
    !!```fortran
    !! use socket_fortran_http
    !! type(http_server_type) :: http
    !! type(http_request_type) :: req
    !!
    !! call http%listen("127.0.0.1", 8080)
    !! do
    !!     call http%serve(0.1_dp)
    !!     do while (http%next_request(req))
    !!         call http%reply(req, "hello from Fortran")
    !!     end do
    !! end do
    !!```

    use sf_kinds, only: dp
    use sf_http, only: http_server_type, http_request_type, http_header_type

    implicit none

    private

    public :: dp
    public :: http_server_type, http_request_type, http_header_type

end module socket_fortran_http
