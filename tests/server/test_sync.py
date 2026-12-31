import json
import secrets
import threading
import time
from http.client import HTTPConnection

import uvicorn

from server.sync import create_sync
from tests.server.conftest import local_socket


def test_two_devices(database):
    token = secrets.token_hex(24)
    app = create_sync(database, token)
    with local_socket() as sock:
        server = uvicorn.Server(uvicorn.Config(app, log_level="error"))
        thread = threading.Thread(
            target=server.run, kwargs={"sockets": [sock]}, daemon=True
        )
        thread.start()
        try:
            deadline = time.monotonic() + 15
            while not server.started:
                assert thread.is_alive() and time.monotonic() < deadline
                time.sleep(0.02)

            def send(rows, key=token):
                client = HTTPConnection("127.0.0.1", sock.getsockname()[1], timeout=10)
                try:
                    client.request(
                        "POST",
                        "/sync",
                        json.dumps(rows),
                        {
                            "Content-Type": "application/json",
                            "Authorization": "Bearer " + key,
                        },
                    )
                    res = client.getresponse()
                    return res.status, json.loads(res.read())
                finally:
                    client.close()

            a = {
                "id": "a" * 32,
                "date": "2026-12-30T10:00:00.000Z",
                "exercise": "squat_side",
                "reps": 3,
                "score": 9.5,
            }
            b = dict(a, id="b" * 32, score=None)
            assert send([], "bad")[0] == 401
            assert send([dict(a, video="x")])[0] == 422
            assert send([dict(a, score=100)])[0] == 422
            assert send([a]) == (200, [a])
            assert send([a]) == (200, [a])
            assert send([b, dict(a, reps=2)])[0] == 409
            assert send([]) == (200, [a])
            assert send([b]) == (200, [a, b])
            assert sorted(send([])[1], key=lambda r: r["id"]) == [a, b]
            assert send(["x" * 270000])[0] == 413
        finally:
            server.should_exit = True
            thread.join(10)
