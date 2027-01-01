"""The API routes. Run with `uvicorn server.app:create_app --factory`."""

import asyncio
import json
import logging
import re
import threading
import traceback
import uuid
from contextlib import asynccontextmanager
from datetime import UTC, datetime
from typing import Annotated
from urllib.error import URLError

from fastapi import BackgroundTasks, Depends, FastAPI, Request
from fastapi.concurrency import run_in_threadpool
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse, RedirectResponse, Response
from psycopg import OperationalError
from psycopg.types.json import Jsonb
from starlette.exceptions import HTTPException

from analysis.config import EXERCISES
from server import auth, db, quota
from server.points import InvalidPointsError, points_hash, validate
from server.report import analyze, exercises
from server.settings import TERMS_VERSION, Settings

log = logging.getLogger("zagreus")

MAX_POINTS_BYTES = 5_000_000
MAX_BODY_BYTES = 10_000
SESSION_COOKIE = "zagreus_session"
ANON_COOKIE = "zagreus_anon"
TERMS_COOKIE = "zagreus_terms"
OAUTH_COOKIE = "zagreus_oauth"
PURGE_INTERVAL_S = 3600
# A bare address: none of the header syntax that would make `x<ana@corp.com>`
# send to someone else, and nothing that breaks the database.
EMAIL = re.compile(r"[A-Za-z0-9!#$%&'*+/=?^_`{|}~.-]+@[A-Za-z0-9.-]+\.[A-Za-z0-9-]+")

MESSAGES = {
    "points": "No pudimos leer los datos de la serie. Volvé a analizar el video.",
    "content_type": "No pudimos leer el pedido. Recargá la página.",
    "too_large": "La serie es demasiado grande.",
    "origin": "No pudimos validar el origen del pedido. Recargá la página.",
    "terms": "Aceptá los términos para analizar una serie.",
    "session": "Entrá a tu cuenta para continuar.",
    "rate": "Hiciste demasiados pedidos. Esperá unos minutos.",
    "email": "Revisá la dirección de correo.",
    "token": "El enlace venció o ya se usó. Pedí uno nuevo.",
    "not_found": "No encontramos lo que pediste.",
    "server": "Algo falló de nuestro lado. Probá de nuevo.",
}


class ApiError(Exception):
    def __init__(self, status: int, code: str, message: str | None = None):
        self.status, self.code = status, code
        self.message = message or MESSAGES[code]


def _error(status: int, code: str, message: str | None = None) -> JSONResponse:
    body = {"error": {"code": code, "message": message or MESSAGES[code]}}
    return JSONResponse(body, status)


def _out_of_quota(status: dict) -> ApiError:
    if status["kind"] == "account":
        message = (
            "Usaste los análisis de hoy. Se renuevan a la medianoche de Argentina."
        )
    elif status["resets_at"]:
        message = (
            "Se alcanzó el límite de hoy para tu conexión. Probá mañana o entrá "
            "con tu cuenta."
        )
    else:
        message = "Usaste tus análisis sin cuenta. Creá una cuenta para seguir."
    return ApiError(403, "quota", message)


def _body(limit: int):
    """The raw body, refused as soon as it passes the limit."""

    async def read(request: Request) -> bytes:
        data = bytearray()
        async for chunk in request.stream():
            data += chunk
            if len(data) > limit:
                raise ApiError(413, "too_large")
        content_type = request.headers.get("content-type", "").partition(";")[0]
        if data and content_type.strip().lower() != "application/json":
            raise ApiError(400, "content_type")
        return bytes(data)

    return Depends(read)


def _object(raw: bytes, code: str) -> dict:
    try:
        data = json.loads(raw or b"{}")
    except (ValueError, RecursionError) as e:
        raise ApiError(400, code) from e
    if not isinstance(data, dict):
        raise ApiError(400, code)
    return data


SmallBody = Annotated[bytes, _body(MAX_BODY_BYTES)]
PointsBody = Annotated[bytes, _body(MAX_POINTS_BYTES)]


def create_app(settings: Settings | None = None) -> FastAPI:
    s = settings or Settings.from_env()
    limiter = auth.RateLimiter()
    slots = threading.BoundedSemaphore(s.analysis_slots)

    def purge() -> None:
        try:
            with db.connect(s.database_url) as conn:
                db.purge(conn, datetime.now(UTC))
        except Exception as e:  # noqa: BLE001  # the next round retries
            log.error("could not purge old data: %s", type(e).__name__)

    async def purge_regularly() -> None:
        while True:
            await asyncio.sleep(PURGE_INTERVAL_S)
            await run_in_threadpool(purge)

    @asynccontextmanager
    async def lifespan(_: FastAPI):
        db.init(s.database_url)
        exercises()  # a broken rule file or catalog fails here, not on a request
        purge()
        task = asyncio.create_task(purge_regularly())
        yield
        task.cancel()

    app = FastAPI(lifespan=lifespan, docs_url=None, redoc_url=None, openapi_url=None)
    app.state.settings = s
    app.state.slots = slots

    def send_link(email: str, link: str) -> None:
        if not s.smtp_host and not s.production:
            log.warning("login link for development: %s", link)
            return
        try:
            auth.send_link(s, email, link)
        except OSError as e:  # smtplib's errors are OSError
            log.error("could not send a login email: %s", type(e).__name__)

    app.state.send_link = send_link

    @app.middleware("http")
    async def guard(request: Request, call_next):
        if request.method not in ("GET", "HEAD", "OPTIONS") and (
            request.headers.get("origin") != s.public_web_url
        ):
            response = _error(403, "origin")
        else:
            try:
                response = await call_next(request)
            except Exception as e:  # noqa: BLE001
                # Never the message: it can quote what the person sent.
                log.error(
                    "%s on %s\n%s",
                    type(e).__name__,
                    request.url.path,
                    "".join(traceback.format_tb(e.__traceback__)),
                )
                response = _error(500, "server")
        response.headers["Cache-Control"] = "no-store"
        return response

    # Added last, so it wraps the guard and its errors carry the CORS headers.
    app.add_middleware(
        CORSMiddleware,
        allow_origins=[s.public_web_url],
        allow_credentials=True,
        allow_methods=["GET", "POST", "DELETE"],
        allow_headers=["content-type"],
    )

    @app.exception_handler(ApiError)
    def api_error(_: Request, e: ApiError):
        return _error(e.status, e.code, e.message)

    @app.exception_handler(HTTPException)
    def http_error(_: Request, e: HTTPException):
        return _error(e.status_code, "not_found")

    def set_cookie(response, name: str, value: str, seconds: int, path: str = "/"):
        response.set_cookie(
            name,
            value,
            max_age=seconds,
            path=path,
            httponly=True,
            samesite="lax",
            secure=s.production,
        )

    def now() -> datetime:
        return datetime.now(UTC)

    def ip_of(request: Request) -> str:
        # Behind Caddy, uvicorn fills this from X-Forwarded-For (FORWARDED_ALLOW_IPS).
        return auth.ip_key(request.client.host) if request.client else ""

    def user_of(conn, request: Request) -> dict | None:
        token = request.cookies.get(SESSION_COOKIE)
        return auth.session_user(conn, token, now()) if token else None

    def require_user(conn, request: Request) -> dict:
        user = user_of(conn, request)
        if not user:
            raise ApiError(401, "session")
        return user

    def anon_of(request: Request) -> tuple[str, bool]:
        """(anonymous id, whether it still has to be sent to the browser)."""
        found = auth.unsign(s.secret_key, "anon", request.cookies.get(ANON_COOKIE))
        return (found, False) if found else (uuid.uuid4().hex, True)

    def keep_anon(response, anon_id: str, new: bool):
        if new:
            signed = auth.sign(s.secret_key, "anon", anon_id)
            set_cookie(response, ANON_COOKIE, signed, db.ANON_DAYS * 86400)
        return response

    def browser_terms(request: Request) -> bool:
        signed = request.cookies.get(TERMS_COOKIE)
        return auth.unsign(s.secret_key, "terms", signed) == TERMS_VERSION

    def accept_terms(conn, user_id: int) -> None:
        conn.execute(
            "UPDATE users SET terms_version = %s, terms_at = %s"
            " WHERE id = %s AND terms_version IS DISTINCT FROM %s",
            (TERMS_VERSION, now(), user_id, TERMS_VERSION),
        )

    def sign_in(conn, request: Request, response, user_id: int):
        if browser_terms(request):
            accept_terms(conn, user_id)
        token = auth.create_session(conn, user_id, now())
        set_cookie(response, SESSION_COOKIE, token, auth.SESSION_DAYS * 86400)
        return response

    @app.get("/api/health")
    def health():
        try:
            with db.connect(s.database_url) as conn:
                conn.execute("SELECT 1")
        except OperationalError:
            return JSONResponse({"ok": False}, 503)
        return {"ok": True}

    @app.get("/api/session")
    def session(request: Request):
        anon_id, new = anon_of(request)
        with db.connect(s.database_url) as conn:
            user = user_of(conn, request)
            ip = auth.mac(s.secret_key, "ip", ip_of(request))
            left = quota.status(conn, s, user and user["id"], anon_id, ip, now())
        accepted = (
            user["terms_version"] == TERMS_VERSION if user else browser_terms(request)
        )
        body = {
            "user": {"email": user["email"]} if user else None,
            "quota": left,
            "terms_version": TERMS_VERSION,
            "terms_accepted": accepted,
            "google": s.google,
        }
        return keep_anon(JSONResponse(body), anon_id, new)

    @app.post("/api/terms", status_code=204)
    def terms(request: Request, raw: SmallBody):
        if _object(raw, "terms").get("version") != TERMS_VERSION:
            raise ApiError(
                400, "terms", "Los términos cambiaron. Recargá la página y leelos."
            )
        with db.connect(s.database_url) as conn:
            user = user_of(conn, request)
            if user:
                accept_terms(conn, user["id"])
        response = Response(status_code=204)
        signed = auth.sign(s.secret_key, "terms", TERMS_VERSION)
        set_cookie(response, TERMS_COOKIE, signed, db.ANON_DAYS * 86400)
        return keep_anon(response, *anon_of(request))

    @app.get("/api/exercises")
    def exercise_list():
        return exercises()

    def read_series(raw: bytes):
        """(keypoints, exercise). Everything else in the body is dropped here."""
        data = _object(raw, "points")
        points, exercise = data.get("points"), data.get("exercise")
        del data
        if exercise is not None and exercise not in EXERCISES:
            raise ApiError(400, "points")
        try:
            return validate(points), exercise
        except InvalidPointsError as e:
            raise ApiError(400, "points") from e

    @app.post("/api/analyses")
    def analyses(request: Request, raw: PointsBody):
        anon_id, new = anon_of(request)
        ip = auth.mac(s.secret_key, "ip", ip_of(request))
        with db.connect(s.database_url) as conn:
            user = user_of(conn, request)
        user_id = user and user["id"]
        owner = f"u:{user_id}" if user_id else f"a:{anon_id}"
        window = s.analyses_window_s
        if not (
            limiter.allow(f"ip:{ip.hex()}", s.analyses_per_ip, window)
            and limiter.allow(owner, s.analyses_per_owner, window)
        ):
            raise ApiError(429, "rate")
        accepted = (
            user["terms_version"] == TERMS_VERSION if user else browser_terms(request)
        )
        if not accepted:
            raise ApiError(403, "terms")
        # The body is already here, so a slow upload holds no slot.
        if not slots.acquire(timeout=s.analysis_wait_s):
            raise ApiError(503, "server")
        try:
            kp, exercise = read_series(raw)
            series = points_hash(kp)
            # Checked before the engine runs, and again when charging.
            with db.connect(s.database_url) as conn:
                left = quota.status(conn, s, user_id, anon_id, ip, now())
                paid = quota.charged(conn, user_id, anon_id, series)
            if not left["remaining"] and not paid:
                raise _out_of_quota(left)
            answer = analyze(kp, exercise)
        finally:
            slots.release()

        report = answer["report"]
        with db.connect(s.database_url) as conn:
            if report:
                if not quota.charge(conn, s, user_id, anon_id, ip, series, now()):
                    raise _out_of_quota(
                        quota.status(conn, s, user_id, anon_id, ip, now())
                    )
                if user_id:
                    saved = {k: v for k, v in report.items() if k != "id"}
                    row = conn.execute(
                        "INSERT INTO history (user_id, points_hash, report)"
                        " VALUES (%s, %s, %s) ON CONFLICT (user_id, points_hash)"
                        " DO UPDATE SET report = excluded.report RETURNING id",
                        (user_id, series, Jsonb(saved)),
                    ).fetchone()
                    report["id"] = str(row["id"])
            answer["quota"] = quota.status(conn, s, user_id, anon_id, ip, now())
        return keep_anon(JSONResponse(answer), anon_id, new)

    def entries(conn, user_id: int) -> list[dict]:
        found = conn.execute(
            "SELECT id, created_at, report FROM history WHERE user_id = %s"
            " ORDER BY created_at DESC, id",
            (user_id,),
        )
        return [
            {
                "id": str(row["id"]),
                "created_at": row["created_at"].astimezone(UTC).isoformat(),
                "report": {**row["report"], "id": str(row["id"])},
            }
            for row in found
        ]

    @app.get("/api/history")
    def history(request: Request):
        with db.connect(s.database_url) as conn:
            return entries(conn, require_user(conn, request)["id"])

    @app.delete("/api/history/{entry}", status_code=204)
    def delete_entry(request: Request, entry: str):
        with db.connect(s.database_url) as conn:
            user = require_user(conn, request)
            try:
                entry_id = uuid.UUID(entry)
            except ValueError as e:
                raise ApiError(404, "not_found") from e
            deleted = conn.execute(
                "DELETE FROM history WHERE id = %s AND user_id = %s",
                (entry_id, user["id"]),
            )
            if not deleted.rowcount:
                raise ApiError(404, "not_found")
        return Response(status_code=204)

    @app.post("/api/auth/email", status_code=204)
    def email_link(request: Request, raw: SmallBody, tasks: BackgroundTasks):
        email = _object(raw, "email").get("email")
        email = email.strip().lower() if isinstance(email, str) else ""
        if len(email) > 254 or not EMAIL.fullmatch(email):
            raise ApiError(400, "email")
        window = s.emails_window_s
        if not (
            limiter.allow(f"mail-ip:{ip_of(request)}", s.emails_per_ip, window)
            and limiter.allow(f"mail:{email}", s.emails_per_address, window)
        ):
            raise ApiError(429, "rate")
        # No account lookup: the answer is the same whether it exists or not.
        with db.connect(s.database_url) as conn:
            token = auth.create_login_token(conn, email, now())
        link = f"{s.public_web_url}/entrar/confirmar#token={token}"
        tasks.add_task(app.state.send_link, email, link)

    @app.post("/api/auth/email/verify", status_code=204)
    def verify(request: Request, raw: SmallBody):
        token = _object(raw, "token").get("token")
        with db.connect(s.database_url) as conn:
            email = (
                auth.use_login_token(conn, token, now())
                if isinstance(token, str) and token.isascii()
                else None
            )
            if not email:
                raise ApiError(400, "token")
            user_id = auth.find_or_create_user(conn, email)
            return sign_in(conn, request, Response(status_code=204), user_id)

    def require_google() -> None:
        if not s.google:
            raise ApiError(404, "not_found")

    @app.get("/api/auth/google")
    def google_start():
        require_google()
        state, nonce, verifier = (auth.new_token() for _ in range(3))
        response = RedirectResponse(auth.google_url(s, state, nonce, verifier), 302)
        # token_urlsafe has no dot or tilde, so ~ separates and . signs.
        value = f"{state}~{nonce}~{verifier}~{int(now().timestamp()) + 600}"
        signed = auth.sign(s.secret_key, "oauth", value)
        set_cookie(response, OAUTH_COOKIE, signed, 600, "/api/auth")
        return response

    @app.get("/api/auth/google/callback")
    def google_callback(request: Request, code: str = "", state: str = ""):
        require_google()
        signed = request.cookies.get(OAUTH_COOKIE)
        value = auth.unsign(s.secret_key, "oauth", signed)
        failed = RedirectResponse(f"{s.public_web_url}/entrar?error=google", 302)
        failed.delete_cookie(OAUTH_COOKIE, path="/api/auth")
        if not value:
            return failed
        expected, nonce, verifier, expires = value.split("~")
        if state.encode() != expected.encode() or int(expires) < now().timestamp():
            return failed
        try:
            token = auth.google_exchange(s, code, verifier)
            claims = auth.google_claims(token, s.google_client_id, nonce, now())
        except (URLError, OSError, ValueError, KeyError) as e:
            log.warning("google sign-in failed: %s", type(e).__name__)
            return failed
        with db.connect(s.database_url) as conn:
            user_id = auth.google_user(conn, *claims)
            where = "/" if user_id else "/entrar?error=google_email"
            response = RedirectResponse(f"{s.public_web_url}{where}", 302)
            response.delete_cookie(OAUTH_COOKIE, path="/api/auth")
            return sign_in(conn, request, response, user_id) if user_id else response

    @app.post("/api/auth/logout", status_code=204)
    def logout(request: Request):
        token = request.cookies.get(SESSION_COOKIE)
        if token:
            with db.connect(s.database_url) as conn:
                conn.execute(
                    "DELETE FROM sessions WHERE token_hash = %s",
                    (auth.hash_token(token),),
                )
        response = Response(status_code=204)
        response.delete_cookie(SESSION_COOKIE)
        return response

    @app.get("/api/account/export")
    def export(request: Request):
        with db.connect(s.database_url) as conn:
            user = require_user(conn, request)
            uses = conn.execute(
                "SELECT created_at FROM uses WHERE user_id = %s ORDER BY created_at",
                (user["id"],),
            ).fetchall()
            history = entries(conn, user["id"])
        stamp = user["terms_at"]
        body = {
            "account": {
                "email": user["email"],
                "created_at": user["created_at"].astimezone(UTC).isoformat(),
                "google_linked": user["google_sub"] is not None,
                "terms_version": user["terms_version"],
                "terms_at": stamp and stamp.astimezone(UTC).isoformat(),
            },
            "uses": [u["created_at"].astimezone(UTC).isoformat() for u in uses],
            "history": history,
        }
        headers = {"Content-Disposition": 'attachment; filename="zagreus.json"'}
        return JSONResponse(body, headers=headers)

    @app.delete("/api/account", status_code=204)
    def delete_account(request: Request):
        with db.connect(s.database_url) as conn:
            user = require_user(conn, request)
            conn.execute("DELETE FROM login_tokens WHERE email = %s", (user["email"],))
            # Anonymous uses from this browser, or of series in this account, keep
            # counting but no longer say which series or from which IP.
            anon_id, _ = anon_of(request)
            conn.execute(
                "UPDATE uses SET points_hash = uuid_send(gen_random_uuid()),"
                " ip_hash = NULL WHERE user_id IS NULL AND (owner = %s OR points_hash"
                " IN (SELECT points_hash FROM history WHERE user_id = %s))",
                (f"a:{anon_id}", user["id"]),
            )
            # Sessions, uses and history go with it.
            conn.execute("DELETE FROM users WHERE id = %s", (user["id"],))
        response = Response(status_code=204)
        response.delete_cookie(SESSION_COOKIE)
        return response

    return app
