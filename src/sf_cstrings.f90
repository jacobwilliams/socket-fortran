module sf_cstrings
    !! Conversions between Fortran strings and NUL-terminated C strings.
    !!
    !! C strings are only read up to a known bound, so a missing terminator
    !! can never make the library read past the end of a buffer.

    use iso_c_binding, only: c_char, c_null_char, c_ptr, c_associated, c_f_pointer

    implicit none

    private

    public :: sf_c_string
    public :: sf_from_c_buffer
    public :: sf_from_c_ptr

contains

    pure function sf_c_string(text) result(c_text)
        !! `text` as a NUL-terminated C string, ready to pass with `c_loc`.
        character(len=*), intent(in) :: text !! the Fortran string (trailing blanks are kept)
        character(kind=c_char, len=:), allocatable :: c_text !! `text` followed by a NUL character

        integer :: i

        allocate (character(kind=c_char, len=len(text) + 1) :: c_text)
        do i = 1, len(text)
            c_text(i:i) = achar(iachar(text(i:i)), kind=c_char)
        end do
        c_text(len(text) + 1:len(text) + 1) = c_null_char
    end function sf_c_string

    pure function sf_from_c_buffer(buffer) result(text)
        !! The text in a C character buffer filled by a C function: everything
        !! before the first NUL, or the whole buffer if it has no NUL.
        character(kind=c_char, len=*), intent(in) :: buffer !! the buffer
        character(len=:), allocatable :: text !! the text before the terminator

        integer :: n
        integer :: i

        n = index(buffer, c_null_char) - 1
        if (n < 0) n = len(buffer)
        allocate (character(len=n) :: text)
        do i = 1, n
            text(i:i) = achar(iachar(buffer(i:i)))
        end do
    end function sf_from_c_buffer

    function sf_from_c_ptr(ptr, max_len) result(text)
        !! The NUL-terminated C string at `ptr`, read up to `max_len`
        !! characters. A null pointer gives an empty string.
        type(c_ptr), intent(in) :: ptr !! address of the C string, or null
        integer, intent(in) :: max_len !! the most characters to read
        character(len=:), allocatable :: text !! the string, without its terminator

        character(kind=c_char), pointer :: chars(:)
        integer :: n
        integer :: i

        text = ""
        if (.not. c_associated(ptr)) return
        if (max_len < 1) return
        ! map at most max_len characters; the scan below stops at the NUL, so
        ! no character after the terminator is ever read
        call c_f_pointer(ptr, chars, [max_len])
        n = 0
        do i = 1, max_len
            if (chars(i) == c_null_char) exit
            n = i
        end do
        text = repeat(" ", n)
        do i = 1, n
            text(i:i) = achar(iachar(chars(i)))
        end do
    end function sf_from_c_ptr

end module sf_cstrings
