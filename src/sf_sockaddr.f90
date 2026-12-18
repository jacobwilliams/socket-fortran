module sf_sockaddr
    !! Socket addresses (`sockaddr_type`), numeric IPv4/IPv6 text conversion
    !! (`inet_pton`, `inet_ntop`) and byte-order helpers (`htons` and friends).
    !!
    !! A `sockaddr_type` holds the bytes of an OS `sockaddr_in`,
    !! `sockaddr_in6` or `sockaddr_un`, encoded field by field in Fortran. Ports and IPv4
    !! addresses are written byte by byte in network order, so no C helper or
    !! endianness check is needed for them. The only layout difference between
    !! the supported OSes is the header: BSD systems start with a length byte
    !! (`SOCKADDR_HAS_LEN`), the others with a 16-bit family.
    !!
    !! Host names are not resolved here: only numeric addresses are accepted.
    !! Name resolution (`getaddrinfo`) is in `sf_resolver`.

    use iso_c_binding, only: c_int
    use sf_kinds, only: int8, int16, int32, int64
    use sf_platform, only: AF_UNSPEC, AF_UNIX, AF_INET, AF_INET6, SOCKADDR_HAS_LEN, SUN_PATH_SIZE, SF_HAS_ABSTRACT_UNIX
    use sf_errors, only: socket_error_type, sf_raise, SF_EINVAL, SF_EAFNOSUPPORT, SF_KIND_INVALID_ARG

    implicit none

    private

    ! layout of the C structures (checked against the headers by `pixi run abi-check`)
    integer, parameter, public :: SOCKADDR_STORAGE_SIZE = 128 !! `sizeof(struct sockaddr_storage)`
    integer, parameter, public :: SOCKADDR_IN_SIZE = 16 !! `sizeof(struct sockaddr_in)`
    integer, parameter, public :: SOCKADDR_IN6_SIZE = 28 !! `sizeof(struct sockaddr_in6)`
    integer, parameter, public :: OFFSET_SIN_PORT = 2 !! `offsetof(struct sockaddr_in, sin_port)`
    integer, parameter, public :: OFFSET_SIN_ADDR = 4 !! `offsetof(struct sockaddr_in, sin_addr)`
    integer, parameter, public :: OFFSET_SIN6_PORT = 2 !! `offsetof(struct sockaddr_in6, sin6_port)`
    integer, parameter, public :: OFFSET_SIN6_FLOWINFO = 4 !! `offsetof(struct sockaddr_in6, sin6_flowinfo)`
    integer, parameter, public :: OFFSET_SIN6_ADDR = 8 !! `offsetof(struct sockaddr_in6, sin6_addr)`
    integer, parameter, public :: OFFSET_SIN6_SCOPE_ID = 24 !! `offsetof(struct sockaddr_in6, sin6_scope_id)`
    integer, parameter, public :: OFFSET_SUN_PATH = 2 !! `offsetof(struct sockaddr_un, sun_path)`
    integer, parameter, public :: SOCKADDR_UN_SIZE = OFFSET_SUN_PATH + SUN_PATH_SIZE !! `sizeof(struct sockaddr_un)`

    integer, parameter :: MAX_FLOWINFO = 1048575 !! largest IPv6 flow label (20 bits)
    logical, parameter :: HOST_IS_LITTLE_ENDIAN = transfer(1_int32, 0_int8) == 1_int8 !! byte order of this machine

    type, public :: sockaddr_type
        !! A socket address (IPv4, IPv6 or Unix-domain), stored as the
        !! encoded OS `sockaddr` bytes. A plain value type: safe to copy and
        !! compare with `==`. An unset address has `len == 0`.
        integer(int8) :: raw(SOCKADDR_STORAGE_SIZE) = 0_int8 !! encoded OS `sockaddr` (sized like `sockaddr_storage`)
        integer(c_int) :: len = 0 !! number of meaningful bytes in `raw`
    contains
        procedure :: family => sockaddr_family !! address family, e.g. `AF_INET`
        procedure :: port => sockaddr_port !! port number
        procedure :: host => sockaddr_host !! numeric host address as text
        procedure :: flowinfo => sockaddr_flowinfo !! IPv6 flow information
        procedure :: scope_id => sockaddr_scope_id !! IPv6 scope (interface) id
        procedure :: path => sockaddr_path !! Unix-domain socket path
        procedure :: to_string => sockaddr_to_string !! `host:port` or `[host]:port`
        procedure, private :: equals => sockaddr_equals !! true if both addresses are the same
        generic :: operator(==) => equals !! compare two addresses
    end type sockaddr_type

    public :: make_sockaddr
    public :: make_unix_sockaddr
    public :: inet_pton
    public :: inet_ntop
    public :: htons
    public :: ntohs
    public :: htonl
    public :: ntohl
    public :: sf_sockaddr_set_family

contains

    ! ------------------------------------------------------------------
    ! byte helpers
    ! ------------------------------------------------------------------

    elemental function to_byte(value) result(byte)
        !! The byte with unsigned value `value` (0-255), as a signed `int8`.
        integer, intent(in) :: value !! unsigned byte value, 0-255
        integer(int8) :: byte !! the same bits as an `int8`

        if (value > 127) then
            byte = int(value - 256, int8)
        else
            byte = int(value, int8)
        end if
    end function to_byte

    elemental function ubyte(byte) result(value)
        !! The unsigned value (0-255) of a byte stored as a signed `int8`.
        integer(int8), intent(in) :: byte !! the byte
        integer :: value !! its unsigned value, 0-255

        value = iand(int(byte), 255)
    end function ubyte

    pure subroutine put_be(raw, offset, nbytes, value)
        !! Store `value` as an unsigned big-endian (network order) integer of
        !! `nbytes` bytes at the 0-based byte `offset` of `raw`.
        integer(int8), intent(inout) :: raw(:) !! the buffer
        integer, intent(in) :: offset !! 0-based byte offset, as in C `offsetof`
        integer, intent(in) :: nbytes !! field size in bytes (2 or 4)
        integer(int64), intent(in) :: value !! the unsigned value to store

        integer :: i

        do i = 1, nbytes
            raw(offset + i) = to_byte(int(iand(shiftr(value, 8 * (nbytes - i)), 255_int64)))
        end do
    end subroutine put_be

    pure function get_be(raw, offset, nbytes) result(value)
        !! Read an unsigned big-endian (network order) integer of `nbytes`
        !! bytes at the 0-based byte `offset` of `raw`.
        integer(int8), intent(in) :: raw(:) !! the buffer
        integer, intent(in) :: offset !! 0-based byte offset, as in C `offsetof`
        integer, intent(in) :: nbytes !! field size in bytes (2 or 4)
        integer(int64) :: value !! the unsigned value

        integer :: i

        value = 0
        do i = 1, nbytes
            value = ior(shiftl(value, 8), int(ubyte(raw(offset + i)), int64))
        end do
    end function get_be

    pure subroutine put_native32(raw, offset, value)
        !! Store `value` as an unsigned 32-bit integer in host byte order at
        !! the 0-based byte `offset` of `raw` (used for `sin6_scope_id`).
        integer(int8), intent(inout) :: raw(:) !! the buffer
        integer, intent(in) :: offset !! 0-based byte offset
        integer(int64), intent(in) :: value !! the unsigned value to store (0 to 2**32-1)

        integer(int64) :: low32

        ! reinterpret the unsigned 32-bit value as a signed int32 with the same bits
        low32 = iand(value, 4294967295_int64)
        if (low32 > 2147483647_int64) low32 = low32 - 4294967296_int64
        raw(offset + 1:offset + 4) = transfer(int(low32, int32), raw(1:4))
    end subroutine put_native32

    pure function get_native32(raw, offset) result(value)
        !! Read an unsigned 32-bit integer in host byte order at the 0-based
        !! byte `offset` of `raw`.
        integer(int8), intent(in) :: raw(:) !! the buffer
        integer, intent(in) :: offset !! 0-based byte offset
        integer(int64) :: value !! the unsigned value

        value = iand(int(transfer(raw(offset + 1:offset + 4), 0_int32), int64), 4294967295_int64)
    end function get_native32

    pure subroutine sf_sockaddr_set_family(addr, family, length)
        !! Write the header (length byte on BSD, then family) of an encoded
        !! address and set `addr%len`. The rest of `raw` is not touched.
        type(sockaddr_type), intent(inout) :: addr !! the address to modify
        integer, intent(in) :: family !! address family, e.g. `AF_INET`
        integer, intent(in) :: length !! size of the encoded structure in bytes

        if (SOCKADDR_HAS_LEN) then
            addr%raw(1) = to_byte(length)
            addr%raw(2) = to_byte(family)
        else
            addr%raw(1:2) = transfer(int(family, int16), addr%raw(1:2))
        end if
        addr%len = int(length, c_int)
    end subroutine sf_sockaddr_set_family

    ! ------------------------------------------------------------------
    ! sockaddr_type
    ! ------------------------------------------------------------------

    pure function sockaddr_family(me) result(family)
        !! The address family (`AF_INET`, `AF_INET6`, ...), or `AF_UNSPEC`
        !! for an unset address.
        class(sockaddr_type), intent(in) :: me !! the address
        integer :: family !! the address family

        if (me%len < 2) then
            family = AF_UNSPEC
        else if (SOCKADDR_HAS_LEN) then
            family = ubyte(me%raw(2))
        else
            family = iand(int(transfer(me%raw(1:2), 0_int16)), 65535)
        end if
    end function sockaddr_family

    pure function sockaddr_port(me) result(port)
        !! The port number, or 0 if the address is not IPv4 or IPv6.
        class(sockaddr_type), intent(in) :: me !! the address
        integer :: port !! the port, 0-65535

        select case (me%family())
        case (AF_INET)
            port = int(get_be(me%raw, OFFSET_SIN_PORT, 2))
        case (AF_INET6)
            port = int(get_be(me%raw, OFFSET_SIN6_PORT, 2))
        case default
            port = 0
        end select
    end function sockaddr_port

    pure function sockaddr_flowinfo(me) result(flowinfo)
        !! The IPv6 flow information (0 for other families).
        class(sockaddr_type), intent(in) :: me !! the address
        integer :: flowinfo !! the flow label, 0 to 2**20-1

        if (me%family() == AF_INET6) then
            flowinfo = int(iand(get_be(me%raw, OFFSET_SIN6_FLOWINFO, 4), int(MAX_FLOWINFO, int64)))
        else
            flowinfo = 0
        end if
    end function sockaddr_flowinfo

    pure function sockaddr_scope_id(me) result(scope_id)
        !! The IPv6 scope id, i.e. the interface index of a link-local
        !! address (0 for other families or when unset).
        class(sockaddr_type), intent(in) :: me !! the address
        integer(int64) :: scope_id !! the scope id, 0 to 2**32-1

        if (me%family() == AF_INET6) then
            scope_id = get_native32(me%raw, OFFSET_SIN6_SCOPE_ID)
        else
            scope_id = 0
        end if
    end function sockaddr_scope_id

    pure function sockaddr_path(me) result(path)
        !! The path of a Unix-domain address (Python's `AF_UNIX` address
        !! string). A Linux abstract name starts with `achar(0)`. Empty for
        !! an unnamed socket (e.g. an unbound client) or another family.
        !! Elsewhere the path ends at the first NUL: macOS reports an unnamed
        !! socket (from `socketpair`) with a path of NULs.
        class(sockaddr_type), intent(in) :: me !! the address
        character(len=:), allocatable :: path !! the path

        integer :: n
        integer :: i

        path = ""
        if (me%family() /= AF_UNIX) return
        n = min(int(me%len), SOCKADDR_UN_SIZE) - OFFSET_SUN_PATH
        if (n <= 0) return
        if (me%raw(OFFSET_SUN_PATH + 1) /= 0_int8 .or. .not. SF_HAS_ABSTRACT_UNIX) then
            ! a file name: up to the first NUL
            do i = 1, n
                if (me%raw(OFFSET_SUN_PATH + i) == 0_int8) then
                    n = i - 1
                    exit
                end if
            end do
        end if
        path = repeat(" ", n)
        do i = 1, n
            path(i:i) = achar(ubyte(me%raw(OFFSET_SUN_PATH + i)))
        end do
    end function sockaddr_path

    pure function sockaddr_host(me) result(host)
        !! The numeric host address as text: `"127.0.0.1"`, `"::1"`, or
        !! `"fe80::1%3"` for an IPv6 address with a scope id. Empty for an
        !! unset address or another family (see `path` for Unix addresses).
        class(sockaddr_type), intent(in) :: me !! the address
        character(len=:), allocatable :: host !! the address text

        character(len=20) :: scope

        select case (me%family())
        case (AF_INET)
            host = format_ipv4(me%raw(OFFSET_SIN_ADDR + 1:OFFSET_SIN_ADDR + 4))
        case (AF_INET6)
            host = format_ipv6(me%raw(OFFSET_SIN6_ADDR + 1:OFFSET_SIN6_ADDR + 16))
            if (me%scope_id() /= 0) then
                write (scope, "(i0)") me%scope_id()
                host = host//"%"//trim(scope)
            end if
        case default
            host = ""
        end select
    end function sockaddr_host

    pure function sockaddr_to_string(me) result(text)
        !! The address as `host:port` (IPv4) or `[host]:port` (IPv6), e.g.
        !! `"127.0.0.1:80"` or `"[::1]:80"`; a Unix address gives its path,
        !! `@name` for a Linux abstract name, or `"(unnamed)"`. An unset
        !! address gives `"(unset)"`; another family gives `"(family N)"`.
        class(sockaddr_type), intent(in) :: me !! the address
        character(len=:), allocatable :: text !! the formatted address

        character(len=12) :: number

        write (number, "(i0)") me%port()
        select case (me%family())
        case (AF_INET)
            text = me%host()//":"//trim(number)
        case (AF_INET6)
            text = "["//me%host()//"]:"//trim(number)
        case (AF_UNIX)
            text = me%path()
            if (len(text) == 0) then
                text = "(unnamed)"
            else if (text(1:1) == achar(0)) then
                text = "@"//text(2:)
            end if
        case (AF_UNSPEC)
            text = "(unset)"
        case default
            write (number, "(i0)") me%family()
            text = "(family "//trim(number)//")"
        end select
    end function sockaddr_to_string

    pure function sockaddr_equals(me, other) result(same)
        !! True if both addresses have the same family, host, port and (for
        !! IPv6) scope id. Bytes the OS may leave undefined are ignored.
        class(sockaddr_type), intent(in) :: me !! the first address
        class(sockaddr_type), intent(in) :: other !! the second address
        logical :: same !! true if the addresses are equal

        same = .false.
        if (me%family() /= other%family()) return
        select case (me%family())
        case (AF_INET)
            same = all(me%raw(OFFSET_SIN_PORT + 1:OFFSET_SIN_ADDR + 4) == &
                       other%raw(OFFSET_SIN_PORT + 1:OFFSET_SIN_ADDR + 4))
        case (AF_INET6)
            same = all(me%raw(OFFSET_SIN6_PORT + 1:SOCKADDR_IN6_SIZE) == other%raw(OFFSET_SIN6_PORT + 1:SOCKADDR_IN6_SIZE))
        case (AF_UNIX)
            same = me%path() == other%path()
            if (same) same = len(me%path()) == len(other%path())
        case default
            if (me%len == other%len) same = all(me%raw(1:me%len) == other%raw(1:other%len))
        end select
    end function sockaddr_equals

    subroutine make_sockaddr(addr, host, port, family, flowinfo, scope_id, err)
        !! Build a socket address from a numeric host and a port (Python's
        !! `(host, port)` and `(host, port, flowinfo, scope_id)` tuples).
        !!
        !! `host` is a numeric IPv4 address (`"127.0.0.1"`), a numeric IPv6
        !! address (`"::1"`, `"fe80::1%3"` with a numeric scope id), or `""`
        !! for the wildcard address (`0.0.0.0`, or `::` when `family` is
        !! `AF_INET6`). Leading and trailing blanks are ignored. Host names
        !! are not resolved.
        type(sockaddr_type), intent(out) :: addr !! the new address
        character(len=*), intent(in) :: host !! numeric host address, or `""` for any address
        integer, intent(in) :: port !! port number, 0-65535
        integer, intent(in), optional :: family !! `AF_INET`, `AF_INET6` or `AF_UNSPEC` (default: from `host`)
        integer, intent(in), optional :: flowinfo !! IPv6 flow information, 0 to 2**20-1 (default 0)
        integer(int64), intent(in), optional :: scope_id !! IPv6 scope id; overrides a `%scope` in `host`
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        character(len=:), allocatable :: text
        character(len=:), allocatable :: scope_text
        integer :: want
        integer :: percent
        integer :: flow
        integer(int64) :: scope
        integer(int8) :: bytes(16)
        logical :: ok

        want = AF_UNSPEC
        if (present(family)) want = family
        flow = 0
        if (present(flowinfo)) flow = flowinfo

        if (port < 0) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "port must be 0-65535")
            return
        else if (port > 65535) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "port must be 0-65535")
            return
        end if
        if (want /= AF_UNSPEC) then
            if (want /= AF_INET) then
                if (want /= AF_INET6) then
                    call sf_raise(err, SF_EAFNOSUPPORT, SF_KIND_INVALID_ARG, &
                                  "address family must be AF_INET or AF_INET6")
                    return
                end if
            end if
        end if

        text = trim(adjustl(host))
        if (len(text) == 0) then
            ! wildcard address
            if (want == AF_INET6) then
                text = "::"
            else
                text = "0.0.0.0"
            end if
        end if

        if (index(text, ":") == 0) then
            ! IPv4
            if (want == AF_INET6) then
                call sf_raise(err, SF_EAFNOSUPPORT, SF_KIND_INVALID_ARG, &
                              "an IPv4 address was given for an IPv6 socket: '"//text//"'")
                return
            end if
            call parse_ipv4(text, bytes(1:4), ok)
            if (.not. ok) then
                call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "not a numeric IPv4 or IPv6 address: '"//text//"'")
                return
            end if
            call sf_sockaddr_set_family(addr, AF_INET, SOCKADDR_IN_SIZE)
            call put_be(addr%raw, OFFSET_SIN_PORT, 2, int(port, int64))
            addr%raw(OFFSET_SIN_ADDR + 1:OFFSET_SIN_ADDR + 4) = bytes(1:4)
            return
        end if

        ! IPv6, with an optional numeric %scope suffix
        if (want == AF_INET) then
            call sf_raise(err, SF_EAFNOSUPPORT, SF_KIND_INVALID_ARG, &
                          "an IPv6 address was given for an IPv4 socket: '"//text//"'")
            return
        end if
        scope = 0
        percent = index(text, "%")
        if (percent > 0) then
            scope_text = text(percent + 1:)
            text = text(1:percent - 1)
            call parse_unsigned(scope_text, scope, ok)
            if (.not. ok) then
                call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, &
                              "IPv6 scope must be a numeric interface index: '"//scope_text//"'")
                return
            end if
        end if
        if (present(scope_id)) scope = scope_id
        if (scope < 0) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "IPv6 scope id must be 0 to 2**32-1")
            return
        else if (scope > 4294967295_int64) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "IPv6 scope id must be 0 to 2**32-1")
            return
        end if
        if (flow < 0) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "IPv6 flowinfo must be 0 to 2**20-1")
            return
        else if (flow > MAX_FLOWINFO) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "IPv6 flowinfo must be 0 to 2**20-1")
            return
        end if
        call parse_ipv6(text, bytes, ok)
        if (.not. ok) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "not a numeric IPv4 or IPv6 address: '"//text//"'")
            return
        end if
        call sf_sockaddr_set_family(addr, AF_INET6, SOCKADDR_IN6_SIZE)
        call put_be(addr%raw, OFFSET_SIN6_PORT, 2, int(port, int64))
        call put_be(addr%raw, OFFSET_SIN6_FLOWINFO, 4, int(flow, int64))
        addr%raw(OFFSET_SIN6_ADDR + 1:OFFSET_SIN6_ADDR + 16) = bytes
        call put_native32(addr%raw, OFFSET_SIN6_SCOPE_ID, scope)
    end subroutine make_sockaddr

    subroutine make_unix_sockaddr(addr, path, err)
        !! Build a Unix-domain socket address (Python's `AF_UNIX` address
        !! string). `path` is a file system path, used as given (no blanks
        !! are trimmed). On Linux, a name starting with `achar(0)` is in the
        !! abstract namespace: no file is created.
        !!
        !! A path must leave room for its terminating NUL: at most
        !! `SUN_PATH_SIZE - 1` characters (107 on Linux and Windows, 103 on
        !! macOS and FreeBSD); an abstract name may use all `SUN_PATH_SIZE`.
        type(sockaddr_type), intent(out) :: addr !! the new address
        character(len=*), intent(in) :: path !! socket path, or `achar(0)//name` for an abstract name (Linux)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer :: i
        integer :: limit
        logical :: abstract

        if (len(path) == 0) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "Unix socket path must not be empty")
            return
        end if
        abstract = path(1:1) == achar(0)
        if (abstract) then
            if (.not. SF_HAS_ABSTRACT_UNIX) then
                call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, &
                              "abstract Unix socket names (starting with NUL) are Linux only")
                return
            end if
            limit = SUN_PATH_SIZE
        else
            if (index(path, achar(0)) > 0) then
                call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "Unix socket path must not contain NUL")
                return
            end if
            limit = SUN_PATH_SIZE - 1
        end if
        if (len(path) > limit) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "Unix socket path is too long (more than "// &
                          trim(int_text(limit))//" characters): "//path)
            return
        end if
        do i = 1, len(path)
            addr%raw(OFFSET_SUN_PATH + i) = to_byte(iachar(path(i:i)))
        end do
        if (abstract) then
            ! the length says where an abstract name ends: no NUL
            call sf_sockaddr_set_family(addr, AF_UNIX, OFFSET_SUN_PATH + len(path))
        else
            call sf_sockaddr_set_family(addr, AF_UNIX, OFFSET_SUN_PATH + len(path) + 1)
        end if
    end subroutine make_unix_sockaddr

    pure function int_text(value) result(text)
        !! An integer as text.
        integer, intent(in) :: value !! the integer
        character(len=12) :: text !! its decimal digits, left-adjusted

        write (text, "(i0)") value
    end function int_text

    ! ------------------------------------------------------------------
    ! numeric address text <-> bytes
    ! ------------------------------------------------------------------

    pure function is_digit(ch) result(yes)
        !! True if `ch` is a decimal digit.
        character(len=1), intent(in) :: ch !! the character
        logical :: yes !! true for `0`-`9`

        yes = lge(ch, "0")
        if (yes) yes = lle(ch, "9")
    end function is_digit

    pure function hex_value(ch) result(value)
        !! The value of a hexadecimal digit, or -1 if `ch` is not one.
        character(len=1), intent(in) :: ch !! the character
        integer :: value !! 0-15, or -1

        value = index("0123456789abcdef", ch) - 1
        if (value < 0) value = index("0123456789ABCDEF", ch) - 1
    end function hex_value

    pure subroutine parse_unsigned(text, value, ok)
        !! Parse a non-empty string of decimal digits (at most 10).
        character(len=*), intent(in) :: text !! the digits
        integer(int64), intent(out) :: value !! the value
        logical, intent(out) :: ok !! false if `text` is not a valid number

        integer :: i

        value = 0
        ok = .false.
        if (len(text) == 0) return
        if (len(text) > 10) return
        do i = 1, len(text)
            if (.not. is_digit(text(i:i))) return
            value = 10 * value + (iachar(text(i:i)) - iachar("0"))
        end do
        ok = .true.
    end subroutine parse_unsigned

    pure subroutine parse_ipv4(text, bytes, ok)
        !! Parse dotted-decimal IPv4 text (`"192.0.2.1"`) like `inet_pton`:
        !! exactly four decimal parts of 0-255, without leading zeros.
        character(len=*), intent(in) :: text !! the address text
        integer(int8), intent(out) :: bytes(4) !! the address in network order
        logical, intent(out) :: ok !! false if `text` is not a valid IPv4 address

        integer :: part
        integer :: start
        integer :: finish
        integer(int64) :: value
        logical :: good

        ok = .false.
        bytes = 0
        start = 1
        do part = 1, 4
            if (part < 4) then
                finish = index(text(start:), ".")
                if (finish == 0) return
                finish = start + finish - 2
            else
                finish = len(text)
            end if
            if (finish < start) return
            if (finish - start > 2) return
            if (finish > start) then
                if (text(start:start) == "0") return ! leading zero
            end if
            call parse_unsigned(text(start:finish), value, good)
            if (.not. good) return
            if (value > 255) return
            bytes(part) = to_byte(int(value))
            start = finish + 2
        end do
        ok = .true.
    end subroutine parse_ipv4

    pure subroutine parse_groups(text, words, count, allow_ipv4, ok)
        !! Parse colon-separated groups of 1-4 hex digits (one side of an
        !! IPv6 `::`). If `allow_ipv4`, the last group may be a dotted IPv4
        !! address, which counts as two groups. An empty `text` has no groups.
        character(len=*), intent(in) :: text !! the groups
        integer, intent(out) :: words(8) !! the 16-bit values, in order
        integer, intent(out) :: count !! number of 16-bit words parsed
        logical, intent(in) :: allow_ipv4 !! true if the last group may be IPv4
        logical, intent(out) :: ok !! false if `text` is malformed

        integer :: start
        integer :: finish
        integer :: i
        integer :: digit
        integer(int8) :: v4(4)
        logical :: last
        logical :: good

        words = 0
        count = 0
        ok = .false.
        if (len(text) == 0) then
            ok = .true.
            return
        end if
        start = 1
        do
            finish = index(text(start:), ":")
            last = finish == 0
            if (last) then
                finish = len(text)
            else
                finish = start + finish - 2
            end if
            if (finish < start) return ! empty group
            if (last) then
                if (index(text(start:finish), ".") > 0) then
                    if (.not. allow_ipv4) return
                    if (count > 6) return
                    call parse_ipv4(text(start:finish), v4, good)
                    if (.not. good) return
                    words(count + 1) = 256 * ubyte(v4(1)) + ubyte(v4(2))
                    words(count + 2) = 256 * ubyte(v4(3)) + ubyte(v4(4))
                    count = count + 2
                    exit
                end if
            end if
            if (finish - start > 3) return
            if (count >= 8) return
            count = count + 1
            do i = start, finish
                digit = hex_value(text(i:i))
                if (digit < 0) return
                words(count) = 16 * words(count) + digit
            end do
            if (last) exit
            start = finish + 2
        end do
        ok = .true.
    end subroutine parse_groups

    pure subroutine parse_ipv6(text, bytes, ok)
        !! Parse IPv6 text like `inet_pton` (RFC 4291 section 2.2): eight
        !! groups of hex digits, at most one `::`, and an optional dotted IPv4
        !! tail. A `%scope` suffix is not accepted here.
        character(len=*), intent(in) :: text !! the address text
        integer(int8), intent(out) :: bytes(16) !! the address in network order
        logical, intent(out) :: ok !! false if `text` is not a valid IPv6 address

        integer :: head_words(8)
        integer :: tail_words(8)
        integer :: words(8)
        integer :: nhead
        integer :: ntail
        integer :: gap
        integer :: i
        logical :: good

        ok = .false.
        bytes = 0
        words = 0
        gap = index(text, "::")
        if (gap == 0) then
            call parse_groups(text, words, nhead, .true., good)
            if (.not. good) return
            if (nhead /= 8) return
        else
            if (index(text(gap + 2:), "::") > 0) return ! more than one "::"
            if (gap + 2 <= len(text)) then
                if (text(gap + 2:gap + 2) == ":") return ! ":::"
            end if
            call parse_groups(text(1:gap - 1), head_words, nhead, .false., good)
            if (.not. good) return
            call parse_groups(text(gap + 2:), tail_words, ntail, .true., good)
            if (.not. good) return
            if (nhead + ntail > 7) return
            words(1:nhead) = head_words(1:nhead)
            words(9 - ntail:8) = tail_words(1:ntail)
        end if
        do i = 1, 8
            bytes(2 * i - 1) = to_byte(words(i) / 256)
            bytes(2 * i) = to_byte(mod(words(i), 256))
        end do
        ok = .true.
    end subroutine parse_ipv6

    pure function format_ipv4(bytes) result(text)
        !! Dotted-decimal text of an IPv4 address.
        integer(int8), intent(in) :: bytes(4) !! the address in network order
        character(len=:), allocatable :: text !! e.g. `"192.0.2.1"`

        character(len=15) :: buffer

        write (buffer, "(i0, 3('.', i0))") ubyte(bytes)
        text = trim(buffer)
    end function format_ipv4

    pure function format_ipv6(bytes) result(text)
        !! Text of an IPv6 address in the RFC 5952 canonical form: lowercase
        !! hex without leading zeros, the longest run of two or more zero
        !! groups (the first, on a tie) written as `::`, and IPv4-mapped
        !! addresses as `::ffff:a.b.c.d`.
        integer(int8), intent(in) :: bytes(16) !! the address in network order
        character(len=:), allocatable :: text !! e.g. `"2001:db8::1"`

        integer :: words(8)
        integer :: i
        integer :: best_start
        integer :: best_len
        integer :: run_start
        integer :: run_len
        character(len=4) :: hex

        do i = 1, 8
            words(i) = 256 * ubyte(bytes(2 * i - 1)) + ubyte(bytes(2 * i))
        end do

        if (all(words(1:5) == 0)) then
            if (words(6) == 65535) then
                text = "::ffff:"//format_ipv4(bytes(13:16))
                return
            end if
        end if

        ! longest run of zero words (length >= 2), first one on a tie
        best_start = 0
        best_len = 0
        run_len = 0
        run_start = 0
        do i = 1, 8
            if (words(i) == 0) then
                if (run_len == 0) run_start = i
                run_len = run_len + 1
                if (run_len > best_len) then
                    best_len = run_len
                    best_start = run_start
                end if
            else
                run_len = 0
            end if
        end do
        if (best_len < 2) best_start = 0

        text = ""
        i = 1
        do while (i <= 8)
            if (i == best_start) then
                text = text//"::"
                i = i + best_len
                cycle
            end if
            if (len(text) > 0) then
                if (text(len(text):len(text)) /= ":") text = text//":"
            end if
            write (hex, "(z0)") words(i)
            text = text//to_lower(trim(hex))
            i = i + 1
        end do
    end function format_ipv6

    pure function to_lower(text) result(lower)
        !! Lowercase version of an ASCII string.
        character(len=*), intent(in) :: text !! the input
        character(len=len(text)) :: lower !! the input with A-Z mapped to a-z

        integer :: i
        integer :: code

        lower = text
        do i = 1, len(text)
            code = iachar(text(i:i))
            if (code >= iachar("A")) then
                if (code <= iachar("Z")) lower(i:i) = achar(code + 32)
            end if
        end do
    end function to_lower

    subroutine inet_pton(family, ip_string, packed, err)
        !! Convert a numeric IP address from text to its packed bytes
        !! (Python `socket.inet_pton`). The bytes are in network order: 4 for
        !! `AF_INET`, 16 for `AF_INET6`.
        integer, intent(in) :: family !! `AF_INET` or `AF_INET6`
        character(len=*), intent(in) :: ip_string !! the address text, e.g. `"192.0.2.1"` or `"2001:db8::1"`
        integer(int8), allocatable, intent(out) :: packed(:) !! the address bytes in network order
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(int8) :: bytes(16)
        logical :: ok

        if (family == AF_INET) then
            call parse_ipv4(ip_string, bytes(1:4), ok)
            if (ok) then
                packed = bytes(1:4)
                return
            end if
        else if (family == AF_INET6) then
            call parse_ipv6(ip_string, bytes, ok)
            if (ok) then
                packed = bytes
                return
            end if
        else
            allocate (packed(0))
            call sf_raise(err, SF_EAFNOSUPPORT, SF_KIND_INVALID_ARG, "inet_pton: family must be AF_INET or AF_INET6")
            return
        end if
        allocate (packed(0))
        call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "inet_pton: illegal IP address string: '"//ip_string//"'")
    end subroutine inet_pton

    subroutine inet_ntop(family, packed, ip_string, err)
        !! Convert packed address bytes to text (Python `socket.inet_ntop`).
        !! IPv6 text is in the RFC 5952 canonical form.
        integer, intent(in) :: family !! `AF_INET` or `AF_INET6`
        integer(int8), intent(in) :: packed(:) !! the address bytes in network order (4 or 16)
        character(len=:), allocatable, intent(out) :: ip_string !! the address text
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        ip_string = ""
        if (family == AF_INET) then
            if (size(packed) /= 4) then
                call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "inet_ntop: an IPv4 address must be 4 bytes")
                return
            end if
            ip_string = format_ipv4(packed)
        else if (family == AF_INET6) then
            if (size(packed) /= 16) then
                call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "inet_ntop: an IPv6 address must be 16 bytes")
                return
            end if
            ip_string = format_ipv6(packed)
        else
            call sf_raise(err, SF_EAFNOSUPPORT, SF_KIND_INVALID_ARG, "inet_ntop: family must be AF_INET or AF_INET6")
        end if
    end subroutine inet_ntop

    ! ------------------------------------------------------------------
    ! byte order
    ! ------------------------------------------------------------------

    elemental function htons(x) result(y)
        !! Convert a 16-bit unsigned value from host to network byte order
        !! (Python `socket.htons`). Only the low 16 bits of `x` are used.
        integer, intent(in) :: x !! value in host byte order, 0-65535
        integer :: y !! the value with its bytes in network order

        y = iand(x, 65535)
        if (HOST_IS_LITTLE_ENDIAN) y = ior(shiftl(iand(y, 255), 8), shiftr(y, 8))
    end function htons

    elemental function ntohs(x) result(y)
        !! Convert a 16-bit unsigned value from network to host byte order
        !! (Python `socket.ntohs`). Only the low 16 bits of `x` are used.
        integer, intent(in) :: x !! value in network byte order, 0-65535
        integer :: y !! the value in host byte order

        y = htons(x)
    end function ntohs

    elemental function htonl(x) result(y)
        !! Convert a 32-bit unsigned value from host to network byte order
        !! (Python `socket.htonl`). Only the low 32 bits of `x` are used.
        integer(int64), intent(in) :: x !! value in host byte order, 0 to 2**32-1
        integer(int64) :: y !! the value with its bytes in network order

        integer :: i

        y = iand(x, 4294967295_int64)
        if (HOST_IS_LITTLE_ENDIAN) then
            y = 0
            do i = 0, 3
                y = ior(y, shiftl(iand(shiftr(x, 8 * i), 255_int64), 8 * (3 - i)))
            end do
        end if
    end function htonl

    elemental function ntohl(x) result(y)
        !! Convert a 32-bit unsigned value from network to host byte order
        !! (Python `socket.ntohl`). Only the low 32 bits of `x` are used.
        integer(int64), intent(in) :: x !! value in network byte order, 0 to 2**32-1
        integer(int64) :: y !! the value in host byte order

        y = htonl(x)
    end function ntohl

end module sf_sockaddr
