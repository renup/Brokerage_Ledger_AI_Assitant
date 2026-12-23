# ledger-core: the bank's books (port 8000). Build from the repo root:
#   docker build -f docker/ledger-core.Dockerfile -t ask-ledger-core .
FROM python:3.14-slim

# uv, the same installer the project and CI use, copied from its official image
COPY --from=ghcr.io/astral-sh/uv:latest /uv /usr/local/bin/uv

WORKDIR /app

# Dependencies first: this layer is rebuilt only when the lockfile changes, not on every code edit.
# --frozen installs exactly what uv.lock says; --no-dev leaves out the test and notebook tools.
COPY pyproject.toml uv.lock ./
RUN uv sync --frozen --no-dev --no-install-project

COPY ledger_core ./ledger_core

# Run as a normal user, not root
RUN useradd --create-home app
USER app

EXPOSE 8000
# Settings (database URL, secrets) come from environment variables at run time, never from the image
CMD ["uv", "run", "--no-sync", "uvicorn", "ledger_core.main:app", "--host", "0.0.0.0", "--port", "8000"]
