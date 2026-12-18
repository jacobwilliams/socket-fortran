module sf_resolver
    !! Name resolution: `getaddrinfo`, `getnameinfo`, `gethostname`,
    !! `getfqdn` and `gethostbyname` (Python's module-level functions of the
    !! same names).
    !!
    !! The C result lists are copied into Fortran-owned `addrinfo_type`
    !! values and freed at once, so callers never handle C memory. The
    !! `struct addrinfo` layout differs between platforms; the platform
    !! tables define it (`c_addrinfo_type`).

    use iso_c_binding, only: c_int, c_char, c_int8_t, c_ptr, c_null_ptr, c_loc, c_associated, c_f_pointer
    use sf_platform, only: c_addrinfo_type, AF_UNSPEC, AF_INET, AF_INET6, SOCK_STREAM, SOCK_DGRAM, AI_CANONNAME, &
                           NI_MAXHOST, NI_MAXSERV, NI_NAMEREQD, OS_EAI_SYSTEM
    use sf_c_api, only: sf_os_getaddrinfo, sf_os_freeaddrinfo, sf_os_getnameinfo, sf_os_gethostname
    use sf_cstrings, only: sf_c_string, sf_from_c_buffer, sf_from_c_ptr
    use sf_errors, only: socket_error_type, sf_raise, sf_raise_os, sf_raise_gai, sf_forward, SF_EINVAL, &
                         SF_EAFNOSUPPORT, SF_EAI_NONAME, SF_KIND_INVALID_ARG, SF_KIND_GAI
    use sf_sockaddr, only: sockaddr_type, make_sockaddr, SOCKADDR_STORAGE_SIZE

    implicit none

    private

    integer, parameter :: HOST_NAME_BUFFER = 257 !! `gethostname` buffer: 255 characters (POSIX maximum), NUL, spare

    type, public :: addrinfo_type
        !! One `getaddrinfo` result (one element of Python's result list).
        !! A Fortran-owned copy: safe to keep after the call.
        integer :: family = 0 !! address family, e.g. `AF_INET6`
        integer :: socktype = 0 !! socket type, e.g. `SOCK_STREAM`
        integer :: proto = 0 !! protocol number, e.g. `IPPROTO_TCP`
        character(len=:), allocatable :: canonname !! canonical host name (only with `AI_CANONNAME`, else empty)
        type(sockaddr_type) :: addr !! the resolved address, with the port set
    end type addrinfo_type

    interface getaddrinfo
        !! Resolve a host and a service or port to socket addresses (Python
        !! `socket.getaddrinfo`).
        module procedure getaddrinfo_service
        module procedure getaddrinfo_port
    end interface getaddrinfo

    public :: getaddrinfo
    public :: getnameinfo
    public :: gethostname
    public :: getfqdn
    public :: gethostbyname
    public :: sf_resolve_address

contains

    subroutine getaddrinfo_service(results, host, service, family, socktype, proto, flags, err)
        !! Resolve `host` and `service` to socket addresses (Python
        !! `socket.getaddrinfo(host, port, family, type, proto, flags)`).
        !!
        !! `host` is a host name or a numeric address; `""` means none (Python
        !! `None`): the loopback address, or the wildcard address with
        !! `AI_PASSIVE`. `service` is a service name such as `"http"` or a
        !! port number such as `"8080"`; `""` means none (port 0). Results come
        !! in the order the OS prefers. A failure is reported with
        !! `SF_KIND_GAI` and an `SF_EAI_*` code.
        type(addrinfo_type), allocatable, intent(out) :: results(:) !! the resolved addresses (empty on error)
        character(len=*), intent(in) :: host !! host name or numeric address, or `""`
        character(len=*), intent(in) :: service !! service name or port number, or `""`
        integer, intent(in), optional :: family !! wanted family: `AF_INET`, `AF_INET6` or `AF_UNSPEC` (default: any)
        integer, intent(in), optional :: socktype !! wanted socket type, e.g. `SOCK_STREAM` (default 0: any)
        integer, intent(in), optional :: proto !! wanted protocol, e.g. `IPPROTO_TCP` (default 0: any)
        integer, intent(in), optional :: flags !! `AI_*` flags, combined with `ior` (default 0)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        type(c_addrinfo_type) :: hints
        type(c_addrinfo_type), pointer :: node
        character(kind=c_char, len=:), allocatable, target :: c_host
        character(kind=c_char, len=:), allocatable, target :: c_service
        character(len=:), allocatable :: host_text
        character(len=:), allocatable :: service_text
        character(len=:), allocatable :: context
        type(c_ptr) :: host_ptr
        type(c_ptr) :: service_ptr
        type(c_ptr) :: list
        type(c_ptr) :: cursor
        integer(c_int) :: rc
        integer(c_int) :: system_rc
        integer :: count
        integer :: i

        allocate (results(0))
        hints%ai_family = AF_UNSPEC
        if (present(family)) hints%ai_family = int(family, c_int)
        if (present(socktype)) hints%ai_socktype = int(socktype, c_int)
        if (present(proto)) hints%ai_protocol = int(proto, c_int)
        if (present(flags)) hints%ai_flags = int(flags, c_int)

        host_text = trim(adjustl(host))
        service_text = trim(adjustl(service))
        host_ptr = c_null_ptr
        if (len(host_text) > 0) then
            c_host = sf_c_string(host_text)
            host_ptr = c_loc(c_host)
        end if
        service_ptr = c_null_ptr
        if (len(service_text) > 0) then
            c_service = sf_c_string(service_text)
            service_ptr = c_loc(c_service)
        end if

        call sf_os_getaddrinfo(host_ptr, service_ptr, hints, list, rc, system_rc)
        if (rc /= 0) then
            context = "getaddrinfo for '"//host_text//"'"
            if (len(service_text) > 0) context = context//" service '"//service_text//"'"
            call raise_resolver_error(err, rc, system_rc, context)
            return
        end if

        count = 0
        cursor = list
        do while (c_associated(cursor))
            call c_f_pointer(cursor, node)
            count = count + 1
            cursor = node%ai_next
        end do

        deallocate (results)
        allocate (results(count))
        cursor = list
        do i = 1, count
            call c_f_pointer(cursor, node)
            call copy_result(node, results(i))
            cursor = node%ai_next
        end do
        call sf_os_freeaddrinfo(list)
    end subroutine getaddrinfo_service

    subroutine getaddrinfo_port(results, host, port, family, socktype, proto, flags, err)
        !! Resolve `host` and a numeric `port` to socket addresses (Python
        !! `socket.getaddrinfo(host, port, ...)` with an integer port). See
        !! the `service` form for the details.
        type(addrinfo_type), allocatable, intent(out) :: results(:) !! the resolved addresses (empty on error)
        character(len=*), intent(in) :: host !! host name or numeric address, or `""`
        integer, intent(in) :: port !! port number, 0-65535
        integer, intent(in), optional :: family !! wanted family: `AF_INET`, `AF_INET6` or `AF_UNSPEC` (default: any)
        integer, intent(in), optional :: socktype !! wanted socket type, e.g. `SOCK_STREAM` (default 0: any)
        integer, intent(in), optional :: proto !! wanted protocol, e.g. `IPPROTO_TCP` (default 0: any)
        integer, intent(in), optional :: flags !! `AI_*` flags, combined with `ior` (default 0)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        character(len=12) :: port_text

        if (port < 0) then
            allocate (results(0))
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "getaddrinfo: port must be 0-65535")
            return
        else if (port > 65535) then
            allocate (results(0))
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "getaddrinfo: port must be 0-65535")
            return
        end if
        write (port_text, "(i0)") port
        call getaddrinfo_service(results, host, trim(port_text), family, socktype, proto, flags, err)
    end subroutine getaddrinfo_port

    subroutine copy_result(node, result)
        !! Copy one C `addrinfo` node into a Fortran `addrinfo_type`.
        type(c_addrinfo_type), intent(in) :: node !! the C node
        type(addrinfo_type), intent(out) :: result !! the Fortran copy

        integer(c_int8_t), pointer :: bytes(:)
        integer :: n

        result%family = node%ai_family
        result%socktype = node%ai_socktype
        result%proto = node%ai_protocol
        result%canonname = sf_from_c_ptr(node%ai_canonname, int(NI_MAXHOST))
        if (.not. c_associated(node%ai_addr)) return
        n = min(int(node%ai_addrlen), SOCKADDR_STORAGE_SIZE)
        if (n <= 0) return
        call c_f_pointer(node%ai_addr, bytes, [n])
        result%addr%raw(1:n) = bytes
        result%addr%len = int(n, c_int)
    end subroutine copy_result

    subroutine raise_resolver_error(err, rc, system_rc, context)
        !! Report a failed `getaddrinfo`/`getnameinfo`. `EAI_SYSTEM` (and a
        !! `SOCKET_ERROR` return on Windows) carries the real cause in the OS
        !! error code, which is reported as an OS error, as Python does.
        type(socket_error_type), intent(out), optional :: err !! receives the error, if present
        integer(c_int), intent(in) :: rc !! the resolver's return code
        integer(c_int), intent(in) :: system_rc !! the OS error code for `EAI_SYSTEM`, else 0
        character(len=*), intent(in) :: context !! what failed

        if (rc == OS_EAI_SYSTEM) then
            if (system_rc /= 0) then
                call sf_raise_os(err, system_rc, context)
                return
            end if
        end if
        call sf_raise_gai(err, rc, context)
    end subroutine raise_resolver_error

    subroutine getnameinfo(addr, host, service, flags, err)
        !! The host and service names of a socket address (Python
        !! `socket.getnameinfo(sockaddr, flags)`). With `NI_NUMERICHOST` and
        !! `NI_NUMERICSERV` no lookup is done; with `NI_NAMEREQD` an address
        !! without a name is an error instead of giving the numeric form.
        type(sockaddr_type), intent(in) :: addr !! the address (IPv4 or IPv6)
        character(len=:), allocatable, intent(out) :: host !! the host name or numeric address
        character(len=:), allocatable, intent(out) :: service !! the service name or numeric port
        integer, intent(in), optional :: flags !! `NI_*` flags, combined with `ior` (default 0)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        character(kind=c_char, len=NI_MAXHOST) :: host_buffer
        character(kind=c_char, len=NI_MAXSERV) :: service_buffer
        integer(c_int) :: rc
        integer(c_int) :: system_rc
        integer(c_int) :: ni_flags

        host = ""
        service = ""
        if (addr%len <= 0) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "getnameinfo: the address is unset")
            return
        end if
        ni_flags = 0
        if (present(flags)) ni_flags = int(flags, c_int)
        call sf_os_getnameinfo(addr%raw, addr%len, host_buffer, service_buffer, ni_flags, rc, system_rc)
        if (rc /= 0) then
            call raise_resolver_error(err, rc, system_rc, "getnameinfo for "//addr%to_string())
            return
        end if
        host = sf_from_c_buffer(host_buffer)
        service = sf_from_c_buffer(service_buffer)
    end subroutine getnameinfo

    function gethostname(err) result(name)
        !! The standard host name of this machine (Python `socket.gethostname()`).
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`
        character(len=:), allocatable :: name !! the host name (empty on error)

        character(kind=c_char, len=HOST_NAME_BUFFER) :: buffer
        integer(c_int) :: rc

        name = ""
        call sf_os_gethostname(buffer, rc)
        if (rc /= 0) then
            call sf_raise_os(err, rc, "gethostname")
            return
        end if
        name = sf_from_c_buffer(buffer)
    end function gethostname

    function getfqdn(name) result(fqdn)
        !! A fully qualified domain name for `name` (Python
        !! `socket.getfqdn(name)`). An empty or absent name, `0.0.0.0` or
        !! `::` means this machine. The first name found by a reverse lookup
        !! of `name`'s addresses that contains a dot is returned; failing
        !! that, the canonical name, any reverse name, or `name` itself.
        !! Never fails. May be slow: it can wait for DNS.
        character(len=*), intent(in), optional :: name !! host name or address (default: this machine)
        character(len=:), allocatable :: fqdn !! the fully qualified name

        type(addrinfo_type), allocatable :: results(:)
        type(socket_error_type) :: local
        character(len=:), allocatable :: reverse
        character(len=:), allocatable :: first_reverse
        character(len=:), allocatable :: service
        integer :: i

        fqdn = ""
        if (present(name)) fqdn = trim(adjustl(name))
        if (fqdn == "0.0.0.0") fqdn = ""
        if (fqdn == "::") fqdn = ""
        if (len(fqdn) == 0) then
            fqdn = gethostname(local)
            if (.not. local%ok()) return
        end if

        call getaddrinfo(results, fqdn, "", socktype=SOCK_STREAM, flags=AI_CANONNAME, err=local)
        if (.not. local%ok()) return

        first_reverse = ""
        do i = 1, size(results)
            call getnameinfo(results(i)%addr, reverse, service, flags=NI_NAMEREQD, err=local)
            if (.not. local%ok()) cycle
            if (index(reverse, ".") > 0) then
                fqdn = reverse
                return
            end if
            if (len(first_reverse) == 0) first_reverse = reverse
        end do
        if (size(results) > 0) then
            if (index(results(1)%canonname, ".") > 0) then
                if (results(1)%canonname /= fqdn) then
                    fqdn = results(1)%canonname
                    return
                end if
            end if
        end if
        if (len(first_reverse) > 0) fqdn = first_reverse
    end function getfqdn

    function gethostbyname(name, err) result(address)
        !! The IPv4 address of a host, as text (Python
        !! `socket.gethostbyname(name)`). IPv4 only; use `getaddrinfo` for
        !! IPv6. `""` gives `0.0.0.0` and `"<broadcast>"` gives
        !! `255.255.255.255`.
        character(len=*), intent(in) :: name !! host name or numeric IPv4 address
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`
        character(len=:), allocatable :: address !! the dotted IPv4 address (empty on error)

        type(sockaddr_type) :: addr
        type(socket_error_type) :: local

        address = ""
        call sf_resolve_address(addr, name, 0, AF_INET, local)
        if (.not. local%ok()) then
            call sf_forward(err, local)
            return
        end if
        address = addr%host()
    end function gethostbyname

    subroutine sf_resolve_address(addr, host, port, family, err)
        !! The address for `host`:`port` in `family`, as `socket.bind`,
        !! `connect` and `sendto` use it (CPython's `setipaddr`): `""` is the
        !! wildcard address, `"<broadcast>"` is `255.255.255.255`, a numeric
        !! address is used as is, and a name is resolved with `getaddrinfo`;
        !! the first result is used.
        type(sockaddr_type), intent(out) :: addr !! the address
        character(len=*), intent(in) :: host !! host name, numeric address, `""` or `"<broadcast>"`
        integer, intent(in) :: port !! port number, 0-65535
        integer, intent(in) :: family !! `AF_INET`, `AF_INET6` or `AF_UNSPEC`
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        type(addrinfo_type), allocatable :: results(:)
        type(socket_error_type) :: local
        character(len=:), allocatable :: text

        text = trim(adjustl(host))
        if (text == "<broadcast>") then
            if (family == AF_INET6) then
                call sf_raise(err, SF_EAFNOSUPPORT, SF_KIND_INVALID_ARG, "'<broadcast>' is an IPv4 address")
                return
            end if
            text = "255.255.255.255"
        end if

        ! numeric address, or "" for the wildcard: no lookup
        call make_sockaddr(addr, text, port, family=family, err=local)
        if (local%ok()) return
        if (local%code /= SF_EINVAL) then
            call sf_forward(err, local)
            return
        end if
        if (port < 0) then
            call sf_forward(err, local)
            return
        else if (port > 65535) then
            call sf_forward(err, local)
            return
        end if

        ! a name (or a numeric IPv6 address with a named scope such as %eth0)
        call getaddrinfo(results, text, "", family=family, socktype=SOCK_DGRAM, err=local)
        if (.not. local%ok()) then
            call sf_forward(err, local)
            return
        end if
        if (size(results) == 0) then
            call sf_raise(err, SF_EAI_NONAME, SF_KIND_GAI, "getaddrinfo for '"//text//"': no addresses")
            return
        end if
        ! set the port: rebuild the numeric address (keeps the IPv6 scope id)
        call make_sockaddr(addr, results(1)%addr%host(), port, family=results(1)%addr%family(), &
                           scope_id=results(1)%addr%scope_id(), err=err)
    end subroutine sf_resolve_address

end module sf_resolver
