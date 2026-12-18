module test_errors
    !! Tests for the portable error codes: names, descriptions, the mapping
    !! from OS codes, message formatting and the `socket_error_type` predicates.

    use iso_c_binding, only: c_int
    use testdrive, only: new_unittest, unittest_type, error_type, check
    use socket_fortran
    use sf_errors, only: sf_map_os_error, sf_raise_os, sf_os_code_table, sf_map_gai_error, sf_raise_gai, &
                         sf_gai_code_table
    use sf_platform, only: OS_ECONNREFUSED, OS_ETIMEDOUT, OS_EAI_NONAME, OS_EAI_BADFLAGS
    use test_util, only: error_text, contains_text

    implicit none

    private

    public :: collect_errors

contains

    subroutine collect_errors(testsuite)
        !! Register the error tests with test-drive.
        type(unittest_type), allocatable, intent(out) :: testsuite(:) !! the tests in this suite

        testsuite = [ &
                    new_unittest("names_and_texts", test_names_and_texts), &
                    new_unittest("os_table_maps_back", test_os_table_maps_back), &
                    new_unittest("gai_table_maps_back", test_gai_table_maps_back), &
                    new_unittest("gai_message_format", test_gai_message_format), &
                    new_unittest("unknown_codes", test_unknown_codes), &
                    new_unittest("message_format", test_message_format), &
                    new_unittest("predicates", test_predicates) &
                    ]
    end subroutine collect_errors

    subroutine test_names_and_texts(error)
        !! Every portable code has a unique name and a description.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        integer :: code
        integer :: other

        do code = 0, SF_LAST_CODE
            call check(error, len(socket_error_name(code)) > 0, "empty name")
            if (allocated(error)) return
            call check(error, len(socket_error_text(code)) > 0, "empty text for "//socket_error_name(code))
            if (allocated(error)) return
            do other = 0, code - 1
                call check(error, socket_error_name(code) /= socket_error_name(other), &
                           "duplicate name "//socket_error_name(code))
                if (allocated(error)) return
            end do
        end do
        call check(error, socket_error_name(SF_ECONNREFUSED), "ECONNREFUSED")
        if (allocated(error)) return
        call check(error, socket_error_text(SF_ECONNREFUSED), "Connection refused")
    end subroutine test_names_and_texts

    subroutine test_os_table_maps_back(error)
        !! Every OS code in this platform's table maps to its portable code.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        integer(c_int), allocatable :: os_codes(:)
        integer, allocatable :: portable_codes(:)
        integer :: i

        call sf_os_code_table(os_codes, portable_codes)
        do i = 1, size(os_codes)
            if (os_codes(i) == SF_UNSUPPORTED) cycle
            call check(error, sf_map_os_error(os_codes(i)), portable_codes(i), &
                       "OS code for "//socket_error_name(portable_codes(i)))
            if (allocated(error)) return
        end do
    end subroutine test_os_table_maps_back

    subroutine test_gai_table_maps_back(error)
        !! Every `getaddrinfo` code in this platform's table maps to its
        !! portable `SF_EAI_*` code, including Linux's `EAI_BADFLAGS` (-1).
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        integer(c_int), allocatable :: os_codes(:)
        integer, allocatable :: portable_codes(:)
        integer :: i

        call sf_gai_code_table(os_codes, portable_codes)
        do i = 1, size(os_codes)
            ! a missing code is SF_UNSUPPORTED; only EAI_BADFLAGS may really be -1
            if (os_codes(i) == SF_UNSUPPORTED) then
                if (portable_codes(i) /= SF_EAI_BADFLAGS) cycle
            end if
            call check(error, sf_map_gai_error(os_codes(i)), portable_codes(i), &
                       "resolver code for "//socket_error_name(portable_codes(i)))
            if (allocated(error)) return
        end do
        call check(error, sf_map_gai_error(OS_EAI_BADFLAGS), SF_EAI_BADFLAGS, "EAI_BADFLAGS")
        if (allocated(error)) return
        call check(error, sf_map_gai_error(0_c_int), SF_OK, "0 is success")
    end subroutine test_gai_table_maps_back

    subroutine test_gai_message_format(error)
        !! Resolver errors have kind `SF_KIND_GAI` and a message with the name.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_error_type) :: err

        call sf_raise_gai(err, OS_EAI_NONAME, "getaddrinfo for 'example.invalid'")
        call check(error, error_text(err), &
                   "getaddrinfo for 'example.invalid': Name or service not known (EAI_NONAME)")
        if (allocated(error)) return
        call check(error, err%code, SF_EAI_NONAME, "code")
        if (allocated(error)) return
        call check(error, err%kind, SF_KIND_GAI, "kind")
        if (allocated(error)) return
        call check(error, err%sys_code, int(OS_EAI_NONAME), "sys_code")
    end subroutine test_gai_message_format

    subroutine test_unknown_codes(error)
        !! 0 maps to `SF_OK`; codes outside the table map to `SF_EUNKNOWN`.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        call check(error, sf_map_os_error(0_c_int), SF_OK, "0 is success")
        if (allocated(error)) return
        call check(error, sf_map_os_error(987654_c_int), SF_EUNKNOWN, "unknown OS code")
        if (allocated(error)) return
        call check(error, socket_error_name(-1), "EUNKNOWN", "negative portable code")
        if (allocated(error)) return
        call check(error, socket_error_name(SF_LAST_CODE + 1), "EUNKNOWN", "portable code past the end")
    end subroutine test_unknown_codes

    subroutine test_message_format(error)
        !! OS errors carry the context, the description and the code name.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_error_type) :: err

        call sf_raise_os(err, OS_ECONNREFUSED, "connect to 127.0.0.1:9")
        call check(error, error_text(err), "connect to 127.0.0.1:9: Connection refused (ECONNREFUSED)")
        if (allocated(error)) return
        call check(error, err%code, SF_ECONNREFUSED, "code")
        if (allocated(error)) return
        call check(error, err%kind, SF_KIND_OS, "kind")
        if (allocated(error)) return
        call check(error, err%sys_code, int(OS_ECONNREFUSED), "sys_code")
        if (allocated(error)) return

        call sf_raise_os(err, 987654_c_int, "recv")
        call check(error, error_text(err), "recv: OS error 987654")
        if (allocated(error)) return
        call check(error, err%code, SF_EUNKNOWN, "unknown code")
    end subroutine test_message_format

    subroutine test_predicates(error)
        !! `ok`, `is_timeout`, `is_would_block` and `is_closed`.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_error_type) :: err
        type(socket_type) :: s
        integer :: nsent

        call check(error, err%ok(), "a fresh error status is ok")
        if (allocated(error)) return

        call sf_raise_os(err, OS_ETIMEDOUT, "connect")
        call check(error, err%is_timeout(), "ETIMEDOUT is a timeout")
        if (allocated(error)) return
        call check(error, .not. err%ok(), "ETIMEDOUT is not ok")
        if (allocated(error)) return

        err = socket_error_type(code=SF_EWOULDBLOCK, kind=SF_KIND_OS)
        call check(error, err%is_would_block(), "EWOULDBLOCK")
        if (allocated(error)) return

        call s%send("x", nsent, err=err)
        call check(error, err%is_closed(), "send on a never-opened socket: "//error_text(err))
        if (allocated(error)) return
        call check(error, err%code, SF_ECLOSED, "code for a closed socket")
        if (allocated(error)) return
        call check(error, contains_text(error_text(err), "socket is closed"), error_text(err))
    end subroutine test_predicates

end module test_errors
