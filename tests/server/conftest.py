import secrets
import shutil
import socket
import subprocess
import threading
import time
from http.client import HTTPConnection

import pytest
import uvicorn
from psycopg.conninfo import make_conninfo

from server.api import create_app
from server.jobs import Jobs


def local_socket():
    sock = socket.socket()
    sock.bind(("127.0.0.1", 0))
    return sock


@pytest.fixture(scope="session")
def database(tmp_path_factory):
    if not all(shutil.which(tool) for tool in ("initdb", "pg_ctl")):
        pytest.skip("PostgreSQL utilities are required for integration tests")
    root = tmp_path_factory.mktemp("postgres")
    data = root / "pgdata"
    password = secrets.token_urlsafe(32)
    pwfile = root / "password"
    pwfile.write_text(password, encoding="ascii")
    with local_socket() as sock:
        port = sock.getsockname()[1]
    try:
        subprocess.run(
            [
                "initdb",
                "-D",
                data,
                "-U",
                "runner",
                "--auth=scram-sha-256",
                "--pwfile",
                pwfile,
                "--locale=C",
                "--encoding=UTF8",
            ],
            check=True,
            capture_output=True,
            timeout=60,
        )
    finally:
        pwfile.unlink(missing_ok=True)
    ctl = ["pg_ctl", "-D", data, "-w"]
    subprocess.run(
        [*ctl, "-l", root / "db.log", "-o", f"-h 127.0.0.1 -p {port}", "start"],
        check=True,
        timeout=60,
    )
    try:
        yield make_conninfo(
            host="127.0.0.1",
            port=port,
            dbname="postgres",
            user="runner",
            password=password,
        )
    finally:
        subprocess.run([*ctl, "-m", "fast", "stop"], check=True, timeout=60)


@pytest.fixture
def jobs(database, tmp_path):
    queue = Jobs(database, tmp_path / "spool")
    queue.initialize()
    with queue.connect() as db:
        db.execute("TRUNCATE analysis_jobs")
    return queue


@pytest.fixture
def api(jobs):
    token = secrets.token_urlsafe(32)
    with local_socket() as sock:
        port = sock.getsockname()[1]
        server = uvicorn.Server(
            uvicorn.Config(
                create_app(jobs, token, limit=2_000_000),
                access_log=False,
                log_level="error",
            )
        )
        thread = threading.Thread(
            target=server.run, kwargs={"sockets": [sock]}, daemon=True
        )
        thread.start()
        try:
            deadline = time.monotonic() + 10
            while not server.started:
                assert thread.is_alive() and time.monotonic() < deadline
                time.sleep(0.01)

            def request(path="/jobs", body=None, auth=True, mime="video/mp4"):
                import json

                client = HTTPConnection("127.0.0.1", port, timeout=10)
                headers = {"Content-Type": mime}
                if auth:
                    headers["Authorization"] = "Bearer " + token
                try:
                    client.request(
                        "POST" if body is not None else "GET", path, body, headers
                    )
                    res = client.getresponse()
                    return res.status, json.loads(res.read())
                finally:
                    client.close()

            yield request
        finally:
            server.should_exit = True
            thread.join(timeout=10)
