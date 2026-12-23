# assistant: the AI service (port 8001). Build from the repo root:
#   docker build -f docker/assistant.Dockerfile -t ask-ledger-assistant .
FROM python:3.14-slim

COPY --from=ghcr.io/astral-sh/uv:latest /uv /usr/local/bin/uv

WORKDIR /app

COPY pyproject.toml uv.lock ./
RUN uv sync --frozen --no-dev --no-install-project

COPY assistant ./assistant

RUN useradd --create-home app
USER app

EXPOSE 8001
# Settings (database URL, model address, keys) come from environment variables at run time, never from the image.
# The first answer downloads the small tokenizer from Hugging Face into the app user's cache.
CMD ["uv", "run", "--no-sync", "uvicorn", "assistant.main:app", "--host", "0.0.0.0", "--port", "8001"]
