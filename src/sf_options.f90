module sf_options
    !! Socket option values that are C structures, and network interface
    !! names: `linger_type` (`SO_LINGER`), the multicast membership requests
    !! (`struct ip_mreq`, `struct ipv6_mreq`), and Python's
    !! `socket.if_nametoindex` / `socket.if_indextoname`.
    !!
    !! The structures are built as bytes in Fortran, like `sockaddr_type`,
    !! and passed with the byte form of `setsockopt`. Their layouts are
    !! checked against the C headers by `pixi run abi-check`.

    use iso_c_binding, only: c_int, c_short, c_char, c_int64_t
    use sf_kinds, only: int8, int16, int32, int64
    use sf_platform, only: SF_IS_WINDOWS, AF_INET, AF_INET6, IF_NAMESIZE, c_linger_type
    use sf_c_api, only: sf_os_if_nametoindex, sf_os_if_indextoname
    use sf_errors, only: socket_error_type, sf_raise, sf_raise_os, sf_forward, SF_EINVAL, SF_KIND_INVALID_ARG
    use sf_cstrings, only: sf_c_string, sf_from_c_buffer
    use sf_sockaddr, only: inet_pton

    implicit none

    private

    integer, parameter, public :: SIZEOF_IP_MREQ = 8 !! `sizeof(struct ip_mreq)`: group and interface IPv4 addresses
    integer, parameter, public :: SIZEOF_IPV6_MREQ = 20 !! `sizeof(struct ipv6_mreq)`: group address and interface index
    integer, parameter, public :: OFFSET_IPV6MR_INTERFACE = 16 !! `offsetof(struct ipv6_mreq, ipv6mr_interface)`

    type, public :: linger_type
        !! The value of the `SO_LINGER` option (C `struct linger`): whether
        !! `close` waits for unsent data, and for how long.
        logical :: enabled = .false. !! true: `close` waits up to `seconds` (0: reset the connection at once)
        integer :: seconds = 0 !! linger time in seconds (at most 65535 on Windows)
    end type linger_type

    public :: if_nametoindex
    public :: if_indextoname
    public :: make_ip_mreq
    public :: make_ipv6_mreq
    public :: sf_interface_index
    public :: sf_pack_linger
    public :: sf_unpack_linger

contains

    function if_nametoindex(name, err) result(index)
        !! The index of the network interface called `name` (Python
        !! `socket.if_nametoindex`), e.g. `"lo"` on Linux, `"lo0"` on macOS,
        !! `"loopback_0"` on Windows. Interface indexes are what IPv6 uses as
        !! scope ids and multicast interfaces.
        character(len=*), intent(in) :: name !! the interface name
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`
        integer :: index !! the interface index (0 on error)

        integer(c_int64_t) :: found
        integer(c_int) :: rc

        index = 0
        call sf_os_if_nametoindex(sf_c_string(name), found, rc)
        if (rc /= 0) then
            call sf_raise_os(err, rc, "if_nametoindex")
            return
        end if
        if (found == 0) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "if_nametoindex: no interface named '"//name//"'")
            return
        end if
        index = int(found)
    end function if_nametoindex

    function if_indextoname(index, err) result(name)
        !! The name of the network interface with index `index` (Python
        !! `socket.if_indextoname`).
        integer, intent(in) :: index !! the interface index, 1 or more
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`
        character(len=:), allocatable :: name !! the interface name (empty on error)

        character(kind=c_char, len=IF_NAMESIZE + 1) :: buffer
        integer(c_int) :: rc
        logical :: found

        name = ""
        if (index <= 0) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "if_indextoname: the index must be positive")
            return
        end if
        call sf_os_if_indextoname(int(index, c_int64_t), buffer, found, rc)
        if (rc /= 0) then
            call sf_raise_os(err, rc, "if_indextoname")
            return
        end if
        if (.not. found) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "if_indextoname: no interface with index "// &
                          trim(int_text(index)))
            return
        end if
        name = sf_from_c_buffer(buffer)
    end function if_indextoname

    subroutine sf_interface_index(iface, index, err)
        !! An interface given as text: `""` (0: let the OS choose), a number,
        !! or a name looked up with `if_nametoindex`.
        character(len=*), intent(in) :: iface !! the interface name or index, or `""`
        integer, intent(out) :: index !! the index, 0 for `""`
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        character(len=:), allocatable :: text
        integer :: ios

        index = 0
        text = trim(adjustl(iface))
        if (len(text) == 0) return
        if (verify(text, "0123456789") == 0) then
            read (text, *, iostat=ios) index
            if (ios /= 0) then
                index = 0
                call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "interface index out of range: "//text)
            end if
            return
        end if
        index = if_nametoindex(text, err)
    end subroutine sf_interface_index

    subroutine make_ip_mreq(mreq, group, iface, err)
        !! The bytes of a `struct ip_mreq`, the value of `IP_ADD_MEMBERSHIP`
        !! and `IP_DROP_MEMBERSHIP` (Python
        !! `struct.pack("4s4s", inet_aton(group), inet_aton(interface))`).
        integer(int8), allocatable, intent(out) :: mreq(:) !! the request (`SIZEOF_IP_MREQ` bytes)
        character(len=*), intent(in) :: group !! numeric IPv4 multicast group, e.g. `"239.255.0.1"`
        character(len=*), intent(in), optional :: iface !! numeric IPv4 address of the local interface (default: any)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(int8), allocatable :: packed(:)
        type(socket_error_type) :: local
        character(len=:), allocatable :: local_address

        allocate (mreq(SIZEOF_IP_MREQ))
        mreq = 0_int8
        call inet_pton(AF_INET, trim(adjustl(group)), packed, local)
        if (.not. local%ok()) then
            call sf_forward(err, local)
            return
        end if
        mreq(1:4) = packed
        local_address = ""
        if (present(iface)) local_address = trim(adjustl(iface))
        if (len(local_address) > 0) then
            call inet_pton(AF_INET, local_address, packed, local)
            if (.not. local%ok()) then
                call sf_forward(err, local)
                return
            end if
            mreq(5:8) = packed
        end if
    end subroutine make_ip_mreq

    subroutine make_ipv6_mreq(mreq, group, iface, err)
        !! The bytes of a `struct ipv6_mreq`, the value of `IPV6_JOIN_GROUP`
        !! and `IPV6_LEAVE_GROUP` (Python
        !! `struct.pack("16sI", inet_pton(AF_INET6, group), index)`).
        integer(int8), allocatable, intent(out) :: mreq(:) !! the request (`SIZEOF_IPV6_MREQ` bytes)
        character(len=*), intent(in) :: group !! numeric IPv6 multicast group, e.g. `"ff02::1:3"`
        integer, intent(in), optional :: iface !! interface index (default 0: let the OS choose)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(int8), allocatable :: packed(:)
        type(socket_error_type) :: local
        integer :: index

        allocate (mreq(SIZEOF_IPV6_MREQ))
        mreq = 0_int8
        index = 0
        if (present(iface)) index = iface
        if (index < 0) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "interface index must not be negative")
            return
        end if
        call inet_pton(AF_INET6, trim(adjustl(group)), packed, local)
        if (.not. local%ok()) then
            call sf_forward(err, local)
            return
        end if
        mreq(1:16) = packed
        ! `unsigned int` (Windows `ULONG`) in host byte order
        mreq(OFFSET_IPV6MR_INTERFACE + 1:OFFSET_IPV6MR_INTERFACE + 4) = transfer(int(index, int32), mreq(1:4))
    end subroutine make_ipv6_mreq

    subroutine sf_pack_linger(value, bytes, ok)
        !! The bytes of the OS `struct linger` for `value`.
        type(linger_type), intent(in) :: value !! the linger setting
        integer(int8), allocatable, intent(out) :: bytes(:) !! the C structure's bytes
        logical, intent(out) :: ok !! false if `seconds` is out of range for this OS

        type(c_linger_type) :: c_value
        integer(int8) :: mold(1)

        ok = value%seconds >= 0
        if (SF_IS_WINDOWS) then
            if (ok) ok = value%seconds <= 65535
        end if
        if (.not. ok) then
            allocate (bytes(0))
            return
        end if
        if (SF_IS_WINDOWS) then
            ! `u_short` fields: store the unsigned value's low 16 bits
            c_value%l_onoff = int(merge(1, 0, value%enabled), kind(c_value%l_onoff))
            c_value%l_linger = int(to_signed16(value%seconds), kind(c_value%l_linger))
        else
            c_value%l_onoff = int(merge(1, 0, value%enabled), kind(c_value%l_onoff))
            c_value%l_linger = int(value%seconds, kind(c_value%l_linger))
        end if
        mold = 0_int8
        bytes = transfer(c_value, mold)
    end subroutine sf_pack_linger

    function sf_unpack_linger(bytes) result(value)
        !! The linger setting held in the bytes of an OS `struct linger`.
        integer(int8), intent(in) :: bytes(:) !! the C structure's bytes
        type(linger_type) :: value !! the linger setting

        type(c_linger_type) :: c_value

        c_value = transfer(bytes, c_value)
        value%enabled = c_value%l_onoff /= 0
        ! `u_short` on Windows: undo the sign of values above 32767
        value%seconds = int(c_value%l_linger)
        if (value%seconds < 0) value%seconds = value%seconds + 65536
    end function sf_unpack_linger

    pure function to_signed16(value) result(word)
        !! The 16-bit word with the unsigned value `value` (0-65535).
        integer, intent(in) :: value !! the unsigned value
        integer(int16) :: word !! the same bits as a signed 16-bit integer

        if (value > 32767) then
            word = int(value - 65536, int16)
        else
            word = int(value, int16)
        end if
    end function to_signed16

    pure function int_text(value) result(text)
        !! An integer as text.
        integer, intent(in) :: value !! the integer
        character(len=12) :: text !! its decimal digits, left-adjusted

        write (text, "(i0)") value
    end function int_text

end module sf_options
