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
  * chat: the Fortran `selector_chat_server` with 200 Python clients at once
  * Unix sockets (where Python has AF_UNIX): `unix_socket_ipc` both ways
  * multicast over loopback (where Python can do it): the Fortran receiver
    and sender against a Python sender and receiver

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
CHAT_CLIENTS = 200
MULTICAST_GROUP = "239.255.43.21"
UNIX_LISTENING_RE = re.compile(r"listening on (.+?)\s*$")


def example(name: str) -> pathlib.Path:
    """Path of the most recently built example executable called `name`."""
    suffix = ".exe" if os.name == "nt" else ""
    candidates = list(ROOT.glob(f"build/*/example/{name}{suffix}"))
    if not candidates:
        raise FileNotFoundError(f"example {name} not found under build/; did `fpm build` run?")
    return max(candidates, key=lambda p: p.stat().st_mtime)


def start_server(name: str, host: str, clients: int = 1) -> tuple[subprocess.Popen[str], int]:
    """Start a Fortran server that exits after `clients` clients; return it and its port."""
    proc = subprocess.Popen([str(example(name)), host, "0", str(clients)], stdout=subprocess.PIPE,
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


def chat_clients(family: int, host: str) -> None:
    """Fortran selector_chat_server, CHAT_CLIENTS Python clients connected at once.

    Every client connects and reads its welcome line; once all have (so the
    server has registered them all), each sends one line, and each must then
    receive the lines of all the others.
    """
    proc, port = start_server("selector_chat_server", host, CHAT_CLIENTS)
    welcomed = threading.Barrier(CHAT_CLIENTS, timeout=TIMEOUT)
    errors: list[str] = []

    def client(index: int) -> None:
        try:
            with socket.create_connection((host, port), timeout=TIMEOUT) as s:
                lines = s.makefile("r", encoding="ascii", newline="\n")
                welcome = lines.readline()
                if not welcome.startswith("welcome "):
                    raise AssertionError(f"bad welcome line {welcome!r}")
                welcomed.wait()
                s.sendall(f"message from {index}\n".encode())
                senders = set()
                for _ in range(CHAT_CLIENTS - 1):
                    line = lines.readline()
                    match = re.fullmatch(r"\d+: message from (\d+)\n", line)
                    if not match:
                        raise AssertionError(f"bad chat line {line!r}")
                    senders.add(int(match.group(1)))
                expected = set(range(CHAT_CLIENTS)) - {index}
                if senders != expected:
                    raise AssertionError(f"client {index} missed lines from {sorted(expected - senders)[:5]}")
        except Exception as exc:  # noqa: BLE001 (collect every client's failure)
            errors.append(f"client {index}: {exc!r}")
            welcomed.abort()

    threads = [threading.Thread(target=client, args=(i,), daemon=True) for i in range(CHAT_CLIENTS)]
    for thread in threads:
        thread.start()
    for thread in threads:
        thread.join(TIMEOUT)
    if errors:
        proc.kill()
        raise AssertionError(f"{len(errors)} client(s) failed; first: {errors[0]}")
    finish(proc, "selector_chat_server")


def unix_path() -> str:
    """A fresh path for a Unix socket in the temporary directory."""
    path = os.path.join(tempfile.gettempdir(), f"sf-interop-{os.getpid()}-{threading.get_ident()}.sock")
    if os.path.exists(path):
        os.unlink(path)
    return path


def unix_fortran_server(family: int, host: str) -> None:
    """Fortran unix_socket_ipc server, Python client."""
    del family, host
    path = unix_path()
    proc = subprocess.Popen([str(example("unix_socket_ipc")), "server", path, "1"], stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, text=True)
    assert proc.stdout is not None
    line = proc.stdout.readline()
    match = UNIX_LISTENING_RE.search(line)
    if not match or match.group(1) != path:
        proc.kill()
        raise RuntimeError(f"unix_socket_ipc did not report {path}; it printed: {line!r}")
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
        s.settimeout(TIMEOUT)
        s.connect(path)
        s.sendall(MESSAGE.encode())
        s.shutdown(socket.SHUT_WR)
        reply = b""
        while chunk := s.recv(4096):
            reply += chunk
    finish(proc, "unix_socket_ipc")
    if reply.decode() != MESSAGE:
        raise AssertionError(f"echo mismatch: {reply!r}")
    if os.path.exists(path):
        raise AssertionError("the server did not remove its socket file")


def unix_python_server(family: int, host: str) -> None:
    """Python Unix-socket echo server, Fortran unix_socket_ipc client."""
    del family, host
    path = unix_path()
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as listener:
        listener.settimeout(TIMEOUT)
        listener.bind(path)
        listener.listen()

        def serve() -> None:
            conn, _ = listener.accept()
            with conn:
                conn.settimeout(TIMEOUT)
                while data := conn.recv(4096):
                    conn.sendall(data)

        thread = threading.Thread(target=serve, daemon=True)
        thread.start()
        try:
            reply = run_example("unix_socket_ipc", ["client", path, MESSAGE]).rstrip("\r\n")
        finally:
            thread.join(TIMEOUT)
            os.unlink(path)
    if reply != MESSAGE:
        raise AssertionError(f"echo mismatch: {reply!r}")


def multicast_receiver_socket() -> tuple[socket.socket, int]:
    """A Python socket that joined MULTICAST_GROUP on 127.0.0.1; return it and its port."""
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind(("", 0))
    mreq = socket.inet_aton(MULTICAST_GROUP) + socket.inet_aton("127.0.0.1")
    s.setsockopt(socket.IPPROTO_IP, socket.IP_ADD_MEMBERSHIP, mreq)
    s.settimeout(TIMEOUT)
    return s, s.getsockname()[1]


def multicast_sender_socket() -> socket.socket:
    """A Python socket that sends to multicast groups through 127.0.0.1."""
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_IF, socket.inet_aton("127.0.0.1"))
    s.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_LOOP, 1)
    s.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_TTL, 1)
    return s


def multicast_loopback_available() -> bool:
    """True if Python itself can deliver IPv4 multicast over loopback here."""
    try:
        receiver, port = multicast_receiver_socket()
        with receiver, multicast_sender_socket() as sender:
            receiver.settimeout(2.0)
            sender.sendto(b"probe", (MULTICAST_GROUP, port))
            return receiver.recv(100) == b"probe"
    except OSError:
        return False


def multicast_fortran_receiver(family: int, host: str) -> None:
    """Fortran multicast_receiver, Python sender."""
    del family, host
    proc = subprocess.Popen([str(example("multicast_receiver")), MULTICAST_GROUP, "0", "1", "127.0.0.1"],
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    assert proc.stdout is not None
    line = proc.stdout.readline()
    match = re.search(r"listening on [^:]+:(\d+)", line)
    if not match:
        proc.kill()
        raise RuntimeError(f"multicast_receiver did not report its port; it printed: {line!r}")
    port = int(match.group(1))
    with multicast_sender_socket() as sender:
        sender.sendto(MESSAGE.encode(), (MULTICAST_GROUP, port))
        try:
            output, _ = proc.communicate(timeout=TIMEOUT)
        except subprocess.TimeoutExpired:
            proc.kill()
            raise RuntimeError("multicast_receiver did not receive the datagram")
    if proc.returncode != 0:
        raise RuntimeError(f"multicast_receiver exited with status {proc.returncode}: {output}")
    if not output.rstrip("\r\n").endswith(": " + MESSAGE):
        raise AssertionError(f"unexpected output: {output!r}")


def multicast_python_receiver(family: int, host: str) -> None:
    """Python receiver, Fortran multicast_sender."""
    del family, host
    receiver, port = multicast_receiver_socket()
    with receiver:
        run_example("multicast_sender", [MULTICAST_GROUP, str(port), "1", "127.0.0.1", MESSAGE])
        data, _ = receiver.recvfrom(65535)
    if data.decode() != MESSAGE:
        raise AssertionError(f"multicast mismatch: {data!r}")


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
    cases.append((f"Chat IPv4: Fortran selector_chat_server, {CHAT_CLIENTS} Python clients", chat_clients,
                  socket.AF_INET, "127.0.0.1"))
    if hasattr(socket, "AF_UNIX"):
        cases += [
            ("Unix: Fortran server, Python client", unix_fortran_server, socket.AF_UNSPEC, ""),
            ("Unix: Python server, Fortran client", unix_python_server, socket.AF_UNSPEC, ""),
        ]
    else:
        print("interop: Python has no AF_UNIX here; skipping the Unix socket cases")
    if multicast_loopback_available():
        cases += [
            ("Multicast IPv4: Fortran receiver, Python sender", multicast_fortran_receiver, socket.AF_INET, ""),
            ("Multicast IPv4: Python receiver, Fortran sender", multicast_python_receiver, socket.AF_INET, ""),
        ]
    else:
        print("interop: Python cannot deliver multicast over loopback here; skipping the multicast cases")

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
