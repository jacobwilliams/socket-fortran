---
project: socket-fortran
summary: A modern Fortran library for BSD sockets and Winsock2.
author: Jacob Williams
github: https://github.com/jacobwilliams
project_github: https://github.com/jacobwilliams/socket-fortran
license: bsd
src_dir: ../src
include: ../src/platform
output_dir: ../build/docs
preprocess: true
preprocessor: gfortran -E -cpp
macro: SF_LINUX
fpp_extensions: F90
docmark: !
predocmark: >
display: public
         protected
         private
source: true
graph: false
search: true
warn: true
---

socket-fortran is a Fortran 2018 library for network sockets on Linux, macOS,
FreeBSD and Windows. Its API is modeled on Python's `socket` and `selectors`
modules.

The API documentation here is generated for the Linux build; the public
interface is the same on every platform.

```fortran
use socket_fortran
type(socket_type) :: s
call socket(s, AF_INET, SOCK_STREAM)
call s%close()
```

The HTTP server is a separate module, `socket_fortran_http`, which the
umbrella module `socket_fortran` does not export. See the `sf_http` module
for how it works.
