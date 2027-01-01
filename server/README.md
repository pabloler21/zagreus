# Zagreus server

The API of the web app: accounts, quotas, history and the report, computed from
pose points with the same `analysis/` and `rules/` as the rest of Zagreus. It
never receives video, and never writes points to disk, database or logs.
Feedback is experimental and is not medical advice.

## Development

```bash
uv sync
docker run -d --name zagreus-dev-pg -e POSTGRES_PASSWORD=zagreus \
  -e POSTGRES_DB=zagreus -p 127.0.0.1:5432:5432 \
  -v zagreus_dev_pg:/var/lib/postgresql postgres:18-alpine
uv run uvicorn server.app:create_app --factory --reload --port 8000
```

The web is expected at `http://localhost:4321` (`PUBLIC_WEB_URL`). Without SMTP,
the sign-in link is printed in the log. Settings are in `server/settings.py`.

The Google button only shows with credentials. In the Google Cloud console create an
OAuth client of type "Web application" with the redirect URI
`http://localhost:8000/api/auth/google/callback`, put `GOOGLE_CLIENT_ID` and
`GOOGLE_CLIENT_SECRET` in `server/.env` (ignored by git) and start the API with
`uv run --env-file server/.env uvicorn ...`.

If port 5432 is taken, publish another one and set `DATABASE_URL`.

## Tests

```bash
TEST_DATABASE_URL=postgresql://postgres:zagreus@127.0.0.1:5432/zagreus_test \
  uv run pytest tests/server
```

The tests empty that database: never point them at one with data. Without the
variable, those that need PostgreSQL are skipped.

`tests/server/app_texts.json` holds the texts the mobile app shows, so that the
web stays worded the same.

## Limits and privacy

- IP limits count an IPv4 address or an IPv6 /64.
- Do not publish an AAAA record unless the Docker network has IPv6: without it,
  every IPv6 visitor reaches the API from one address and shares one limit.
- Deleting an account and creating it again restarts its daily quota. Accepted.
- Old data is purged at startup and every hour: IP hashes after a day, expired
  links and sessions, and anonymous uses after 400 days, when their cookie is gone.

## Production

Copy `.env.example` to `.env`, fill it in, point the API domain to the server and:

```bash
docker compose --env-file server/.env -f server/compose.yaml up -d --build
```

Caddy gets the certificate. `backup.sh` makes an encrypted dump and explains how
to restore it; schedule it and test a restore before publishing.
