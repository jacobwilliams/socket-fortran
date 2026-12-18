module sf_bytes
    !! Network byte order (big-endian) conversion of numbers to and from
    !! bytes, for binary protocols (like Python's `struct` module with the
    !! `"!"` prefix).
    !!
    !! `pack_network(x)` turns an `int16`, `int32`, `int64`, `real32` or
    !! `real64` scalar or rank-1 array into its bytes in network order.
    !! `call unpack_network(bytes, x)` does the reverse; for an array, the
    !! size of `x` says how many values to read. Reals are IEEE 754, the
    !! format of every supported platform.
    !!
    !! Unsigned wire values: a `uint32` above 2147483647 reads as a negative
    !! `int32`; read it into an `int64` from 8 bytes, or add `2_int64**32`.
    !!
    !! Arrays are converted one value at a time into allocatable results, so
    !! large arrays need no stack temporaries (ifx puts those on the 1 MiB
    !! Windows stack; plan.md F26).

    use sf_kinds, only: int8, int16, int32, int64, real32, real64
    use sf_errors, only: socket_error_type, sf_raise, SF_EINVAL, SF_KIND_INVALID_ARG

    implicit none

    private

    interface pack_network
        !! The bytes of a number or an array of numbers in network byte
        !! order (big-endian).
        module procedure :: pack_int16, pack_int16_array
        module procedure :: pack_int32, pack_int32_array
        module procedure :: pack_int64, pack_int64_array
        module procedure :: pack_real32, pack_real32_array
        module procedure :: pack_real64, pack_real64_array
    end interface pack_network

    interface unpack_network
        !! Read a number, or an array of numbers, from bytes in network byte
        !! order (big-endian).
        module procedure :: unpack_int16, unpack_int16_array
        module procedure :: unpack_int32, unpack_int32_array
        module procedure :: unpack_int64, unpack_int64_array
        module procedure :: unpack_real32, unpack_real32_array
        module procedure :: unpack_real64, unpack_real64_array
    end interface unpack_network

    public :: pack_network
    public :: unpack_network

contains

    pure function host_is_little_endian() result(little)
        !! True if this machine stores numbers least significant byte first.
        logical :: little !! true on x86-64 and arm64

        little = transfer(1_int16, 0_int8) == 1_int8
    end function host_is_little_endian

    pure subroutine swap_groups(bytes, width)
        !! Convert between host and network byte order in place: on a
        !! little-endian host, reverse each group of `width` bytes.
        integer(int8), intent(inout) :: bytes(:) !! whole groups of `width` bytes
        integer, intent(in) :: width !! bytes per value

        integer :: i

        if (.not. host_is_little_endian()) return
        do i = 0, size(bytes) / width - 1
            bytes(i * width + 1:(i + 1) * width) = bytes((i + 1) * width:i * width + 1:-1)
        end do
    end subroutine swap_groups

    subroutine take_bytes(bytes, nbytes, raw, ok, err)
        !! Copy the first `nbytes` of `bytes` into `raw` in host byte order,
        !! or report `SF_EINVAL` if there are fewer.
        integer(int8), intent(in) :: bytes(:) !! the data in network byte order
        integer, intent(in) :: nbytes !! number of bytes needed (a multiple of `width`)
        integer(int8), allocatable, intent(out) :: raw(:) !! the bytes, groups reversed on a little-endian host
        logical, intent(out) :: ok !! true if there were enough bytes
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        character(len=24) :: need
        character(len=24) :: got

        ok = size(bytes) >= nbytes
        if (.not. ok) then
            allocate (raw(0))
            write (need, "(i0)") nbytes
            write (got, "(i0)") size(bytes)
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, &
                          "unpack_network: need "//trim(need)//" bytes, got "//trim(got))
            return
        end if
        raw = bytes(1:nbytes)
    end subroutine take_bytes

    ! ------------------------------------------------------------------
    ! pack_network
    ! ------------------------------------------------------------------

    pure function pack_int16(value) result(bytes)
        !! The 2 bytes of an `int16` in network byte order.
        integer(int16), intent(in) :: value !! the number
        integer(int8) :: bytes(2) !! its bytes, most significant first

        bytes = transfer(value, bytes)
        call swap_groups(bytes, 2)
    end function pack_int16

    pure function pack_int16_array(values) result(bytes)
        !! The bytes of an `int16` array in network byte order, 2 per value.
        integer(int16), intent(in) :: values(:) !! the numbers
        integer(int8), allocatable :: bytes(:) !! their bytes, each most significant first

        integer :: i

        allocate (bytes(2 * size(values)))
        do i = 1, size(values)
            bytes(2 * i - 1:2 * i) = pack_int16(values(i))
        end do
    end function pack_int16_array

    pure function pack_int32(value) result(bytes)
        !! The 4 bytes of an `int32` in network byte order.
        integer(int32), intent(in) :: value !! the number
        integer(int8) :: bytes(4) !! its bytes, most significant first

        bytes = transfer(value, bytes)
        call swap_groups(bytes, 4)
    end function pack_int32

    pure function pack_int32_array(values) result(bytes)
        !! The bytes of an `int32` array in network byte order, 4 per value.
        integer(int32), intent(in) :: values(:) !! the numbers
        integer(int8), allocatable :: bytes(:) !! their bytes, each most significant first

        integer :: i

        allocate (bytes(4 * size(values)))
        do i = 1, size(values)
            bytes(4 * i - 3:4 * i) = pack_int32(values(i))
        end do
    end function pack_int32_array

    pure function pack_int64(value) result(bytes)
        !! The 8 bytes of an `int64` in network byte order.
        integer(int64), intent(in) :: value !! the number
        integer(int8) :: bytes(8) !! its bytes, most significant first

        bytes = transfer(value, bytes)
        call swap_groups(bytes, 8)
    end function pack_int64

    pure function pack_int64_array(values) result(bytes)
        !! The bytes of an `int64` array in network byte order, 8 per value.
        integer(int64), intent(in) :: values(:) !! the numbers
        integer(int8), allocatable :: bytes(:) !! their bytes, each most significant first

        integer :: i

        allocate (bytes(8 * size(values)))
        do i = 1, size(values)
            bytes(8 * i - 7:8 * i) = pack_int64(values(i))
        end do
    end function pack_int64_array

    pure function pack_real32(value) result(bytes)
        !! The 4 bytes of a `real32` (IEEE single) in network byte order.
        real(real32), intent(in) :: value !! the number
        integer(int8) :: bytes(4) !! its bytes, sign and exponent first

        bytes = transfer(value, bytes)
        call swap_groups(bytes, 4)
    end function pack_real32

    pure function pack_real32_array(values) result(bytes)
        !! The bytes of a `real32` array in network byte order, 4 per value.
        real(real32), intent(in) :: values(:) !! the numbers
        integer(int8), allocatable :: bytes(:) !! their bytes, each sign and exponent first

        integer :: i

        allocate (bytes(4 * size(values)))
        do i = 1, size(values)
            bytes(4 * i - 3:4 * i) = pack_real32(values(i))
        end do
    end function pack_real32_array

    pure function pack_real64(value) result(bytes)
        !! The 8 bytes of a `real64` (IEEE double) in network byte order.
        real(real64), intent(in) :: value !! the number
        integer(int8) :: bytes(8) !! its bytes, sign and exponent first

        bytes = transfer(value, bytes)
        call swap_groups(bytes, 8)
    end function pack_real64

    pure function pack_real64_array(values) result(bytes)
        !! The bytes of a `real64` array in network byte order, 8 per value.
        real(real64), intent(in) :: values(:) !! the numbers
        integer(int8), allocatable :: bytes(:) !! their bytes, each sign and exponent first

        integer :: i

        allocate (bytes(8 * size(values)))
        do i = 1, size(values)
            bytes(8 * i - 7:8 * i) = pack_real64(values(i))
        end do
    end function pack_real64_array

    ! ------------------------------------------------------------------
    ! unpack_network
    ! ------------------------------------------------------------------

    subroutine unpack_int16(bytes, value, err)
        !! Read an `int16` from the first 2 bytes of `bytes` (network order).
        integer(int8), intent(in) :: bytes(:) !! the data; extra bytes are ignored
        integer(int16), intent(out) :: value !! the number (0 on error)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(int8), allocatable :: raw(:)
        logical :: ok

        value = 0
        call take_bytes(bytes, 2, raw, ok, err)
        if (.not. ok) return
        call swap_groups(raw, 2)
        value = transfer(raw, value)
    end subroutine unpack_int16

    subroutine unpack_int16_array(bytes, values, err)
        !! Read `size(values)` `int16` values from `bytes` (network order).
        integer(int8), intent(in) :: bytes(:) !! the data, 2 bytes per value; extra bytes are ignored
        integer(int16), intent(out) :: values(:) !! the numbers (0 on error)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(int8), allocatable :: raw(:)
        logical :: ok
        integer :: i

        values = 0
        call take_bytes(bytes, 2 * size(values), raw, ok, err)
        if (.not. ok) return
        call swap_groups(raw, 2)
        do i = 1, size(values)
            values(i) = transfer(raw(2 * i - 1:2 * i), values(i))
        end do
    end subroutine unpack_int16_array

    subroutine unpack_int32(bytes, value, err)
        !! Read an `int32` from the first 4 bytes of `bytes` (network order).
        integer(int8), intent(in) :: bytes(:) !! the data; extra bytes are ignored
        integer(int32), intent(out) :: value !! the number (0 on error)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(int8), allocatable :: raw(:)
        logical :: ok

        value = 0
        call take_bytes(bytes, 4, raw, ok, err)
        if (.not. ok) return
        call swap_groups(raw, 4)
        value = transfer(raw, value)
    end subroutine unpack_int32

    subroutine unpack_int32_array(bytes, values, err)
        !! Read `size(values)` `int32` values from `bytes` (network order).
        integer(int8), intent(in) :: bytes(:) !! the data, 4 bytes per value; extra bytes are ignored
        integer(int32), intent(out) :: values(:) !! the numbers (0 on error)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(int8), allocatable :: raw(:)
        logical :: ok
        integer :: i

        values = 0
        call take_bytes(bytes, 4 * size(values), raw, ok, err)
        if (.not. ok) return
        call swap_groups(raw, 4)
        do i = 1, size(values)
            values(i) = transfer(raw(4 * i - 3:4 * i), values(i))
        end do
    end subroutine unpack_int32_array

    subroutine unpack_int64(bytes, value, err)
        !! Read an `int64` from the first 8 bytes of `bytes` (network order).
        integer(int8), intent(in) :: bytes(:) !! the data; extra bytes are ignored
        integer(int64), intent(out) :: value !! the number (0 on error)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(int8), allocatable :: raw(:)
        logical :: ok

        value = 0
        call take_bytes(bytes, 8, raw, ok, err)
        if (.not. ok) return
        call swap_groups(raw, 8)
        value = transfer(raw, value)
    end subroutine unpack_int64

    subroutine unpack_int64_array(bytes, values, err)
        !! Read `size(values)` `int64` values from `bytes` (network order).
        integer(int8), intent(in) :: bytes(:) !! the data, 8 bytes per value; extra bytes are ignored
        integer(int64), intent(out) :: values(:) !! the numbers (0 on error)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(int8), allocatable :: raw(:)
        logical :: ok
        integer :: i

        values = 0
        call take_bytes(bytes, 8 * size(values), raw, ok, err)
        if (.not. ok) return
        call swap_groups(raw, 8)
        do i = 1, size(values)
            values(i) = transfer(raw(8 * i - 7:8 * i), values(i))
        end do
    end subroutine unpack_int64_array

    subroutine unpack_real32(bytes, value, err)
        !! Read a `real32` from the first 4 bytes of `bytes` (network order).
        integer(int8), intent(in) :: bytes(:) !! the data; extra bytes are ignored
        real(real32), intent(out) :: value !! the number (0 on error)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(int8), allocatable :: raw(:)
        logical :: ok

        value = 0.0_real32
        call take_bytes(bytes, 4, raw, ok, err)
        if (.not. ok) return
        call swap_groups(raw, 4)
        value = transfer(raw, value)
    end subroutine unpack_real32

    subroutine unpack_real32_array(bytes, values, err)
        !! Read `size(values)` `real32` values from `bytes` (network order).
        integer(int8), intent(in) :: bytes(:) !! the data, 4 bytes per value; extra bytes are ignored
        real(real32), intent(out) :: values(:) !! the numbers (0 on error)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(int8), allocatable :: raw(:)
        logical :: ok
        integer :: i

        values = 0.0_real32
        call take_bytes(bytes, 4 * size(values), raw, ok, err)
        if (.not. ok) return
        call swap_groups(raw, 4)
        do i = 1, size(values)
            values(i) = transfer(raw(4 * i - 3:4 * i), values(i))
        end do
    end subroutine unpack_real32_array

    subroutine unpack_real64(bytes, value, err)
        !! Read a `real64` from the first 8 bytes of `bytes` (network order).
        integer(int8), intent(in) :: bytes(:) !! the data; extra bytes are ignored
        real(real64), intent(out) :: value !! the number (0 on error)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(int8), allocatable :: raw(:)
        logical :: ok

        value = 0.0_real64
        call take_bytes(bytes, 8, raw, ok, err)
        if (.not. ok) return
        call swap_groups(raw, 8)
        value = transfer(raw, value)
    end subroutine unpack_real64

    subroutine unpack_real64_array(bytes, values, err)
        !! Read `size(values)` `real64` values from `bytes` (network order).
        integer(int8), intent(in) :: bytes(:) !! the data, 8 bytes per value; extra bytes are ignored
        real(real64), intent(out) :: values(:) !! the numbers (0 on error)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(int8), allocatable :: raw(:)
        logical :: ok
        integer :: i

        values = 0.0_real64
        call take_bytes(bytes, 8 * size(values), raw, ok, err)
        if (.not. ok) return
        call swap_groups(raw, 8)
        do i = 1, size(values)
            values(i) = transfer(raw(8 * i - 7:8 * i), values(i))
        end do
    end subroutine unpack_real64_array

end module sf_bytes
