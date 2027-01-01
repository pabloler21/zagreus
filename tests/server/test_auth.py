"""Signing, Google and settings. No database needed."""

import base64
import json
from datetime import UTC, datetime
from urllib.parse import parse_qs, urlsplit

import pytest
from fastapi.testclient import TestClient

from server import auth, quota
from server.app import EMAIL, create_app
from server.settings import Settings
from tests.server.conftest import ORIGIN, make_settings

NOW = datetime(2027, 1, 2, 2, 30, tzinfo=UTC)  # 23:30 of Jan 1 in Argentina


def test_day_ends_at_midnight_in_argentina():
    assert quota.day_start(NOW).isoformat() == "2027-01-01T00:00:00-03:00"
    assert quota.next_reset(NOW).isoformat() == "2027-01-02T00:00:00-03:00"
    later = datetime(2027, 1, 2, 3, 0, tzinfo=UTC)
    assert quota.day_start(later).isoformat() == "2027-01-02T00:00:00-03:00"


def test_signed_values_cannot_be_altered():
    signed = auth.sign("key", "anon", "abc")
    assert auth.unsign("key", "anon", signed) == "abc"
    for bad in ("abc", "abd." + signed.split(".")[1], "", None, "á.b"):
        assert auth.unsign("key", "anon", bad) is None
    assert auth.unsign("key", "terms", signed) is None
    assert auth.unsign("other", "anon", signed) is None


def claims(**changes) -> str:
    data = {
        "iss": "https://accounts.google.com",
        "aud": "client",
        "exp": NOW.timestamp() + 60,
        "nonce": "n",
        "email": "Ana@Example.com",
        "email_verified": True,
        "sub": "123",
        **changes,
    }
    payload = base64.urlsafe_b64encode(json.dumps(data).encode()).decode().rstrip("=")
    return f"header.{payload}.signature"


def test_google_claims():
    assert auth.google_claims(claims(), "client", "n", NOW) == (
        "123",
        "ana@example.com",
        False,
    )


@pytest.mark.parametrize(
    ("changes", "authoritative"),
    [
        ({"email": "ana@gmail.com"}, True),
        ({"hd": "example.com"}, True),
        ({"email": "ana@gmail.com.evil.example"}, False),
        ({"email": "ana@notgmail.com"}, False),
        ({"hd": ""}, False),
    ],
)
def test_google_is_authoritative_only_for_its_own_addresses(changes, authoritative):
    found = auth.google_claims(claims(**changes), "client", "n", NOW)
    assert found[2] is authoritative


@pytest.mark.parametrize(
    "email",
    ["ana@example.com", "a.b+c_d-e@sub.example.co", "o'neil@example.com"],
)
def test_accepts_plain_addresses(email):
    assert EMAIL.fullmatch(email)


@pytest.mark.parametrize(
    "email",
    [
        "x<ana@corp.com>",
        "<ana@corp.com>",
        "ana@corp.com>",
        "(x)ana@corp.com",
        "a,ana@corp.com",
        "a;ana@corp.com",
        "g:ana@corp.com",
        '"x"ana@corp.com',
        "ana@[10.0.0.1]",
        "a\\na@corp.com",
        "a@b@corp.com",
        "ana@corp",
        "ana @corp.com",
        "ana@corp.com\n",
    ],
)
def test_refuses_address_header_syntax(email):
    assert not EMAIL.fullmatch(email)


@pytest.mark.parametrize(
    ("host", "key"),
    [
        ("203.0.113.7", "203.0.113.7"),
        ("2001:db8:1:2:3:4:5:6", "2001:db8:1:2::/64"),
        ("2001:db8:1:2::ffff", "2001:db8:1:2::/64"),
        ("::ffff:203.0.113.7", "203.0.113.7"),
        ("testclient", "testclient"),
        ("", ""),
    ],
)
def test_ipv6_limits_go_by_network(host, key):
    assert auth.ip_key(host) == key


@pytest.mark.parametrize(
    "token",
    [
        claims(iss="https://evil.example"),
        claims(aud="other"),
        claims(exp=NOW.timestamp() - 1),
        claims(nonce="other"),
        claims(email_verified=False),
        claims(email_verified="true"),
        claims(sub=""),
        "garbage",
        "a.b.c",
    ],
)
def test_bad_google_claims(token):
    with pytest.raises(ValueError):
        auth.google_claims(token, "client", "n", NOW)


def test_google_redirect_carries_state_nonce_and_pkce():
    app = create_app(make_settings(google_client_id="id", google_client_secret="s"))
    client = TestClient(app)
    response = client.get("/api/auth/google", follow_redirects=False)
    assert response.status_code == 302
    url = urlsplit(response.headers["location"])
    query = {k: v[0] for k, v in parse_qs(url.query).items()}
    assert url.netloc == "accounts.google.com"
    assert query["code_challenge_method"] == "S256"
    assert query["redirect_uri"] == "http://localhost:8000/api/auth/google/callback"
    assert {"state", "nonce", "code_challenge"} <= query.keys()
    assert "httponly" in response.headers["set-cookie"].lower()
    # A callback that does not match the cookie goes back to the web, nowhere else.
    back = client.get(
        "/api/auth/google/callback?code=c&state=wrong", follow_redirects=False
    )
    assert back.headers["location"] == f"{ORIGIN}/entrar?error=google"


def production(**changes) -> dict:
    env = {
        "ZAGREUS_ENV": "production",
        "SECRET_KEY": "x" * 32,
        "DATABASE_URL": "postgresql://db/zagreus",
        "PUBLIC_WEB_URL": "https://web.example",
        "API_PUBLIC_URL": "https://api.example",
        "SMTP_HOST": "smtp.example",
        "MAIL_FROM": "zagreus@example.com",
        **changes,
    }
    return {k: v for k, v in env.items() if v is not None}


def test_production_settings():
    settings = Settings.from_env(production())
    assert settings.production and settings.public_web_url == "https://web.example"
    assert Settings.from_env({}).production is False


@pytest.mark.parametrize(
    "changes",
    [
        {"SECRET_KEY": None},
        {"SECRET_KEY": "short"},
        {"DATABASE_URL": None},
        {"PUBLIC_WEB_URL": "http://web.example"},
        {"API_PUBLIC_URL": None},
        {"SMTP_HOST": ""},
        {"MAIL_FROM": None},
        {"SMTP_SECURITY": "none"},
        {"ZAGREUS_ENV": "prod"},
    ],
)
def test_production_refuses_to_start_without_its_secrets(changes):
    with pytest.raises(ValueError):
        Settings.from_env(production(**changes))
