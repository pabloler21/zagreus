"""The API against a real PostgreSQL (TEST_DATABASE_URL)."""

import json
import logging
import time
from concurrent.futures import ThreadPoolExecutor
from datetime import UTC, datetime, timedelta
from threading import Barrier
from urllib.parse import parse_qs, urlsplit

import pytest

from server import auth, db, quota
from server.app import create_app
from tests.server.conftest import ORIGIN, Api, golden_points, make_settings, series


def code(response) -> tuple[int, str]:
    return response.status_code, response.json()["error"]["code"]


def rows(url: str) -> dict:
    tables = ("users", "sessions", "login_tokens", "uses", "history")
    with db.connect(url) as conn:
        return {
            t: conn.execute(f"SELECT count(*) AS n FROM {t}").fetchone()["n"]
            for t in tables
        }


def test_health_and_session(api):
    assert api.client.get("/api/health").json() == {"ok": True}
    response = api.client.get("/api/session")
    assert response.json() == {
        "user": None,
        "quota": {
            "remaining": 3,
            "limit": 3,
            "resets_at": None,
            "kind": "anonymous",
        },
        "terms_version": "2027-01-02",
        "terms_accepted": False,
        "google": False,
    }
    cookie = response.headers["set-cookie"].lower()
    assert "httponly" in cookie and "samesite=lax" in cookie
    assert len(api.client.get("/api/exercises").json()) == 16


def test_analysis_needs_the_current_terms(api):
    assert code(api.analyze("coach_curl_three")) == (403, "terms")
    old = api.client.post("/api/terms", json={"version": "2000-01-01"})
    assert code(old) == (400, "terms")
    api.accept_terms()
    assert api.client.get("/api/session").json()["terms_accepted"] is True
    assert api.analyze("coach_curl_three").json()["status"] == "recognized"


@pytest.mark.parametrize("origin", [None, "https://evil.example", ORIGIN + ".evil"])
def test_wrong_origin_is_refused(api, origin):
    headers = {"Origin": origin} if origin else {}
    api.client.headers.pop("Origin")
    for method, path in (
        ("POST", "/api/terms"),
        ("POST", "/api/analyses"),
        ("POST", "/api/auth/email"),
        ("DELETE", "/api/account"),
    ):
        response = api.client.request(method, path, headers=headers)
        assert code(response) == (403, "origin"), path
        assert "access-control-allow-origin" not in response.headers


def test_cors_allows_credentials_only_for_the_web(api):
    allowed = api.client.get("/api/health")
    assert allowed.headers["access-control-allow-origin"] == ORIGIN
    assert allowed.headers["access-control-allow-credentials"] == "true"
    other = api.client.get("/api/health", headers={"Origin": "https://evil.example"})
    assert "access-control-allow-origin" not in other.headers


def test_only_a_report_is_charged_and_only_once(api):
    api.accept_terms()
    first = api.analyze("coach_curl_three", None).json()
    assert (first["status"], first["quota"]["remaining"]) == ("confirm", 3)
    wrong = api.analyze("coach_curl_three", "squat_side").json()
    assert (wrong["status"], wrong["quota"]["remaining"]) == ("mismatch", 3)
    done = api.analyze("coach_curl_three").json()
    assert (done["status"], done["quota"]["remaining"]) == ("recognized", 2)
    assert done["report"]["id"] is None  # no history without an account
    again = api.analyze("coach_curl_three").json()
    assert again["quota"]["remaining"] == 2


def test_three_series_without_an_account(api):
    api.accept_terms()
    for n in range(3):
        assert api.analyze(series(n)).status_code == 200
    assert code(api.analyze(series(3))) == (403, "quota")
    # A series already paid for is still free.
    assert api.analyze(series(0)).json()["quota"]["remaining"] == 0


def test_daily_cap_per_ip(app):
    app.state.settings.ip_daily_limit = 2
    for n, status in ((0, 200), (1, 200), (2, 403)):
        api = Api(app)  # a new browser: no cookies
        api.accept_terms()
        assert api.analyze(series(n)).status_code == status
    assert api.client.get("/api/session").json()["quota"]["remaining"] == 0


def test_simultaneous_requests_do_not_pass_the_quota(api):
    api.accept_terms()
    with ThreadPoolExecutor(8) as pool:
        statuses = list(
            pool.map(lambda n: api.analyze(series(n)).status_code, range(8))
        )
    assert sorted(statuses) == [200] * 3 + [403] * 5


def test_email_link_works_once(api, database_url):
    token = api.sign_in("Ana@Example.com ")
    assert api.app.state.sent[0][0] == "ana@example.com"
    assert api.app.state.sent[0][1].startswith(f"{ORIGIN}/entrar/confirmar#token=")
    assert api.client.get("/api/session").json()["user"] == {"email": "ana@example.com"}
    reused = Api(api.app).client.post("/api/auth/email/verify", json={"token": token})
    assert code(reused) == (400, "token")
    with db.connect(database_url) as conn:  # only hashes are stored
        stored = conn.execute("SELECT token_hash FROM sessions").fetchone()
    assert api.client.cookies["zagreus_session"].encode() != stored["token_hash"]


def test_expired_link_and_session(api, database_url):
    api.client.post("/api/auth/email", json={"email": "ana@example.com"})
    token = api.app.state.sent[-1][1].rsplit("#token=", 1)[1]
    with db.connect(database_url) as conn:
        conn.execute("UPDATE login_tokens SET expires_at = now() - interval '1 s'")
    expired = api.client.post("/api/auth/email/verify", json={"token": token})
    assert code(expired) == (400, "token")
    api.sign_in()
    with db.connect(database_url) as conn:
        conn.execute("UPDATE sessions SET expires_at = now() - interval '1 s'")
    assert api.client.get("/api/session").json()["user"] is None


def test_logout(api):
    api.sign_in()
    stolen = api.client.cookies["zagreus_session"]
    assert api.client.post("/api/auth/logout").status_code == 204
    api.client.cookies.set("zagreus_session", stolen)
    assert code(api.client.get("/api/history")) == (401, "session")


def test_email_requests_are_limited(api):
    body = {"email": "ana@example.com"}
    statuses = [
        api.client.post("/api/auth/email", json=body).status_code for _ in range(6)
    ]
    assert statuses == [204] * 5 + [429]
    assert code(api.client.post("/api/auth/email", json={"email": "a\r\n@b.co"})) == (
        400,
        "email",
    )


def test_analyses_are_rate_limited(app):
    app.state.settings.analyses_per_owner = 2
    api = Api(app)
    api.accept_terms()
    statuses = [api.analyze("empty").status_code for _ in range(3)]
    assert statuses == [200, 200, 429]


def test_account_quota_is_new_and_what_was_paid_is_free(api):
    api.accept_terms()
    for n in range(3):
        api.analyze(series(n))
    api.sign_in()
    session = api.client.get("/api/session").json()
    assert session["terms_accepted"] is True  # carried over from the browser
    assert session["quota"]["kind"] == "account"
    assert session["quota"]["remaining"] == 3
    assert session["quota"]["resets_at"].endswith("T00:00:00-03:00")
    # The open report is sent again: free, and now saved.
    saved = api.analyze(series(0)).json()
    assert saved["quota"]["remaining"] == 3 and saved["report"]["id"]
    for n in range(3, 6):
        assert api.analyze(series(n)).status_code == 200
    assert code(api.analyze(series(6))) == (403, "quota")


def test_history(api):
    api.sign_in()
    api.accept_terms()
    first = api.analyze(series(1)).json()["report"]
    second = api.analyze(series(2)).json()["report"]
    again = api.analyze(series(1)).json()["report"]
    assert again["id"] == first["id"]
    items = api.client.get("/api/history").json()
    assert [i["id"] for i in items] == [second["id"], first["id"]]
    assert items[0]["report"] == second and items[0]["created_at"]

    other = Api(api.app)
    other.sign_in("otra@example.com")
    assert other.client.get("/api/history").json() == []
    for wrong in (first["id"], "not-a-uuid"):
        assert code(other.client.delete(f"/api/history/{wrong}")) == (404, "not_found")
    assert api.client.delete(f"/api/history/{first['id']}").status_code == 204
    assert len(api.client.get("/api/history").json()) == 1


def test_export_has_no_secrets(api, database_url):
    link_token = api.sign_in()
    api.accept_terms()
    api.analyze("coach_curl_three")
    response = api.client.get("/api/account/export")
    assert "attachment" in response.headers["content-disposition"]
    data = response.json()
    assert data["account"]["email"] == "ana@example.com"
    assert data["account"]["terms_version"] == "2027-01-02"
    assert len(data["history"]) == 1 and len(data["uses"]) == 1
    text = response.text
    for secret in (link_token, api.client.cookies["zagreus_session"], "hash", "token"):
        assert secret not in text


def test_deleting_the_account_removes_every_row(api, database_url):
    api.sign_in()
    api.accept_terms()
    api.analyze("coach_curl_three")
    api.client.post("/api/auth/email", json={"email": "ana@example.com"})
    assert all(rows(database_url).values())
    assert api.client.delete("/api/account").status_code == 204
    assert rows(database_url) == dict.fromkeys(rows(database_url), 0)
    assert api.client.get("/api/session").json()["user"] is None
    assert code(api.client.delete("/api/account")) == (401, "session")


def test_invalid_and_oversized_bodies(api):
    api.accept_terms()
    json_type = {"Content-Type": "application/json"}
    for body in (b"{", b"[]", b"[" * 100_000, b'{"points": {"schema": NaN}}'):
        response = api.client.post("/api/analyses", content=body, headers=json_type)
        assert code(response) == (400, "points"), body[:20]
    plain = api.client.post("/api/analyses", content=b"{}")
    assert code(plain) == (400, "content_type")
    assert code(api.analyze("coach_curl_three", "yoga")) == (400, "points")
    big = b" " * 5_000_001
    assert code(api.client.post("/api/analyses", content=big, headers=json_type)) == (
        413,
        "too_large",
    )

    def chunks():  # no Content-Length to go by
        for _ in range(6):
            yield b" " * 1_000_000

    streamed = api.client.post("/api/analyses", content=chunks(), headers=json_type)
    assert code(streamed) == (413, "too_large")


def test_engine_failures_leak_nothing(api, monkeypatch, caplog):
    secret = "0.123456"

    def explode(*_):
        raise ZeroDivisionError(f"point {secret}")

    monkeypatch.setattr("server.app.analyze", explode)
    api.accept_terms()
    with caplog.at_level(logging.DEBUG):
        response = api.analyze("coach_curl_three")
    assert code(response) == (500, "server")
    assert "ZeroDivisionError" in caplog.text
    assert secret not in caplog.text + response.text
    assert response.headers["access-control-allow-origin"] == ORIGIN


def test_points_are_not_stored(api, database_url):
    api.sign_in()
    api.accept_terms()
    api.analyze("coach_curl_three")
    with db.connect(database_url) as conn:
        stored = conn.execute("SELECT report FROM history").fetchone()["report"]
    assert "landmarks" not in json.dumps(stored)
    assert golden_points("coach_curl_three")["schema"] == 1


def test_unknown_route(api):
    assert code(api.client.get("/api/nope")) == (404, "not_found")
    assert code(api.client.get("/api/auth/google")) == (404, "not_found")
    assert code(api.client.get("/api/auth/google/callback")) == (404, "not_found")


def test_charging_at_once_never_passes_the_quota(database_url):
    settings = make_settings(database_url)
    start = Barrier(12)

    def charge(n: int) -> bool:
        with db.connect(database_url) as conn:
            start.wait()
            return quota.charge(
                conn,
                settings,
                None,
                "anon",
                b"ip",
                bytes([n]),
                datetime.now(UTC),
            )

    with ThreadPoolExecutor(12) as pool:
        assert sum(pool.map(charge, range(12))) == 3


def test_the_quota_renews_at_midnight_in_argentina(database_url):
    settings = make_settings(database_url)
    late = datetime(2027, 1, 2, 2, 59, tzinfo=UTC)  # 23:59 in Argentina
    midnight = datetime(2027, 1, 2, 3, 0, tzinfo=UTC)
    with db.connect(database_url) as conn:
        user = auth.find_or_create_user(conn, "ana@example.com")
        for n in range(3):
            assert quota.charge(conn, settings, user, "a", b"ip", bytes([n]), late)
        assert not quota.charge(conn, settings, user, "a", b"ip", b"x", late)
        assert quota.status(conn, settings, user, "a", b"ip", midnight) == {
            "remaining": 3,
            "limit": 3,
            "resets_at": "2027-01-03T00:00:00-03:00",
            "kind": "account",
        }


@pytest.fixture
def google(database_url, monkeypatch):
    """sign(sub, email, authoritative) -> (where Google's return lands, the user)."""
    app = create_app(
        make_settings(database_url, google_client_id="id", google_client_secret="s")
    )
    app.state.sent = []
    app.state.send_link = lambda email, link: app.state.sent.append((email, link))
    answer = {}

    def claims(token, client_id, nonce, now):
        assert nonce == answer["nonce"]
        return answer["claims"]

    monkeypatch.setattr(auth, "google_exchange", lambda *_: "id-token")
    monkeypatch.setattr(auth, "google_claims", claims)

    def sign(sub: str, email: str, authoritative: bool):
        api = Api(app)
        start = api.client.get("/api/auth/google", follow_redirects=False)
        query = parse_qs(urlsplit(start.headers["location"]).query)
        answer.update(nonce=query["nonce"][0], claims=(sub, email, authoritative))
        back = api.client.get(
            f"/api/auth/google/callback?code=c&state={query['state'][0]}",
            follow_redirects=False,
        )
        where = back.headers["location"].removeprefix(ORIGIN)
        return where, api.client.get("/api/session").json()["user"]

    sign.app = app
    return sign


def linked(url: str) -> list:
    with db.connect(url) as conn:
        found = conn.execute("SELECT email, google_sub FROM users ORDER BY id")
        return [(r["email"], r["google_sub"]) for r in found]


def test_google_links_the_account_of_an_address_it_owns(google, database_url):
    Api(google.app).sign_in("ana@gmail.com")
    ana = {"email": "ana@gmail.com"}
    assert google("g-1", "ana@gmail.com", True) == ("/", ana)
    # Found by its id afterwards, even if the Google address changed.
    assert google("g-1", "nueva@gmail.com", True) == ("/", ana)
    assert linked(database_url) == [("ana@gmail.com", "g-1")]


def test_google_does_not_take_over_an_account(google, database_url):
    Api(google.app).sign_in("ana@corp.com")
    refused = ("/entrar?error=google_email", None)
    # Google is not authoritative for the address.
    assert google("g-1", "ana@corp.com", False) == refused
    assert linked(database_url) == [("ana@corp.com", None)]
    # A second Google id never replaces the first, authoritative or not.
    assert google("g-2", "ana@corp.com", True)[0] == "/"
    for authoritative in (True, False):
        assert google("g-3", "ana@corp.com", authoritative) == refused
    assert linked(database_url) == [("ana@corp.com", "g-2")]


def test_google_creates_an_account_for_a_new_address(google, database_url):
    assert google("g-1", "ana@corp.com", False) == ("/", {"email": "ana@corp.com"})
    assert google("g-1", "ana@corp.com", False)[0] == "/"
    assert linked(database_url) == [("ana@corp.com", "g-1")]


def test_only_so_many_analyses_at_once(app):
    app.state.settings.analysis_wait_s = 0.05
    api = Api(app)
    api.accept_terms()
    slots = app.state.settings.analysis_slots
    for _ in range(slots):
        assert app.state.slots.acquire(blocking=False)
    assert code(api.analyze("coach_curl_three")) == (503, "server")
    app.state.slots.release()
    # A failed analysis gives its slot back.
    assert api.analyze({"schema": 9}).status_code == 400
    assert api.analyze("coach_curl_three").status_code == 200


def test_old_data_is_purged(database_url):
    now = datetime(2027, 3, 1, 12, tzinfo=UTC)
    with db.connect(database_url) as conn:
        user = auth.find_or_create_user(conn, "ana@example.com")
        for owner, who, age in (
            ("a:new", None, timedelta(hours=23)),
            ("a:old", None, timedelta(days=2)),
            ("a:gone", None, timedelta(days=401)),
            ("u:1", user, timedelta(days=401)),
        ):
            conn.execute(
                "INSERT INTO uses (owner, points_hash, user_id, ip_hash, created_at)"
                " VALUES (%s, 'h', %s, 'ip', %s)",
                (owner, who, now - age),
            )
        auth.create_session(conn, user, now - timedelta(days=31))
        auth.create_session(conn, user, now)
        auth.create_login_token(conn, "a@b.co", now - timedelta(hours=1))
        auth.create_login_token(conn, "a@b.co", now)
        db.purge(conn, now)
    with db.connect(database_url) as conn:
        found = conn.execute("SELECT owner, ip_hash FROM uses").fetchall()
    # Anonymous uses stay while their cookie can live: the limit is for life.
    assert {r["owner"]: r["ip_hash"] for r in found} == {
        "a:new": b"ip",
        "a:old": None,
        "u:1": None,
    }
    left = rows(database_url)
    assert (left["sessions"], left["login_tokens"]) == (1, 1)


def test_the_app_purges_at_startup_and_then_on_a_schedule(app, monkeypatch):
    runs = []
    monkeypatch.setattr("server.app.PURGE_INTERVAL_S", 0.01)
    monkeypatch.setattr(db, "purge", lambda conn, now: runs.append(now))
    with Api(app).client:
        assert runs
        deadline = time.monotonic() + 5
        while len(runs) < 3 and time.monotonic() < deadline:
            time.sleep(0.01)
    assert len(runs) >= 3


def test_deleting_the_account_unlinks_what_was_done_before_it(api, database_url):
    api.accept_terms()
    api.analyze(series(1))  # anonymous, in this browser
    other = Api(api.app)
    other.accept_terms()
    other.analyze(series(2))  # anonymous, in another browser
    api.sign_in()
    api.analyze(series(1))  # saved to the account, still free
    api.analyze(series(2))
    with db.connect(database_url) as conn:
        before = [
            r["points_hash"]
            for r in conn.execute("SELECT points_hash FROM history").fetchall()
        ]
    assert api.client.delete("/api/account").status_code == 204
    with db.connect(database_url) as conn:
        left = conn.execute("SELECT * FROM uses").fetchall()
    assert len(left) == 2
    for row in left:
        assert row["user_id"] is None and row["points_hash"] not in before
    # The anonymous quota is not given back.
    assert api.client.get("/api/session").json()["quota"]["remaining"] == 2
