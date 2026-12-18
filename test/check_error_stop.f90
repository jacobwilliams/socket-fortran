program check_error_stop
    !! Checks the default error path (plan.md §6.3): a failing call without
    !! an `err` argument stops the program with `error stop` and a message.
    !!
    !! Run with no arguments (as `fpm test` does), it runs itself again with
    !! the argument `child`, with the output sent to a temporary file. The
    !! child calls `socket` with an invalid address family and no `err`, so
    !! it must stop with a non-zero exit status and print the library's
    !! message. The check passes only if both happen.

    use, intrinsic :: iso_fortran_env, only: error_unit, output_unit
    use socket_fortran

    implicit none

    integer, parameter :: BOGUS_FAMILY = 12345 !! not a valid address family on any OS
    character(len=*), parameter :: EXPECTED = "socket-fortran: socket" !! start of the error message
    character(len=4096) :: arg
    type(socket_type) :: s

    if (command_argument_count() >= 1) then
        call get_command_argument(1, arg)
        if (arg == "child") then
            call socket(s, BOGUS_FAMILY, SOCK_STREAM)
            ! not reached if the error stopped the program, as it must
            write (output_unit, "(a)") "child: socket() returned"
            stop 0
        end if
    end if
    call run_parent()

contains

    subroutine run_parent()
        !! Run the child and check its exit status and output.
        character(len=4096) :: self
        character(len=:), allocatable :: log_path
        character(len=:), allocatable :: command
        character(len=:), allocatable :: output
        integer :: exitstat
        integer :: cmdstat

        call get_command_argument(0, self)
        log_path = temp_file("sf-check-error-stop.log")
        command = quoted(native_path(trim(self)))//" child > "//quoted(log_path)//" 2>&1"
        exitstat = 0
        cmdstat = 0
        call execute_command_line(command, exitstat=exitstat, cmdstat=cmdstat)
        output = read_file(log_path)
        call delete_file(log_path)
        if (cmdstat /= 0) then
            write (error_unit, "(a, i0)") "check_error_stop: could not run the child; cmdstat = ", cmdstat
            write (error_unit, "(a)") "command: "//command
            error stop 1
        end if
        if (exitstat == 0) then
            write (error_unit, "(a)") "check_error_stop: the child exited with status 0; output:"
            write (error_unit, "(a)") output
            error stop 1
        end if
        if (index(output, EXPECTED) == 0) then
            write (error_unit, "(a)") "check_error_stop: '"//EXPECTED//"' missing from the child's output:"
            write (error_unit, "(a)") output
            error stop 1
        end if
        write (output_unit, "(a, i0, a)") "check_error_stop: PASSED (child exit status ", exitstat, ")"
    end subroutine run_parent

    function native_path(path) result(native)
        !! `path` with `/` replaced by `\` on Windows, where `cmd.exe` runs
        !! the command.
        character(len=*), intent(in) :: path !! the path
        character(len=:), allocatable :: native !! the path as the shell needs it

        integer :: i

        native = path
        if (SF_IS_WINDOWS) then
            do i = 1, len(native)
                if (native(i:i) == "/") native(i:i) = "\"
            end do
        end if
    end function native_path

    function quoted(path) result(text)
        !! `path` in double quotes if it contains a space, for the shell.
        character(len=*), intent(in) :: path !! the path
        character(len=:), allocatable :: text !! the path as a shell word

        text = path
        if (index(path, " ") > 0) text = '"'//path//'"'
    end function quoted

    function temp_file(name) result(path)
        !! A path for `name` in the temporary directory.
        character(len=*), intent(in) :: name !! the file name
        character(len=:), allocatable :: path !! the full path

        character(len=4096) :: dir
        integer :: length
        integer :: status

        call get_environment_variable("TMPDIR", dir, length, status)
        if (status /= 0) call get_environment_variable("TEMP", dir, length, status)
        if (status /= 0) call get_environment_variable("TMP", dir, length, status)
        if (status /= 0) dir = "/tmp"
        if (SF_IS_WINDOWS) then
            path = native_path(trim(dir)//"/"//name)
        else
            path = trim(dir)//"/"//name
        end if
    end function temp_file

    function read_file(path) result(text)
        !! The contents of a text file, lines joined with spaces, or `""`
        !! if it cannot be read.
        character(len=*), intent(in) :: path !! the file
        character(len=:), allocatable :: text !! its contents

        character(len=4096) :: line
        integer :: unit
        integer :: ios

        text = ""
        open (newunit=unit, file=path, status="old", action="read", iostat=ios)
        if (ios /= 0) return
        do
            read (unit, "(a)", iostat=ios) line
            if (ios /= 0) exit
            text = text//trim(line)//" "
        end do
        close (unit)
    end function read_file

    subroutine delete_file(path)
        !! Delete a file, ignoring errors.
        character(len=*), intent(in) :: path !! the file

        integer :: unit
        integer :: ios

        open (newunit=unit, file=path, status="old", iostat=ios)
        if (ios == 0) close (unit, status="delete")
    end subroutine delete_file

end program check_error_stop
