module test_util
    !! Helpers shared by the socket-fortran test suites.

    use socket_fortran

    implicit none

    private

    public :: error_text
    public :: ipv6_loopback_available
    public :: contains_text

contains

    function error_text(err) result(text)
        !! The message of `err`, or an empty string if it has none.
        type(socket_error_type), intent(in) :: err !! the error status
        character(len=:), allocatable :: text !! the message text

        if (allocated(err%message)) then
            text = err%message
        else
            text = ""
        end if
    end function error_text

    function contains_text(text, part) result(found)
        !! True if `part` occurs in `text`.
        character(len=*), intent(in) :: text !! the text to search
        character(len=*), intent(in) :: part !! the text to look for
        logical :: found !! true if `part` is in `text`

        found = index(text, part) > 0
    end function contains_text

    function ipv6_loopback_available() result(available)
        !! True if an IPv6 socket can be bound to `::1` on this machine
        !! (CI containers sometimes have IPv6 disabled).
        logical :: available !! true if IPv6 loopback works

        type(socket_type) :: s
        type(socket_error_type) :: err

        available = .false.
        call socket(s, AF_INET6, SOCK_DGRAM, err=err)
        if (.not. err%ok()) return
        call s%bind("::1", 0, err=err)
        available = err%ok()
        call s%close()
    end function ipv6_loopback_available

end module test_util
