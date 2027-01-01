# Build from the repository root: docker build -f server/Dockerfile .
FROM ghcr.io/astral-sh/uv:0.11.1-python3.13-trixie-slim AS deps
WORKDIR /app
ENV UV_COMPILE_BYTECODE=1 UV_LINK_MODE=copy
COPY pyproject.toml uv.lock ./
# Only the server group: no MediaPipe or OpenCV.
RUN uv sync --frozen --only-group server

FROM python:3.13-slim-trixie
WORKDIR /app
COPY --from=deps /app/.venv .venv
COPY analysis analysis
COPY rules rules
COPY app/assets/catalog.yaml app/assets/catalog.yaml
COPY server server
ENV PATH=/app/.venv/bin:$PATH PYTHONDONTWRITEBYTECODE=1 ZAGREUS_ENV=production
USER 10001
EXPOSE 8000
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --start-interval=2s \
  CMD ["python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/api/health', timeout=4)"]
# One worker: the request limits live in memory. No access log: no IPs or codes on disk.
# 40 uploads of 5 MB at once fit in the memory limit; more get a 503.
CMD ["uvicorn", "server.app:create_app", "--factory", "--host", "0.0.0.0", "--port", "8000", "--workers", "1", "--no-access-log", "--limit-concurrency", "40"]
