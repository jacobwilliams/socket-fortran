#!/usr/bin/env python3
"""Interoperability tests: socket-fortran examples against Python's `socket`.

Usage: python test/interop/run_interop.py

Python's own socket module is the reference implementation. Each case runs a
Fortran example on one end and Python on the other, over loopback:

  * TCP echo: Fortran server + Python client, Python server + Fortran client
  * UDP echo: Fortran server + Python client, Python server + Fortran client
  * HTTP: the Fortran `http_get` example against Python's `http.server`, and
    against a raw Python server that sends a chunked body, or a body that
    ends when the connection closes, in small pieces
  * the same over IPv6 (::1), if this machine supports it
  * name resolution: the Fortran `resolve` example against
    `socket.getaddrinfo("localhost", None)`
  * chat: the Fortran `selector_chat_server` with 200 Python clients at once
  * Unix sockets (where Python has AF_UNIX): `unix_socket_ipc` both ways
  * multicast over loopback (where Python can do it): the Fortran receiver
    and sender against a Python sender and receiver
  * binary records (`binary_protocol`): length-prefixed big-endian doubles,
    packed with `struct`, both ways, to check byte order and framing
  * UDP discovery (`udp_broadcast_discovery`), both ways, sent to 127.0.0.1
    (broadcast delivery depends on the runner's network)
  * the `sim_dashboard` demo (demo/sim_dashboard, its own fpm package): its
    page, plot, JSON status, controls (pause, resume, restart) and
    Server-Sent Events stream, read with `http.client` while a stalled
    request, a subscriber that never reads and a slow reader of the plot
    stay connected
  * the `http_job_server` example (the HTTP server module): its page, jobs
    started by form and query string and polled to their results, progress
    events, errors, `HEAD`, the `Date` header, and one keep-alive
    connection for all of it, with `http.client`

Builds the examples and the demo with `fpm build` first. Exits with status 1
if any case fails.
"""

from __future__ import annotations

import email.utils
import functools
import http.client
import http.server
import json
import math
import os
import pathlib
import re
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time
from typing import Callable

ROOT = pathlib.Path(__file__).resolve().parents[2]
DEMO = ROOT / "demo" / "sim_dashboard"  # a separate fpm package (it needs fplotlib)
DASHBOARD_FRAMES = 150
TIMEOUT = 30.0  # seconds, for every process and socket operation
MESSAGE = "Hello from the interop test: 0123456789 ~!@#$%^&*()"
LISTENING_RE = re.compile(r"listening on \[?([^\]]+?)\]?:(\d+)\s*$")
HTTP_BODY = "Hello from Python's http.server\n"
RESOLVE_RE = re.compile(r"^(IPv4|IPv6)\s+(\S+)\s+(\S+)$")
CHAT_CLIENTS = 200
MULTICAST_GROUP = "239.255.43.21"
UNIX_LISTENING_RE = re.compile(r"listening on (.+?)\s*$")
BINARY_RECORDS = [[1.5, -2.25, 1024.0, 0.125], [], [-0.5], [2.0**-1000, -(2.0**1000), 3.0]]
BINARY_REPLY_RE = re.compile(r"n=(\d+) sum=\s*(\S+) min=\s*(\S+) max=\s*(\S+)$")
DISCOVER = b"SF-DISCOVER"


def example(name: str) -> pathlib.Path:
    """Path of the most recently built example executable called `name`."""
    suffix = ".exe" if os.name == "nt" else ""
    candidates = list(ROOT.glob(f"build/*/example/{name}{suffix}"))
    if not candidates:
        raise FileNotFoundError(f"example {name} not found under build/; did `fpm build` run?")
    return max(candidates, key=lambda p: p.stat().st_mtime)


def demo_binary() -> pathlib.Path:
    """Path of the most recently built sim_dashboard demo executable."""
    suffix = ".exe" if os.name == "nt" else ""
    candidates = list(DEMO.glob(f"build/*/app/sim_dashboard{suffix}"))
    if not candidates:
        raise FileNotFoundError(f"sim_dashboard not found under {DEMO / 'build'}; did `fpm build` run there?")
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


def start_process(args: list[str], name: str,
                  binary: pathlib.Path | None = None) -> tuple[subprocess.Popen[str], int]:
    """Start a Fortran example (or `binary`) with `args`; return it and the port from its `listening on` line."""
    program = binary if binary is not None else example(name)
    proc = subprocess.Popen([str(program), *args], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                            text=True)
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


def http_raw_server(response: bytes, host: str = "127.0.0.1") -> str:
    """Serve one raw HTTP `response` in 7-byte pieces to the Fortran http_get; return its output."""
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as listener:
        listener.settimeout(TIMEOUT)
        listener.bind((host, 0))
        listener.listen()
        port = listener.getsockname()[1]

        def serve() -> None:
            conn, _ = listener.accept()
            with conn:
                conn.settimeout(TIMEOUT)
                request = b""
                while b"\r\n\r\n" not in request:
                    chunk = conn.recv(4096)
                    if not chunk:
                        return
                    request += chunk
                conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
                for i in range(0, len(response), 7):
                    conn.sendall(response[i:i + 7])

        thread = threading.Thread(target=serve, daemon=True)
        thread.start()
        output = run_example("http_get", [host, str(port), "/raw"])
        thread.join(TIMEOUT)
    return output


def http_chunked(family: int, host: str) -> None:
    """Fortran http_get reads a chunked body with a chunk extension and a trailer."""
    del family
    response = (b"HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nTransfer-Encoding: chunked\r\n\r\n"
                b"5\r\nHello\r\n7;note=x\r\n, world\r\n1a\r\n from a chunked response\r\n\r\n"
                b"0\r\nX-Trailer: done\r\n\r\n")
    output = http_raw_server(response, host)
    if not output.rstrip("\r\n").endswith("Hello, world from a chunked response\r\n".rstrip("\r\n")):
        raise AssertionError(f"chunked body not reassembled: {output!r}")


def http_until_close(family: int, host: str) -> None:
    """Fortran http_get reads a body that ends when the server closes the connection."""
    del family
    body = "no Content-Length here\n" * 50
    output = http_raw_server(b"HTTP/1.0 200 OK\r\nContent-Type: text/plain\r\n\r\n" + body.encode(), host)
    if not output.rstrip("\n").endswith(body.rstrip("\n")):
        raise AssertionError(f"body missing: {output[-200:]!r}")


def http_get_raw(port: int, path: str, method: str = "GET", body: str | None = None) -> tuple[int, str, str]:
    """Send one request to 127.0.0.1:`port`; return the status, content type and body."""
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=TIMEOUT)
    headers = {"Content-Type": "application/x-www-form-urlencoded"} if body is not None else {}
    try:
        conn.request(method, path, body=body, headers=headers)
        resp = conn.getresponse()
        return resp.status, resp.getheader("Content-Type", ""), resp.read().decode()
    finally:
        conn.close()


def read_slowly(sock: socket.socket) -> bytes:
    """Read a whole HTTP response, ended by the server closing, in small pieces."""
    data = b""
    while chunk := sock.recv(4096):
        data += chunk
    return data


def sim_dashboard(family: int, host: str) -> None:
    """The sim_dashboard demo serves its page, plot, status and event stream while it runs."""
    del family, host
    proc, port = start_process(["0", "0.02", str(DASHBOARD_FRAMES)], "sim_dashboard", demo_binary())
    stalled = socket.create_connection(("127.0.0.1", port), timeout=TIMEOUT)
    lazy = socket.create_connection(("127.0.0.1", port), timeout=TIMEOUT)
    slow = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    try:
        stalled.sendall(b"GET /sta")  # never completed
        lazy.sendall(b"GET /events HTTP/1.1\r\nHost: x\r\n\r\n")  # never read
        # a reader of the plot (50-200 kB) that waits before it reads, with a
        # small receive buffer: the others must be served meanwhile, and the
        # plot must arrive whole (whether the server's queue holds part of it
        # depends on the OS's socket buffers)
        slow.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 4096)
        slow.settimeout(TIMEOUT)
        slow.connect(("127.0.0.1", port))
        slow.sendall(b"GET /plot.svg HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n")

        status, ctype, body = http_get_raw(port, "/")
        if status != 200 or not ctype.startswith("text/html") or "EventSource('/events')" not in body:
            raise AssertionError(f"bad page: {status} {ctype!r} {body[:200]!r}")
        status, ctype, body = http_get_raw(port, "/status")
        state = json.loads(body)
        if status != 200 or ctype != "application/json" or state["done"] or state["frame"] < 1:
            raise AssertionError(f"bad status: {status} {ctype!r} {body[:200]!r}")
        status, ctype, body = http_get_raw(port, "/plot.svg")
        if status != 200 or ctype != "image/svg+xml" or "<svg" not in body or not body.rstrip().endswith("</svg>"):
            raise AssertionError(f"bad plot: {status} {ctype!r} {len(body)} bytes {body[:100]!r}")
        status, _, _ = http_get_raw(port, "/missing")
        if status != 404:
            raise AssertionError(f"/missing gave {status}, expected 404")

        # the controls: pause stops the frames, resume starts them again
        status, _, body = http_get_raw(port, "/pause", "POST")
        if status != 200 or not json.loads(body)["paused"]:
            raise AssertionError(f"pause gave {status} {body!r}")
        frame = json.loads(http_get_raw(port, "/status")[2])["frame"]
        time.sleep(0.3)
        if json.loads(http_get_raw(port, "/status")[2])["frame"] != frame:
            raise AssertionError("frames went on while paused")
        status, _, body = http_get_raw(port, "/restart", "POST", "preset=bogus")
        if status != 400 or "unknown preset" not in body:
            raise AssertionError(f"a bad preset gave {status} {body!r}")
        status, _, _ = http_get_raw(port, "/pause")
        if status != 405:
            raise AssertionError(f"GET /pause gave {status}, expected 405")
        status, _, body = http_get_raw(port, "/resume", "POST")
        if status != 200 or json.loads(body)["paused"]:
            raise AssertionError(f"resume gave {status} {body!r}")

        reply = read_slowly(slow)
        head, _, svg = reply.partition(b"\r\n\r\n")
        length = re.search(rb"Content-Length: (\d+)", head)
        if not head.startswith(b"HTTP/1.1 200") or not length or int(length.group(1)) != len(svg) \
                or not svg.rstrip().endswith(b"</svg>"):
            raise AssertionError(f"bad slowly read plot: {head!r}, {len(svg)} bytes")

        conn = http.client.HTTPConnection("127.0.0.1", port, timeout=TIMEOUT)
        conn.request("GET", "/events")
        resp = conn.getresponse()
        if resp.status != 200 or resp.getheader("Content-Type") != "text/event-stream":
            raise AssertionError(f"bad event stream: {resp.status} {resp.getheader('Content-Type')!r}")
        frames = []
        events: list[dict[str, object]] = []
        while not events or not events[-1].get("done"):
            line = resp.readline()
            if not line:
                raise AssertionError(f"event stream ended before the final event, after frames {frames[-3:]}")
            if line.startswith(b"data: "):
                events.append(json.loads(line[6:]))
                frames.append(events[-1]["frame"])
        conn.close()
        if len(frames) < 10 or frames != sorted(set(frames)) or frames[-1] != DASHBOARD_FRAMES:
            raise AssertionError(f"frames not increasing to {DASHBOARD_FRAMES}: {frames[:5]} ... {frames[-5:]}")
        first, last = float(events[0]["coverage"]), float(events[-1]["coverage"])  # type: ignore[arg-type]
        if not last > first:
            raise AssertionError(f"the spots did not spread: coverage {first} -> {last}")
    finally:
        stalled.close()
        lazy.close()
        slow.close()
    finish(proc, "sim_dashboard")


def http_jobs(family: int, host: str) -> None:
    """The http_job_server example: socket_fortran_http driven by `http.client`."""
    del family, host
    proc, port = start_process(["0", "2"], "http_job_server")
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=TIMEOUT)
    events = http.client.HTTPConnection("127.0.0.1", port, timeout=TIMEOUT)
    try:
        def call(method: str, path: str, body: str | None = None,
                 headers: dict[str, str] | None = None) -> tuple[http.client.HTTPResponse, bytes]:
            conn.request(method, path, body=body, headers=headers or {})
            resp = conn.getresponse()
            return resp, resp.read()

        resp, page = call("GET", "/")
        if resp.status != 200 or "text/html" not in resp.getheader("Content-Type", "") \
                or b"EventSource('/events')" not in page:
            raise AssertionError(f"bad page: {resp.status} {page[:100]!r}")
        date = email.utils.parsedate_to_datetime(resp.getheader("Date", ""))
        skew = abs(date.timestamp() - time.time())
        if skew > 120:
            raise AssertionError(f"Date header {resp.getheader('Date')!r} is {skew:.0f} s off")
        sock = conn.sock  # every request below must reuse this keep-alive connection
        resp, body = call("HEAD", "/")
        if resp.status != 200 or body or resp.getheader("Content-Length") != str(len(page)):
            raise AssertionError(f"bad HEAD: {resp.status} {resp.getheader('Content-Length')} {body!r}")

        events.request("GET", "/events")
        stream = events.getresponse()
        if stream.status != 200 or stream.getheader("Content-Type") != "text/event-stream":
            raise AssertionError(f"bad event stream: {stream.status} {stream.getheader('Content-Type')!r}")

        resp, body = call("POST", "/jobs", "samples=2000000&seed=7",
                          {"Content-Type": "application/x-www-form-urlencoded"})
        if resp.status != 202 or json.loads(body) != {"id": 1} or resp.getheader("Location") != "/jobs/1":
            raise AssertionError(f"bad job start: {resp.status} {body!r}")
        deadline = time.time() + TIMEOUT
        while True:
            resp, body = call("GET", "/jobs/1")
            job = json.loads(body)
            if job["state"] == "finished":
                break
            if time.time() > deadline:
                raise AssertionError(f"job 1 did not finish: {job}")
            time.sleep(0.05)
        if job["done"] != 2000000 or abs(job["estimate"] - math.pi) > 0.01:
            raise AssertionError(f"bad result: {job}")

        resp, body = call("POST", "/jobs?samples=abc")
        if resp.status != 400 or b"not an integer" not in body:
            raise AssertionError(f"bad parameter gave {resp.status} {body!r}")
        resp, body = call("GET", "/jobs/99")
        if resp.status != 404:
            raise AssertionError(f"/jobs/99 gave {resp.status}")
        resp, body = call("DELETE", "/jobs")
        if resp.status != 405 or resp.getheader("Allow") != "GET, HEAD, POST":
            raise AssertionError(f"DELETE gave {resp.status}, Allow {resp.getheader('Allow')!r}")
        resp, body = call("POST", "/jobs?samples=300000")
        if resp.status != 202 or json.loads(body) != {"id": 2}:
            raise AssertionError(f"bad second job start: {resp.status} {body!r}")
        if conn.sock is not sock:
            raise AssertionError("http.client had to reconnect: the connection was not kept alive")

        seen: dict[int, list[dict[str, object]]] = {1: [], 2: []}
        while not seen[2] or seen[2][-1]["state"] != "finished":
            line = stream.readline()
            if not line:
                raise AssertionError(f"event stream ended early: {seen}")
            if line.startswith(b"data: "):
                job = json.loads(line[6:])
                seen[job["id"]].append(job)
        for jobs in seen.values():
            done = [j["done"] for j in jobs]
            if done != sorted(done) or jobs[-1]["state"] != "finished":
                raise AssertionError(f"bad progress events: {jobs}")
    finally:
        conn.close()
        events.close()
    finish(proc, "http_job_server")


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


def pack_record(values: list[float]) -> bytes:
    """A binary_protocol record: big-endian int32 count, then big-endian doubles."""
    return struct.pack("!i", len(values)) + struct.pack(f"!{len(values)}d", *values)


def recv_exactly(conn: socket.socket, n: int) -> bytes:
    """Receive exactly `n` bytes, or fewer if the peer closes first."""
    data = b""
    while len(data) < n:
        chunk = conn.recv(n - len(data))
        if not chunk:
            break
        data += chunk
    return data


def statistics(values: list[float]) -> list[float]:
    """The binary_protocol server's reply: sum, minimum and maximum (zeros if empty)."""
    return [sum(values), min(values), max(values)] if values else [0.0, 0.0, 0.0]


def binary_fortran_server(family: int, host: str) -> None:
    """Fortran binary_protocol server, Python client sending pipelined records."""
    proc, port = start_process(["server", host, "0", "1"], "binary_protocol")
    with socket.create_connection((host, port), timeout=TIMEOUT) as s:
        s.sendall(b"".join(pack_record(values) for values in BINARY_RECORDS))
        s.shutdown(socket.SHUT_WR)
        for values in BINARY_RECORDS:
            (count,) = struct.unpack("!i", recv_exactly(s, 4))
            if count != 3:
                raise AssertionError(f"reply has {count} values, expected 3")
            reply = list(struct.unpack("!3d", recv_exactly(s, 24)))
            if reply != statistics(values):
                raise AssertionError(f"reply {reply} for {values}, expected {statistics(values)}")
        if s.recv(1) != b"":
            raise AssertionError("extra data after the replies")
    finish(proc, "binary_protocol")


def binary_python_server(family: int, host: str) -> None:
    """Python server answering binary_protocol records, Fortran client."""
    counts = [4, 0, 7]
    with socket.socket(family, socket.SOCK_STREAM) as listener:
        listener.settimeout(TIMEOUT)
        listener.bind((host, 0))
        listener.listen()
        port = listener.getsockname()[1]

        def serve() -> None:
            conn, _ = listener.accept()
            with conn:
                conn.settimeout(TIMEOUT)
                while header := recv_exactly(conn, 4):
                    (count,) = struct.unpack("!i", header)
                    values = list(struct.unpack(f"!{count}d", recv_exactly(conn, 8 * count)))
                    conn.sendall(pack_record(statistics(values)))

        thread = threading.Thread(target=serve, daemon=True)
        thread.start()
        output = run_example("binary_protocol", ["client", host, str(port), *map(str, counts)])
        thread.join(TIMEOUT)
    lines = output.splitlines()
    if len(lines) != len(counts):
        raise AssertionError(f"expected {len(counts)} reply lines, got: {output!r}")
    for count, line in zip(counts, lines):
        match = BINARY_REPLY_RE.match(line.strip())
        if not match or int(match.group(1)) != count:
            raise AssertionError(f"unexpected reply line {line!r}")
        got = [float(match.group(i)) for i in (2, 3, 4)]
        expected = statistics([-1.0 + 0.25 * j for j in range(count)])
        if got != expected:
            raise AssertionError(f"n={count}: got {got}, expected {expected}")


def discovery_fortran_server(family: int, host: str) -> None:
    """Fortran udp_broadcast_discovery server, Python client."""
    del family, host
    proc, port = start_process(["server", "0", "1", "fortran-server"], "udp_broadcast_discovery")
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.settimeout(TIMEOUT)
        s.sendto(DISCOVER, ("127.0.0.1", port))
        reply, _ = s.recvfrom(2048)
    finish(proc, "udp_broadcast_discovery")
    if reply != b"SF-HERE fortran-server":
        raise AssertionError(f"unexpected reply {reply!r}")


def discovery_python_server(family: int, host: str) -> None:
    """Python discovery responder, Fortran udp_broadcast_discovery client."""
    del family, host
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as server:
        server.settimeout(TIMEOUT)
        server.bind(("127.0.0.1", 0))
        port = server.getsockname()[1]

        def serve() -> None:
            data, sender = server.recvfrom(2048)
            if data == DISCOVER:
                server.sendto(b"SF-HERE python-server", sender)

        thread = threading.Thread(target=serve, daemon=True)
        thread.start()
        output = run_example("udp_broadcast_discovery", ["client", str(port), "2", "127.0.0.1"])
        thread.join(TIMEOUT)
    if f"reply from 127.0.0.1:{port}: python-server" not in output or "1 server(s) found" not in output:
        raise AssertionError(f"unexpected output: {output!r}")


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
    subprocess.run(["fpm", "build"], cwd=DEMO, check=True)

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
            (f"Binary {label}: Fortran server, Python client", binary_fortran_server, family, host),
            (f"Binary {label}: Python server, Fortran client", binary_python_server, family, host),
        ]
    cases.append(("Resolve: Fortran resolve vs Python getaddrinfo (localhost)", resolve_localhost,
                  socket.AF_UNSPEC, "localhost"))
    cases += [
        ("HTTP IPv4: raw Python server, chunked body", http_chunked, socket.AF_INET, "127.0.0.1"),
        ("HTTP IPv4: raw Python server, body until close", http_until_close, socket.AF_INET, "127.0.0.1"),
        ("Dashboard: sim_dashboard page, plot, status, controls and events", sim_dashboard, socket.AF_INET, ""),
        ("HTTP server: http_job_server with http.client", http_jobs, socket.AF_INET, ""),
        ("Discovery IPv4: Fortran server, Python client", discovery_fortran_server, socket.AF_INET, ""),
        ("Discovery IPv4: Python server, Fortran client", discovery_python_server, socket.AF_INET, ""),
    ]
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
