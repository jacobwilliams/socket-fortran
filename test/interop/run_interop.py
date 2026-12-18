#!/usr/bin/env python3
"""Interoperability tests: socket-fortran examples against Python's `socket`.

Usage: python test/interop/run_interop.py

Python's own socket module is the reference implementation. Each case runs a
Fortran example on one end and Python on the other, over loopback:

  * TCP echo: Fortran server + Python client, Python server + Fortran client
  * UDP echo: Fortran server + Python client, Python server + Fortran client
  * HTTP: the Fortran `http_get` example against Python's `http.server`
  * the same over IPv6 (::1), if this machine supports it
  * name resolution: the Fortran `resolve` example against
    `socket.getaddrinfo("localhost", None)`

Builds the examples with `fpm build` first. Exits with status 1 if any case
fails.
"""

from __future__ import annotations

import functools
import http.server
import os
import pathlib
import re
import socket
import subprocess
import sys
import tempfile
import threading
from typing import Callable

ROOT = pathlib.Path(__file__).resolve().parents[2]
TIMEOUT = 30.0  # seconds, for every process and socket operation
MESSAGE = "Hello from the interop test: 0123456789 ~!@#$%^&*()"
LISTENING_RE = re.compile(r"listening on \[?([^\]]+?)\]?:(\d+)\s*$")
HTTP_BODY = "Hello from Python's http.server\n"
RESOLVE_RE = re.compile(r"^(IPv4|IPv6)\s+(\S+)\s+(\S+)$")


def example(name: str) -> pathlib.Path:
    """Path of the most recently built example executable called `name`."""
    suffix = ".exe" if os.name == "nt" else ""
    candidates = list(ROOT.glob(f"build/*/example/{name}{suffix}"))
    if not candidates:
        raise FileNotFoundError(f"example {name} not found under build/; did `fpm build` run?")
    return max(candidates, key=lambda p: p.stat().st_mtime)


def start_server(name: str, host: str) -> tuple[subprocess.Popen[str], int]:
    """Start a Fortran echo server for one client/datagram; return it and its port."""
    proc = subprocess.Popen([str(example(name)), host, "0", "1"], stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, text=True)
    assert proc.stdout is not None
    line = proc.stdout.readline()
    match = LISTENING_RE.search(line)
    if not match:
        proc.kill()
        raise RuntimeError(f"{name} did not report its address; it printed: {line!r}")
    return proc, int(match.group(2))


def finish(proc: subprocess.Popen[str], name: str) -> None:
    """Wait for a Fortran server to exit and check that it succeeded."""
    try:
        output, _ = proc.communicate(timeout=TIMEOUT)
    except subprocess.TimeoutExpired:
        proc.kill()
        raise RuntimeError(f"{name} did not exit")
    if proc.returncode != 0:
        raise RuntimeError(f"{name} exited with status {proc.returncode}: {output}")


def run_example(name: str, args: list[str]) -> str:
    """Run a Fortran example program and return what it printed."""
    result = subprocess.run([str(example(name)), *args], capture_output=True, text=True, timeout=TIMEOUT)
    if result.returncode != 0:
        raise RuntimeError(f"{name} exited with status {result.returncode}: {result.stderr}")
    return result.stdout


def run_client(name: str, host: str, port: int) -> str:
    """Run a Fortran echo client and return what it printed."""
    return run_example(name, [host, str(port), MESSAGE]).rstrip("\r\n")


def tcp_fortran_server(family: int, host: str) -> None:
    """Fortran TCP echo server, Python client."""
    proc, port = start_server("tcp_echo_server", host)
    with socket.socket(family, socket.SOCK_STREAM) as s:
        s.settimeout(TIMEOUT)
        s.connect((host, port))
        s.sendall(MESSAGE.encode())
        s.shutdown(socket.SHUT_WR)
        reply = b""
        while chunk := s.recv(4096):
            reply += chunk
    finish(proc, "tcp_echo_server")
    if reply.decode() != MESSAGE:
        raise AssertionError(f"echo mismatch: {reply!r}")


def tcp_python_server(family: int, host: str) -> None:
    """Python TCP echo server, Fortran client."""
    with socket.socket(family, socket.SOCK_STREAM) as listener:
        listener.settimeout(TIMEOUT)
        listener.bind((host, 0))
        listener.listen()
        port = listener.getsockname()[1]

        def serve() -> None:
            conn, _ = listener.accept()
            with conn:
                conn.settimeout(TIMEOUT)
                while data := conn.recv(4096):
                    conn.sendall(data)

        thread = threading.Thread(target=serve, daemon=True)
        thread.start()
        reply = run_client("tcp_echo_client", host, port)
        thread.join(TIMEOUT)
    if reply != MESSAGE:
        raise AssertionError(f"echo mismatch: {reply!r}")


def udp_fortran_server(family: int, host: str) -> None:
    """Fortran UDP echo server, Python client."""
    proc, port = start_server("udp_echo_server", host)
    with socket.socket(family, socket.SOCK_DGRAM) as s:
        s.settimeout(TIMEOUT)
        s.sendto(MESSAGE.encode(), (host, port))
        reply, sender = s.recvfrom(65535)
    finish(proc, "udp_echo_server")
    if reply.decode() != MESSAGE:
        raise AssertionError(f"echo mismatch: {reply!r}")
    if sender[1] != port:
        raise AssertionError(f"reply came from port {sender[1]}, expected {port}")


def udp_python_server(family: int, host: str) -> None:
    """Python UDP echo server, Fortran client."""
    with socket.socket(family, socket.SOCK_DGRAM) as server:
        server.settimeout(TIMEOUT)
        server.bind((host, 0))
        port = server.getsockname()[1]

        def serve() -> None:
            data, sender = server.recvfrom(65535)
            server.sendto(data, sender)

        thread = threading.Thread(target=serve, daemon=True)
        thread.start()
        reply = run_client("udp_echo_client", host, port)
        thread.join(TIMEOUT)
    if reply != MESSAGE:
        raise AssertionError(f"echo mismatch: {reply!r}")


class QuietHandler(http.server.SimpleHTTPRequestHandler):
    """Static file handler that does not log every request."""

    def log_message(self, format: str, *args: object) -> None:  # noqa: A002 (name from the base class)
        """Discard the request log."""


def http_python_server(family: int, host: str) -> None:
    """Python http.server, Fortran http_get client."""
    with tempfile.TemporaryDirectory() as root:
        pathlib.Path(root, "hello.txt").write_text(HTTP_BODY, newline="")
        handler = functools.partial(QuietHandler, directory=root)
        server_class = type("Server", (http.server.ThreadingHTTPServer,), {"address_family": family})
        with server_class((host, 0), handler) as httpd:
            port = httpd.server_address[1]
            thread = threading.Thread(target=httpd.serve_forever, daemon=True)
            thread.start()
            try:
                response = run_example("http_get", [host, str(port), "/hello.txt"])
            finally:
                httpd.shutdown()
    status = response.splitlines()[0] if response else ""
    if not re.match(r"HTTP/1\.[01] 200 ", status):
        raise AssertionError(f"unexpected status line: {status!r}")
    if not response.rstrip("\r\n").endswith(HTTP_BODY.rstrip("\n")):
        raise AssertionError(f"body missing from the response: {response!r}")


def resolve_localhost(family: int, host: str) -> None:
    """Fortran `resolve localhost` lists the same addresses as Python's getaddrinfo."""
    del family, host  # the case does not depend on them
    type_names = {socket.SOCK_STREAM: "stream", socket.SOCK_DGRAM: "dgram", socket.SOCK_RAW: "raw"}
    expected = []
    for fam, socktype, _, _, sockaddr in socket.getaddrinfo("localhost", None):
        if fam == socket.AF_INET:
            expected.append(("IPv4", type_names.get(socktype, "?"), f"{sockaddr[0]}:{sockaddr[1]}"))
        elif fam == socket.AF_INET6:
            expected.append(("IPv6", type_names.get(socktype, "?"), f"[{sockaddr[0]}]:{sockaddr[1]}"))
    output = run_example("resolve", ["localhost"])
    got = [m.groups() for line in output.splitlines() if (m := RESOLVE_RE.match(line.strip()))]
    if sorted(got) != sorted(expected):
        raise AssertionError(f"Fortran resolved {got}, Python resolved {expected}")


def ipv6_available() -> bool:
    """True if Python can bind a socket to the IPv6 loopback address."""
    if not socket.has_ipv6:
        return False
    try:
        with socket.socket(socket.AF_INET6, socket.SOCK_DGRAM) as s:
            s.bind(("::1", 0))
        return True
    except OSError:
        return False


def main() -> int:
    """Build the examples, run every case and report the results."""
    subprocess.run(["fpm", "build"], cwd=ROOT, check=True)

    cases: list[tuple[str, Callable[[int, str], None], int, str]] = []
    families = [("IPv4", socket.AF_INET, "127.0.0.1")]
    if ipv6_available():
        families.append(("IPv6", socket.AF_INET6, "::1"))
    else:
        print("interop: IPv6 loopback not available; skipping IPv6 cases")
    for label, family, host in families:
        cases += [
            (f"TCP {label}: Fortran server, Python client", tcp_fortran_server, family, host),
            (f"TCP {label}: Python server, Fortran client", tcp_python_server, family, host),
            (f"UDP {label}: Fortran server, Python client", udp_fortran_server, family, host),
            (f"UDP {label}: Python server, Fortran client", udp_python_server, family, host),
            (f"HTTP {label}: Python http.server, Fortran http_get", http_python_server, family, host),
        ]
    cases.append(("Resolve: Fortran resolve vs Python getaddrinfo (localhost)", resolve_localhost,
                  socket.AF_UNSPEC, "localhost"))

    failures = 0
    for title, case, family, host in cases:
        try:
            case(family, host)
            print(f"PASS  {title}")
        except Exception as exc:  # report every failure, then continue
            failures += 1
            print(f"FAIL  {title}: {exc}")
    print(f"interop: {len(cases) - failures} passed, {failures} failed")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
