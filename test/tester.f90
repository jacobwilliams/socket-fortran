program tester
    !! Test runner: runs every socket-fortran test suite and fails if any test fails.

    use, intrinsic :: iso_fortran_env, only: error_unit
    use testdrive, only: run_testsuite, new_testsuite, testsuite_type
    use test_smoke, only: collect_smoke
    use test_errors, only: collect_errors
    use test_sockaddr, only: collect_sockaddr
    use test_inet, only: collect_inet
    use test_tcp, only: collect_tcp
    use test_udp, only: collect_udp
    use test_resolver, only: collect_resolver
    use test_ipv6, only: collect_ipv6
    use test_timeouts, only: collect_timeouts
    use test_selector, only: collect_selector
    use test_socketpair, only: collect_socketpair
    use test_options, only: collect_options
    use test_unix, only: collect_unix
    use test_multicast, only: collect_multicast
    use test_stream, only: collect_stream
    use test_http, only: collect_http
    use test_edges, only: collect_edges

    implicit none

    integer :: stat
    integer :: is
    type(testsuite_type), allocatable :: testsuites(:)
    character(len=*), parameter :: fmt = '("#", *(1x, a))'

    stat = 0

    testsuites = [ &
                 new_testsuite("smoke", collect_smoke), &
                 new_testsuite("errors", collect_errors), &
                 new_testsuite("sockaddr", collect_sockaddr), &
                 new_testsuite("inet", collect_inet), &
                 new_testsuite("tcp", collect_tcp), &
                 new_testsuite("udp", collect_udp), &
                 new_testsuite("resolver", collect_resolver), &
                 new_testsuite("ipv6", collect_ipv6), &
                 new_testsuite("timeouts", collect_timeouts), &
                 new_testsuite("selector", collect_selector), &
                 new_testsuite("socketpair", collect_socketpair), &
                 new_testsuite("options", collect_options), &
                 new_testsuite("unix", collect_unix), &
                 new_testsuite("multicast", collect_multicast), &
                 new_testsuite("stream", collect_stream), &
                 new_testsuite("http", collect_http), &
                 new_testsuite("edges", collect_edges) &
                 ]

    do is = 1, size(testsuites)
        write (error_unit, fmt) "Testing:", testsuites(is)%name
        call run_testsuite(testsuites(is)%collect, error_unit, stat)
    end do

    if (stat > 0) then
        write (error_unit, '(i0, 1x, a)') stat, "test(s) failed!"
        error stop
    end if

end program tester
