module test_unix
    !! Unix-domain sockets: stream and datagram sockets bound to paths, the
    !! Linux abstract namespace, path errors and socket file removal.
    !! Windows (10 1803+) has stream sockets only.

    use testdrive, only: new_unittest, unittest_type, error_type, check, skip_test
    use socket_fortran
    use test_util, only: error_text

    implicit none

    private

    public :: collect_unix

contains

    subroutine collect_unix(testsuite)
        !! Register the Unix-domain socket tests with test-drive.
        type(unittest_type), allocatable, intent(out) :: testsuite(:) !! the tests in this suite

        testsuite = [ &
                    new_unittest("unix_addresses", test_unix_addresses), &
                    new_unittest("path_errors", test_path_errors), &
                    new_unittest("stream_echo", test_stream_echo), &
                    new_unittest("address_in_use_and_remove", test_address_in_use_and_remove), &
                    new_unittest("connect_missing_path", test_connect_missing_path), &
                    new_unittest("datagram", test_datagram), &
                    new_unittest("abstract_name", test_abstract_name) &
                    ]
    end subroutine collect_unix

    subroutine require_ok(error, err, what)
        !! Fail the test if `err` holds an error.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any
        type(socket_error_type), intent(in) :: err !! status of the last call
        character(len=*), intent(in) :: what !! the call, for the failure message

        call check(error, err%ok(), what//": "//error_text(err))
    end subroutine require_ok

    function temp_path(tag) result(path)
        !! A path for a test socket in the temporary directory, unique to
        !! this run (`TMPDIR`, `TEMP` or `TMP`, else `/tmp`). Any old file is
        !! removed.
        character(len=*), intent(in) :: tag !! distinguishes the sockets of one test
        character(len=:), allocatable :: path !! the socket path

        character(len=512) :: dir
        character(len=12) :: number
        character(len=1) :: sep
        integer :: length
        integer :: stat
        real :: r

        call random_seed() ! seeded from the OS: names differ between runs
        sep = "/"
        if (SF_IS_WINDOWS) sep = achar(92)
        call get_environment_variable("TMPDIR", dir, length, stat)
        if (stat /= 0) call get_environment_variable("TEMP", dir, length, stat)
        if (stat /= 0) call get_environment_variable("TMP", dir, length, stat)
        if (stat /= 0) dir = "/tmp"
        call random_number(r)
        write (number, "(i0)") int(r*1.0e8)
        path = trim(dir)
        if (path(len(path):len(path)) /= sep) path = path//sep
        path = path//"sf-"//trim(number)//"-"//tag//".sock"
        call remove_socket_file(path)
    end function temp_path

    subroutine test_unix_addresses(error)
        !! `make_unix_sockaddr` builds an `AF_UNIX` address with its path.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(sockaddr_type) :: a
        type(sockaddr_type) :: b
        type(socket_error_type) :: err

        call make_unix_sockaddr(a, "/tmp/example.sock", err)
        call require_ok(error, err, "make_unix_sockaddr")
        if (allocated(error)) return
        call check(error, a%family(), AF_UNIX, "family")
        if (allocated(error)) return
        call check(error, a%path(), "/tmp/example.sock", "path")
        if (allocated(error)) return
        call check(error, a%to_string(), "/tmp/example.sock", "to_string")
        if (allocated(error)) return
        call check(error, a%port(), 0, "port")
        if (allocated(error)) return
        call check(error, len(a%host()), 0, "host")
        if (allocated(error)) return
        call make_unix_sockaddr(b, "/tmp/example.sock", err)
        call check(error, a == b, "equal paths")
        if (allocated(error)) return
        call make_unix_sockaddr(b, "/tmp/example.sock2", err)
        call check(error, .not. (a == b), "different paths")
    end subroutine test_unix_addresses

    subroutine test_path_errors(error)
        !! Empty and too-long paths, and paths with the wrong family, are
        !! rejected before calling the OS.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(sockaddr_type) :: addr
        type(socket_type) :: inet
        type(socket_type) :: unix
        type(socket_error_type) :: err

        call make_unix_sockaddr(addr, "", err)
        call check(error, err%code, SF_EINVAL, "empty path: "//error_text(err))
        if (allocated(error)) return
        call make_unix_sockaddr(addr, repeat("x", SUN_PATH_SIZE), err)
        call check(error, err%code, SF_EINVAL, "path too long: "//error_text(err))
        if (allocated(error)) return
        call make_unix_sockaddr(addr, "/"//repeat("x", SUN_PATH_SIZE - 2), err)
        call require_ok(error, err, "longest path")
        if (allocated(error)) return
        if (.not. SF_HAS_ABSTRACT_UNIX) then
            call make_unix_sockaddr(addr, achar(0)//"abstract", err)
            call check(error, err%code, SF_EINVAL, "abstract name off Linux: "//error_text(err))
            if (allocated(error)) return
        end if
        call socket(inet, AF_INET, SOCK_STREAM, err=err)
        call require_ok(error, err, "AF_INET socket")
        if (allocated(error)) return
        call inet%bind("/tmp/x.sock", err)
        call check(error, err%code, SF_EINVAL, "path on an AF_INET socket: "//error_text(err))
        call inet%close()
        if (allocated(error)) return
        call socket(unix, AF_UNIX, SOCK_STREAM, err=err)
        call require_ok(error, err, "AF_UNIX socket")
        if (allocated(error)) return
        call unix%bind("127.0.0.1", 0, err)
        call check(error, err%code, SF_EINVAL, "host and port on an AF_UNIX socket: "//error_text(err))
        call unix%close()
    end subroutine test_path_errors

    subroutine test_stream_echo(error)
        !! A stream server bound to a path: a client connects, data flows
        !! both ways, and each end sees the path.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: srv
        type(socket_type) :: cli
        type(socket_type) :: conn
        type(sockaddr_type) :: addr
        type(socket_error_type) :: err
        character(len=:), allocatable :: path
        character(len=:), allocatable :: data

        path = temp_path("stream")
        call socket(srv, AF_UNIX, SOCK_STREAM, err=err)
        call require_ok(error, err, "socket")
        if (.not. allocated(error)) then
            call srv%bind(path, err)
            call require_ok(error, err, "bind "//path)
        end if
        if (.not. allocated(error)) then
            call srv%listen(err=err)
            call require_ok(error, err, "listen")
        end if
        if (.not. allocated(error)) then
            call srv%getsockname(addr, err)
            call require_ok(error, err, "getsockname")
        end if
        if (.not. allocated(error)) call check(error, addr%path(), path, "getsockname path")
        if (.not. allocated(error)) then
            call socket(cli, AF_UNIX, SOCK_STREAM, err=err)
            call require_ok(error, err, "client socket")
        end if
        if (.not. allocated(error)) then
            call cli%connect(path, err)
            call require_ok(error, err, "connect")
        end if
        if (.not. allocated(error)) then
            call srv%accept(conn, err=err)
            call require_ok(error, err, "accept")
        end if
        if (.not. allocated(error)) then
            call cli%sendall("over a Unix socket", err=err)
            call require_ok(error, err, "client sendall")
        end if
        if (.not. allocated(error)) then
            call conn%recv(data, 100, err=err)
            call require_ok(error, err, "server recv")
        end if
        if (.not. allocated(error)) call check(error, data, "over a Unix socket", "client to server")
        if (.not. allocated(error)) then
            call conn%sendall("reply", err=err)
            call require_ok(error, err, "server sendall")
        end if
        if (.not. allocated(error)) then
            call cli%recv(data, 100, err=err)
            call require_ok(error, err, "client recv")
        end if
        if (.not. allocated(error)) call check(error, data, "reply", "server to client")
        if (.not. allocated(error)) then
            call cli%getpeername(addr, err)
            call require_ok(error, err, "getpeername")
        end if
        if (.not. allocated(error)) call check(error, addr%path(), path, "getpeername path")
        call conn%close()
        call cli%close()
        call srv%close()
        call remove_socket_file(path)
    end subroutine test_stream_echo

    subroutine test_address_in_use_and_remove(error)
        !! The socket file outlives `close`: binding the path again fails
        !! until `remove_socket_file` removes it. Removing a missing file is
        !! not an error.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: a
        type(socket_type) :: b
        type(socket_error_type) :: err
        character(len=:), allocatable :: path

        path = temp_path("inuse")
        call socket(a, AF_UNIX, SOCK_STREAM, err=err)
        call require_ok(error, err, "socket")
        if (.not. allocated(error)) then
            call a%bind(path, err)
            call require_ok(error, err, "bind")
        end if
        call a%close()
        if (.not. allocated(error)) then
            call socket(b, AF_UNIX, SOCK_STREAM, err=err)
            call require_ok(error, err, "socket")
        end if
        if (.not. allocated(error)) then
            call b%bind(path, err)
            call check(error, err%code, SF_EADDRINUSE, "bind to an existing file: "//error_text(err))
        end if
        if (.not. allocated(error)) then
            call remove_socket_file(path, err)
            call require_ok(error, err, "remove_socket_file")
        end if
        if (.not. allocated(error)) then
            call b%bind(path, err)
            call require_ok(error, err, "bind after removing the file")
        end if
        call b%close()
        if (.not. allocated(error)) then
            call remove_socket_file(path, err)
            call require_ok(error, err, "remove_socket_file")
        end if
        if (.not. allocated(error)) then
            call remove_socket_file(path, err)
            call require_ok(error, err, "remove_socket_file of a missing file")
        end if
    end subroutine test_address_in_use_and_remove

    subroutine test_connect_missing_path(error)
        !! Connecting to a path with no socket fails (`SF_ENOENT` on POSIX;
        !! Windows may report a refused connection).
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: s
        type(socket_error_type) :: err
        integer :: code

        call socket(s, AF_UNIX, SOCK_STREAM, err=err)
        call require_ok(error, err, "socket")
        if (.not. allocated(error)) then
            code = s%connect_ex(temp_path("missing"))
            if (SF_IS_WINDOWS) then
                call check(error, code /= SF_OK, "connect to a missing path succeeded")
            else
                call check(error, code, SF_ENOENT, "connect_ex: "//socket_error_name(code))
            end if
        end if
        call s%close()
    end subroutine test_connect_missing_path

    subroutine test_datagram(error)
        !! Datagram sockets bound to paths exchange messages, and `recvfrom`
        !! gives the sender's path (POSIX). Windows has no Unix datagram
        !! sockets: `socket` fails.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: a
        type(socket_type) :: b
        type(sockaddr_type) :: b_addr
        type(sockaddr_type) :: sender
        type(socket_error_type) :: err
        character(len=:), allocatable :: path_a
        character(len=:), allocatable :: path_b
        character(len=:), allocatable :: data

        call socket(a, AF_UNIX, SOCK_DGRAM, err=err)
        if (SF_IS_WINDOWS) then
            call check(error, .not. err%ok(), "Unix datagram socket on Windows")
            call a%close()
            return
        end if
        call require_ok(error, err, "socket a")
        path_a = temp_path("dgram-a")
        path_b = temp_path("dgram-b")
        if (.not. allocated(error)) then
            call a%bind(path_a, err)
            call require_ok(error, err, "bind a")
        end if
        if (.not. allocated(error)) then
            call socket(b, AF_UNIX, SOCK_DGRAM, err=err)
            call require_ok(error, err, "socket b")
        end if
        if (.not. allocated(error)) then
            call b%bind(path_b, err)
            call require_ok(error, err, "bind b")
        end if
        if (.not. allocated(error)) then
            call make_unix_sockaddr(b_addr, path_b, err)
            call require_ok(error, err, "make_unix_sockaddr")
        end if
        if (.not. allocated(error)) then
            call a%sendto("datagram one", b_addr, err=err)
            call require_ok(error, err, "sendto")
        end if
        if (.not. allocated(error)) then
            call b%recvfrom(data, 100, sender, err=err)
            call require_ok(error, err, "recvfrom")
        end if
        if (.not. allocated(error)) call check(error, data, "datagram one", "data")
        if (.not. allocated(error)) call check(error, sender%path(), path_a, "sender path")
        call a%close()
        call b%close()
        call remove_socket_file(path_a)
        call remove_socket_file(path_b)
    end subroutine test_datagram

    subroutine test_abstract_name(error)
        !! Linux only: a name starting with NUL is in the abstract namespace
        !! (no file), shown as `@name`.
        type(error_type), allocatable, intent(out) :: error !! test failure, if any

        type(socket_type) :: srv
        type(socket_type) :: cli
        type(socket_type) :: conn
        type(sockaddr_type) :: addr
        type(socket_error_type) :: err
        character(len=:), allocatable :: name

        if (.not. SF_HAS_ABSTRACT_UNIX) then
            call skip_test(error, "abstract Unix socket names are Linux only")
            return
        end if
        name = achar(0)//"socket-fortran-test-"//temp_name()
        call socket(srv, AF_UNIX, SOCK_STREAM, err=err)
        call require_ok(error, err, "socket")
        if (.not. allocated(error)) then
            call srv%bind(name, err)
            call require_ok(error, err, "bind")
        end if
        if (.not. allocated(error)) then
            call srv%listen(err=err)
            call require_ok(error, err, "listen")
        end if
        if (.not. allocated(error)) then
            call srv%getsockname(addr, err)
            call require_ok(error, err, "getsockname")
        end if
        if (.not. allocated(error)) call check(error, addr%path(), name, "abstract name")
        if (.not. allocated(error)) call check(error, addr%to_string(), "@"//name(2:), "to_string")
        if (.not. allocated(error)) then
            call socket(cli, AF_UNIX, SOCK_STREAM, err=err)
            call require_ok(error, err, "client socket")
        end if
        if (.not. allocated(error)) then
            call cli%connect(name, err)
            call require_ok(error, err, "connect")
        end if
        if (.not. allocated(error)) then
            call srv%accept(conn, err=err)
            call require_ok(error, err, "accept")
        end if
        call conn%close()
        call cli%close()
        call srv%close()
    end subroutine test_abstract_name

    function temp_name() result(text)
        !! A random number as text, to make names unique to this run.
        character(len=:), allocatable :: text !! the digits

        character(len=12) :: number
        real :: r

        call random_number(r)
        write (number, "(i0)") int(r*1.0e8)
        text = trim(number)
    end function temp_name

end module test_unix
