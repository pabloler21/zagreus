FROM ghcr.io/astral-sh/uv:python3.13-bookworm-slim
WORKDIR /srv
COPY pyproject.toml uv.lock ./
RUN uv export --frozen --no-dev --no-emit-project --no-emit-package mediapipe --no-emit-package opencv-python > requirements.txt && uv pip install --system -r requirements.txt
COPY server/sync.py server/sync.py
USER 65532:65532
CMD ["python", "-m", "uvicorn", "server.sync:factory", "--factory", "--host", "0.0.0.0", "--port", "8000", "--no-access-log"]
