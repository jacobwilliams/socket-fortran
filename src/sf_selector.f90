module sf_selector
    !! I/O multiplexing over many sockets (Python's `selectors` module):
    !! register sockets with the events of interest, then `select` waits
    !! until some of them are ready. It uses `poll` on POSIX and `select` on
    !! Windows; there is no limit on the number of sockets.
    !!
    !! Sockets are identified by their OS handle: unregister a socket
    !! before closing it (as Python requires), since a closed socket has no
    !! handle and the OS may give its old handle to a new socket.

    use iso_c_binding, only: c_int
    use sf_kinds, only: dp, int64
    use sf_platform, only: sock_handle_kind, INVALID_HANDLE, OS_EINTR
    use sf_c_api, only: sf_os_wait, sf_os_monotonic, SF_EVENT_READ, SF_EVENT_WRITE
    use sf_errors, only: socket_error_type, sf_raise, sf_raise_os, SF_EINVAL, SF_ECLOSED, &
                         SF_KIND_INVALID_ARG, SF_KIND_CLOSED
    use sf_socket, only: socket_type

    implicit none

    private

    integer, parameter, public :: EVENT_READ = SF_EVENT_READ !! readable, or a connection to accept (Python `EVENT_READ`)
    integer, parameter, public :: EVENT_WRITE = SF_EVENT_WRITE !! writable, or a connect has finished (Python `EVENT_WRITE`)

    real(dp), parameter :: MAX_WAIT = 1.0e6_dp !! longest single wait in seconds (longer waits loop)

    type, public :: selector_key_type
        !! A registered socket (Python `SelectorKey`).
        type(socket_type) :: sock !! a copy of the registered socket (same OS handle)
        integer :: events = 0 !! events of interest: `EVENT_READ`, `EVENT_WRITE` or `ior` of both
        integer :: data = 0 !! the user's value for this socket, e.g. an index into a client table
        integer :: ready = 0 !! events found ready by the last `select` (keys it returned only)
    end type selector_key_type

    type, public :: selector_type
        !! A set of registered sockets (Python `selectors.DefaultSelector`).
        !! Keys are kept in registration order. Copying a selector copies
        !! its keys, not the sockets.
        private
        type(selector_key_type), allocatable :: keys(:) !! registered keys, `1:nkeys` used
        integer :: nkeys = 0 !! number of registered sockets
    contains
        procedure :: register => selector_register !! start watching a socket
        procedure :: unregister => selector_unregister !! stop watching a socket
        procedure :: modify => selector_modify !! change the events or data of a socket
        procedure :: select => selector_select !! wait until some sockets are ready
        procedure :: get_key => selector_get_key !! the key of a registered socket
        procedure :: get_keys => selector_get_keys !! the keys of all registered sockets
        procedure :: count => selector_count !! number of registered sockets
        procedure :: close => selector_close !! unregister every socket (the sockets stay open)
    end type selector_type

contains

    subroutine selector_register(me, sock, events, data, err)
        !! Start watching `sock` for `events` (Python
        !! `selector.register(fileobj, events, data)`).
        class(selector_type), intent(inout) :: me !! the selector
        type(socket_type), intent(in) :: sock !! an open socket, not yet registered
        integer, intent(in) :: events !! `EVENT_READ`, `EVENT_WRITE` or `ior(EVENT_READ, EVENT_WRITE)`
        integer, intent(in), optional :: data !! the user's value returned with the key (default 0)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        type(selector_key_type), allocatable :: grown(:)
        logical :: ok

        call check_socket(sock, "register", ok, err)
        if (.not. ok) return
        call check_events(events, "register", ok, err)
        if (.not. ok) return
        if (find_key(me, sock%fd) > 0) then
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, "register: socket is already registered")
            return
        end if
        if (.not. allocated(me%keys)) allocate (me%keys(16))
        if (me%nkeys == size(me%keys)) then
            allocate (grown(2*size(me%keys)))
            grown(1:me%nkeys) = me%keys(1:me%nkeys)
            call move_alloc(grown, me%keys)
        end if
        me%nkeys = me%nkeys + 1
        me%keys(me%nkeys)%sock = sock
        me%keys(me%nkeys)%events = events
        me%keys(me%nkeys)%data = 0
        if (present(data)) me%keys(me%nkeys)%data = data
        me%keys(me%nkeys)%ready = 0
    end subroutine selector_register

    subroutine selector_unregister(me, sock, err)
        !! Stop watching `sock` (Python `selector.unregister(fileobj)`). Call
        !! this before closing the socket.
        class(selector_type), intent(inout) :: me !! the selector
        type(socket_type), intent(in) :: sock !! a registered socket
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer :: i
        logical :: ok

        call find_registered(me, sock, "unregister", i, ok, err)
        if (.not. ok) return
        me%keys(i:me%nkeys - 1) = me%keys(i + 1:me%nkeys)
        me%nkeys = me%nkeys - 1
    end subroutine selector_unregister

    subroutine selector_modify(me, sock, events, data, err)
        !! Change the events of interest of a registered socket, and its data
        !! if `data` is given (Python `selector.modify(fileobj, events, data)`,
        !! except that an absent `data` keeps the old value).
        class(selector_type), intent(inout) :: me !! the selector
        type(socket_type), intent(in) :: sock !! a registered socket
        integer, intent(in) :: events !! new events: `EVENT_READ`, `EVENT_WRITE` or both
        integer, intent(in), optional :: data !! new user value (default: unchanged)
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer :: i
        logical :: ok

        call check_events(events, "modify", ok, err)
        if (.not. ok) return
        call find_registered(me, sock, "modify", i, ok, err)
        if (.not. ok) return
        me%keys(i)%events = events
        if (present(data)) me%keys(i)%data = data
    end subroutine selector_modify

    subroutine selector_select(me, ready, timeout, err)
        !! Wait until at least one registered socket is ready, or the timeout
        !! expires (Python `selector.select(timeout)`). Each returned key has
        !! `ready` set to the events found ready; an error or hang-up on a
        !! socket counts as both, so the next operation on it reports it.
        !! A signal does not end the wait early.
        !!
        !! With no sockets registered, `select` just sleeps for `timeout`;
        !! without a timeout that would never end, so it is an error.
        class(selector_type), intent(inout) :: me !! the selector
        type(selector_key_type), allocatable, intent(out) :: ready(:) !! the ready keys (size 0 on timeout)
        real(dp), intent(in), optional :: timeout !! seconds; 0 polls, negative or absent waits forever
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer(sock_handle_kind), allocatable :: handles(:)
        integer, allocatable :: events(:)
        integer, allocatable :: revents(:)
        real(dp) :: deadline
        real(dp) :: wait
        integer :: ms
        integer :: nready
        integer :: i
        integer :: j
        integer(c_int) :: rc

        allocate (ready(0))
        wait = -1.0_dp
        if (present(timeout)) wait = timeout
        if (wait < 0.0_dp) then
            if (me%nkeys == 0) then
                call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, &
                              "select: no sockets are registered and there is no timeout")
                return
            end if
            deadline = -1.0_dp
        else
            deadline = sf_os_monotonic() + wait
        end if

        allocate (handles(me%nkeys), events(me%nkeys), revents(me%nkeys))
        do i = 1, me%nkeys
            handles(i) = me%keys(i)%sock%fd
            events(i) = me%keys(i)%events
        end do

        do
            if (deadline < 0.0_dp) then
                ms = -1
            else
                ms = milliseconds(deadline - sf_os_monotonic())
            end if
            call sf_os_wait(handles, events, revents, ms, nready, rc)
            if (rc == OS_EINTR) then
                ! retry with the time left (Python, PEP 475), unless it is up
                if (deadline >= 0.0_dp) then
                    if (sf_os_monotonic() >= deadline) return
                end if
                cycle
            end if
            if (rc /= 0) then
                call sf_raise_os(err, rc, "select")
                return
            end if
            if (nready > 0) exit
            if (deadline >= 0.0_dp) then
                ! a wait longer than MAX_WAIT ends early: wait again
                if (sf_os_monotonic() >= deadline) return
            end if
        end do

        deallocate (ready)
        allocate (ready(count(revents /= 0)))
        j = 0
        do i = 1, me%nkeys
            me%keys(i)%ready = revents(i)
            if (revents(i) /= 0) then
                j = j + 1
                ready(j) = me%keys(i)
            end if
        end do
    end subroutine selector_select

    subroutine selector_get_key(me, sock, key, err)
        !! The key of a registered socket (Python `selector.get_key(fileobj)`).
        class(selector_type), intent(in) :: me !! the selector
        type(socket_type), intent(in) :: sock !! a registered socket
        type(selector_key_type), intent(out) :: key !! its key
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        integer :: i
        logical :: ok

        call find_registered(me, sock, "get_key", i, ok, err)
        if (.not. ok) return
        key = me%keys(i)
    end subroutine selector_get_key

    function selector_get_keys(me) result(keys)
        !! The keys of all registered sockets, in registration order (Python
        !! `selector.get_map().values()`).
        class(selector_type), intent(in) :: me !! the selector
        type(selector_key_type), allocatable :: keys(:) !! the keys

        if (me%nkeys > 0) then
            keys = me%keys(1:me%nkeys)
        else
            allocate (keys(0))
        end if
    end function selector_get_keys

    pure function selector_count(me) result(n)
        !! The number of registered sockets (Python `len(selector.get_map())`).
        class(selector_type), intent(in) :: me !! the selector
        integer :: n !! number of registered sockets

        n = me%nkeys
    end function selector_count

    subroutine selector_close(me)
        !! Unregister every socket (Python `selector.close()`). The sockets
        !! themselves are not closed. The selector can be used again.
        class(selector_type), intent(inout) :: me !! the selector

        if (allocated(me%keys)) deallocate (me%keys)
        me%nkeys = 0
    end subroutine selector_close

    ! ------------------------------------------------------------------
    ! private helpers
    ! ------------------------------------------------------------------

    pure function find_key(me, fd) result(index)
        !! The index of the key with OS handle `fd`, or 0 if none.
        type(selector_type), intent(in) :: me !! the selector
        integer(sock_handle_kind), intent(in) :: fd !! the OS handle
        integer :: index !! the key's index, or 0

        integer :: i

        index = 0
        do i = 1, me%nkeys
            if (me%keys(i)%sock%fd == fd) then
                index = i
                return
            end if
        end do
    end function find_key

    subroutine find_registered(me, sock, context, index, ok, err)
        !! Find the key of a registered socket, or raise an error.
        class(selector_type), intent(in) :: me !! the selector
        type(socket_type), intent(in) :: sock !! the socket
        character(len=*), intent(in) :: context !! the operation, for the error message
        integer, intent(out) :: index !! the key's index (0 on error)
        logical, intent(out) :: ok !! true if the socket is registered
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        index = 0
        call check_socket(sock, context, ok, err)
        if (.not. ok) return
        index = find_key(me, sock%fd)
        if (index == 0) then
            ok = .false.
            call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, context//": socket is not registered")
        end if
    end subroutine find_registered

    subroutine check_socket(sock, context, ok, err)
        !! Raise an error if the socket is closed.
        type(socket_type), intent(in) :: sock !! the socket
        character(len=*), intent(in) :: context !! the operation, for the error message
        logical, intent(out) :: ok !! true if the socket is open
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        ok = sock%fd /= INVALID_HANDLE
        if (.not. ok) call sf_raise(err, SF_ECLOSED, SF_KIND_CLOSED, &
                                    context//": socket is closed (unregister sockets before closing them)")
    end subroutine check_socket

    subroutine check_events(events, context, ok, err)
        !! Raise an error unless `events` is a non-empty set of
        !! `EVENT_READ` and `EVENT_WRITE`.
        integer, intent(in) :: events !! the events
        character(len=*), intent(in) :: context !! the operation, for the error message
        logical, intent(out) :: ok !! true if the events are valid
        type(socket_error_type), intent(out), optional :: err !! error status; if absent, an error calls `error stop`

        ok = events > 0
        if (ok) ok = iand(events, not(ior(EVENT_READ, EVENT_WRITE))) == 0
        if (.not. ok) call sf_raise(err, SF_EINVAL, SF_KIND_INVALID_ARG, &
                                    context//": events must be EVENT_READ, EVENT_WRITE or both")
    end subroutine check_events

    pure function milliseconds(seconds) result(ms)
        !! Seconds left, as whole milliseconds for `sf_os_wait`, rounded up
        !! (so a wait never ends just before the deadline) and capped.
        real(dp), intent(in) :: seconds !! time left; may be negative
        integer :: ms !! milliseconds, at least 0

        if (seconds <= 0.0_dp) then
            ms = 0
        else
            ms = int(ceiling(min(seconds, MAX_WAIT)*1000.0_dp, int64))
        end if
    end function milliseconds

end module sf_selector
