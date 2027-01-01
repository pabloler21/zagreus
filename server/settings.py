"""Configuration from the environment. Development has defaults, production none."""

import os
from collections.abc import Mapping
from dataclasses import dataclass

# Bump when the terms or the privacy text change: everyone accepts again.
TERMS_VERSION = "2027-01-01"


@dataclass
class Settings:
    production: bool = False
    secret_key: str = "development-only-not-a-secret"
    database_url: str = "postgresql://postgres:zagreus@localhost:5432/zagreus"
    public_web_url: str = "http://localhost:4321"
    api_public_url: str = "http://localhost:8000"
    smtp_host: str = ""
    smtp_port: int = 587
    smtp_security: str = "starttls"  # or ssl
    smtp_user: str = ""
    smtp_password: str = ""
    mail_from: str = ""
    google_client_id: str = ""
    google_client_secret: str = ""
    anonymous_limit: int = 3
    daily_limit: int = 3
    ip_daily_limit: int = 10
    # Analyses that may parse and run at once; a 5 MB body costs ~200 MB parsed.
    analysis_slots: int = 1
    analysis_wait_s: float = 5.0
    # Requests per window, whatever their outcome.
    analyses_per_owner: int = 30
    analyses_per_ip: int = 60
    analyses_window_s: int = 600
    emails_per_address: int = 5
    emails_per_ip: int = 20
    emails_window_s: int = 3600

    @property
    def google(self) -> bool:
        return bool(self.google_client_id and self.google_client_secret)

    @classmethod
    def from_env(cls, env: Mapping[str, str] = os.environ) -> "Settings":
        mode = env.get("ZAGREUS_ENV") or "development"
        if mode not in ("development", "production"):
            raise ValueError("ZAGREUS_ENV must be development or production")
        values = {
            name: type(default)(env[name.upper()])
            for name, default in vars(cls()).items()
            if name != "production" and env.get(name.upper())
        }
        settings = cls(production=mode == "production", **values)
        for name in ("public_web_url", "api_public_url"):
            setattr(settings, name, getattr(settings, name).rstrip("/"))
        if settings.smtp_security not in ("starttls", "ssl"):
            raise ValueError("SMTP_SECURITY must be starttls or ssl")
        if settings.production:
            required = (
                "secret_key",
                "database_url",
                "public_web_url",
                "api_public_url",
                "smtp_host",
                "mail_from",
            )
            missing = [n.upper() for n in required if n not in values]
            if missing:
                raise ValueError(f"missing in production: {', '.join(missing)}")
            if len(settings.secret_key) < 32:
                raise ValueError("SECRET_KEY needs at least 32 characters")
            urls = (settings.public_web_url, settings.api_public_url)
            if not all(u.startswith("https://") for u in urls):
                raise ValueError("PUBLIC_WEB_URL and API_PUBLIC_URL must be https")
        return settings
