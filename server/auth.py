"""Sessions, email links, Google and request limits, with the standard library."""

import base64
import hashlib
import hmac
import ipaddress
import json
import secrets
import smtplib
import ssl
import threading
import time
import urllib.request
from collections import deque
from datetime import datetime, timedelta
from email.message import EmailMessage
from urllib.parse import urlencode

from server.settings import Settings

SESSION_DAYS = 30
LINK_MINUTES = 15
GOOGLE_AUTH = "https://accounts.google.com/o/oauth2/v2/auth"
GOOGLE_TOKEN = "https://oauth2.googleapis.com/token"
GOOGLE_ISSUERS = ("https://accounts.google.com", "accounts.google.com")


def new_token() -> str:
    return secrets.token_urlsafe(32)  # 256 bits


def hash_token(token: str) -> bytes:
    return hashlib.sha256(token.encode()).digest()


def mac(key: str, purpose: str, value: str) -> bytes:
    return hmac.digest(key.encode(), f"{purpose}:{value}".encode(), "sha256")


def sign(key: str, purpose: str, value: str) -> str:
    """For cookies. `value` must have no dot."""
    return f"{value}.{mac(key, purpose, value).hex()}"


def unsign(key: str, purpose: str, signed: str | None) -> str | None:
    value, _, _ = (signed or "").partition(".")
    expected = sign(key, purpose, value)
    return (
        value
        if hmac.compare_digest(expected.encode(), (signed or "").encode())
        else None
    )


# --- sessions and email links: only hashes are stored ---


def create_session(conn, user_id: int, now: datetime) -> str:
    token = new_token()
    conn.execute(
        "INSERT INTO sessions (token_hash, user_id, expires_at) VALUES (%s, %s, %s)",
        (hash_token(token), user_id, now + timedelta(days=SESSION_DAYS)),
    )
    return token


def session_user(conn, token: str, now: datetime) -> dict | None:
    return conn.execute(
        "SELECT users.* FROM sessions JOIN users ON users.id = sessions.user_id"
        " WHERE token_hash = %s AND expires_at > %s",
        (hash_token(token), now),
    ).fetchone()


def create_login_token(conn, email: str, now: datetime) -> str:
    token = new_token()
    conn.execute(
        "INSERT INTO login_tokens (token_hash, email, expires_at) VALUES (%s, %s, %s)",
        (hash_token(token), email, now + timedelta(minutes=LINK_MINUTES)),
    )
    return token


def use_login_token(conn, token: str, now: datetime) -> str | None:
    """The email it was sent to. Deleting it makes it single use, even at once."""
    row = conn.execute(
        "DELETE FROM login_tokens WHERE token_hash = %s AND expires_at > %s"
        " RETURNING email",
        (hash_token(token), now),
    ).fetchone()
    return row and row["email"]


def find_or_create_user(conn, email: str) -> int:
    """For an email link, which proves the address."""
    return conn.execute(
        "INSERT INTO users (email) VALUES (%s)"
        " ON CONFLICT (email) DO UPDATE SET email = excluded.email RETURNING id",
        (email,),
    ).fetchone()["id"]


def google_user(conn, sub: str, email: str, authoritative: bool) -> int | None:
    """The account for a Google sign-in. None: this email has an account that
    Google cannot vouch for, so only the email link opens it.
    """
    row = conn.execute("SELECT id FROM users WHERE google_sub = %s", (sub,)).fetchone()
    if row:
        return row["id"]
    row = conn.execute(
        "INSERT INTO users (email, google_sub) VALUES (%s, %s)"
        " ON CONFLICT (email) DO NOTHING RETURNING id",
        (email, sub),
    ).fetchone()
    if not row and authoritative:
        # Only a free slot: a linked Google id is never replaced.
        row = conn.execute(
            "UPDATE users SET google_sub = %s"
            " WHERE email = %s AND google_sub IS NULL RETURNING id",
            (sub, email),
        ).fetchone()
    return row and row["id"]


def send_link(s: Settings, email: str, link: str) -> None:
    message = EmailMessage()
    message["Subject"] = "Tu enlace para entrar a Zagreus"
    message["From"] = s.mail_from
    message["To"] = email
    message.set_content(
        f"Entrá a Zagreus con este enlace:\n\n{link}\n\n"
        f"Vence en {LINK_MINUTES} minutos y sirve una sola vez. "
        "Si no lo pediste, ignorá este correo.\n"
    )
    context = ssl.create_default_context()
    if s.smtp_security == "ssl":
        server = smtplib.SMTP_SSL(s.smtp_host, s.smtp_port, timeout=10, context=context)
    else:
        server = smtplib.SMTP(s.smtp_host, s.smtp_port, timeout=10)
    with server:
        if s.smtp_security == "starttls":
            server.starttls(context=context)
        if s.smtp_user:
            server.login(s.smtp_user, s.smtp_password)
        server.send_message(message)


# --- Google: authorization code with PKCE ---


def _base64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).decode().rstrip("=")


def _redirect_uri(s: Settings) -> str:
    return f"{s.api_public_url}/api/auth/google/callback"


def google_url(s: Settings, state: str, nonce: str, verifier: str) -> str:
    query = {
        "client_id": s.google_client_id,
        "redirect_uri": _redirect_uri(s),
        "response_type": "code",
        "scope": "openid email",
        "state": state,
        "nonce": nonce,
        "code_challenge": _base64url(hashlib.sha256(verifier.encode()).digest()),
        "code_challenge_method": "S256",
    }
    return f"{GOOGLE_AUTH}?{urlencode(query)}"


def google_exchange(s: Settings, code: str, verifier: str) -> str:
    """The ID token for an authorization code."""
    body = urlencode(
        {
            "code": code,
            "code_verifier": verifier,
            "client_id": s.google_client_id,
            "client_secret": s.google_client_secret,
            "redirect_uri": _redirect_uri(s),
            "grant_type": "authorization_code",
        }
    ).encode()
    with urllib.request.urlopen(GOOGLE_TOKEN, body, timeout=10) as response:
        return json.load(response)["id_token"]


def google_claims(
    id_token: str, client_id: str, nonce: str, now: datetime
) -> tuple[str, str, bool]:
    """(sub, email, whether Google is authoritative for the address).
    ValueError if the token is not for this sign-in.

    Authoritative means Gmail or a Google Workspace domain (`hd`). For other
    addresses the owner may have changed since Google verified them.

    The signature is not checked: the token comes straight from Google over TLS,
    which Google's OpenID Connect guide accepts for this flow.
    """
    try:
        payload = id_token.split(".")[1]
        claims = json.loads(
            base64.urlsafe_b64decode(payload + "=" * (-len(payload) % 4))
        )
        ok = (
            claims["iss"] in GOOGLE_ISSUERS
            and claims["aud"] == client_id
            and claims["exp"] > now.timestamp()
            and claims["nonce"] == nonce
            and claims["email_verified"] is True
            and claims["sub"]
        )
        if not ok:
            raise ValueError("claims")
        email = claims["email"].strip().lower()
        authoritative = email.endswith("@gmail.com") or bool(claims.get("hd"))
        return str(claims["sub"]), email, authoritative
    except (IndexError, KeyError, TypeError, AttributeError) as e:
        raise ValueError("claims") from e


# --- request limits ---


def ip_key(host: str) -> str:
    """What an IP limit counts: an IPv6 home or phone gets a whole /64."""
    try:
        address = ipaddress.ip_address(host)
    except ValueError:
        return host
    if address.version == 4:
        return host
    if address.ipv4_mapped:
        return str(address.ipv4_mapped)
    return str(ipaddress.ip_network((address, 64), strict=False))


class RateLimiter:
    # ponytail: in memory, right for the single worker; a shared store if more.
    def __init__(self) -> None:
        self._hits: dict[str, tuple[int, deque]] = {}
        self._lock = threading.Lock()

    def allow(self, key: str, limit: int, window_s: int) -> bool:
        now = time.monotonic()
        with self._lock:
            if len(self._hits) > 10_000:  # forget the idle ones
                self._hits = {
                    k: (w, q)
                    for k, (w, q) in self._hits.items()
                    if q and q[-1] > now - w
                }
            _, hits = self._hits.setdefault(key, (window_s, deque()))
            while hits and hits[0] <= now - window_s:
                hits.popleft()
            if len(hits) >= limit:
                return False
            hits.append(now)
            return True
