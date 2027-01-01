import json
import os
from pathlib import Path

import pytest

GOLDEN = Path("eval/golden")
ORIGIN = "http://localhost:4321"


def golden_points(name: str) -> dict:
    return json.loads((GOLDEN / f"{name}.json").read_text(encoding="utf-8"))


@pytest.fixture
def database_url() -> str:
    """A clean database. Needs a real PostgreSQL in TEST_DATABASE_URL."""
    url = os.environ.get("TEST_DATABASE_URL")
    if not url:
        pytest.skip("TEST_DATABASE_URL is not set (these tests need PostgreSQL)")
    from server import db

    db.init(url)
    with db.connect(url) as conn:
        conn.execute("TRUNCATE users, login_tokens, uses CASCADE")
    return url


def make_settings(url: str = "", **changes):
    from server.settings import Settings

    return Settings(database_url=url, public_web_url=ORIGIN, **changes)


class Api:
    """One browser: a client with its own cookies, sending the web's origin."""

    def __init__(self, app):
        from fastapi.testclient import TestClient

        self.app = app
        self.client = TestClient(app, headers={"Origin": ORIGIN})

    def accept_terms(self):
        version = self.client.get("/api/session").json()["terms_version"]
        assert self.client.post("/api/terms", json={"version": version}).is_success

    def analyze(self, points: str | dict, exercise: str | None = "curl_side"):
        data = golden_points(points) if isinstance(points, str) else points
        return self.client.post(
            "/api/analyses", json={"points": data, "exercise": exercise}
        )

    def sign_in(self, email: str = "ana@example.com"):
        assert (
            self.client.post("/api/auth/email", json={"email": email}).status_code
            == 204
        )
        token = self.app.state.sent[-1][1].rsplit("#token=", 1)[1]
        verified = self.client.post("/api/auth/email/verify", json={"token": token})
        assert verified.status_code == 204
        return token


def series(n: int, base: str = "coach_curl_three") -> dict:
    """The same set as a different series each time: one point moves a little."""
    data = golden_points(base)
    first = next(f for f in data["frames"] if f["landmarks"])
    first["landmarks"][0] = [0.001 * n, 0.5, 0, 1]
    return data


@pytest.fixture
def app(database_url):
    from server.app import create_app

    app = create_app(make_settings(database_url))
    app.state.sent = []  # (email, link) instead of SMTP
    app.state.send_link = lambda email, link: app.state.sent.append((email, link))
    return app


@pytest.fixture
def api(app):
    return Api(app)
