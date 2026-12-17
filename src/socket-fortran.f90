module socket_fortran
  implicit none
  private

  public :: say_hello
contains
  subroutine say_hello
    print *, "Hello, socket-fortran!"
  end subroutine say_hello
end module socket_fortran
