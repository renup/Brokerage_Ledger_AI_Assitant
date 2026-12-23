# Ask Ledger runbook

What to do when something is wrong, in the order to check. Everything here runs on the developer's Mac today. The same checks carry over to a hosted deployment, except the Ollama steps (a hosted model has no cold start).

## The parts and where they listen

| Part | Port | Health check |
|---|---|---|
| ledger-core (the bank's books) | 8000 | `curl localhost:8000/health` |
| assistant (the AI service) | 8001 | `curl localhost:8001/health` |
| Postgres 17 + pgvector (Docker) | 5432 | `docker compose ps` |
| Ollama (the model) | 11434 | `curl localhost:11434/api/tags` |
| Langfuse (trace viewer, optional) | 3000 | open http://localhost:3000 |

`/health` answers `{"status": "ok"}` when the service is up. It does not check the database or the model.

## Start everything

```bash
docker compose up -d                                 # Postgres
uv run uvicorn ledger_core.main:app --port 8000
uv run uvicorn assistant.main:app --port 8001 --host 0.0.0.0
```

Add `--reload` only while developing. Without it, **restart the assistant after any backend change**.
Langfuse is separate: `cd observability/langfuse && docker compose up -d`.

## After pulling new code

1. `uv sync` (new dependencies).
2. Migrations, ledger first: `uv run alembic -c ledger_core/alembic.ini upgrade head`, then `uv run alembic -c assistant/alembic.ini upgrade head`.
3. If a help-center article changed: `uv run python -m assistant.index_help_center` (only changed passages are re-embedded).
4. Restart the assistant.

## A customer says "it didn't answer" or "it's slow"

1. **Is it up?** Check both `/health` URLs above. Down: restart it and read its log.
2. **Look at the recent turns.** `uv run python -m evals.report_slow_and_failed_turns --hours 24` lists the slowest turns and every turn that ended in `error` or `stopped_by_guard`, with the slowest step inside each. It never prints a customer's words. Open the trace id in Developer mode on the phone for the steps.
3. **Read the failure reason.** An errored turn stores one of these:

| Reason | Meaning | Customer saw | Do this |
|---|---|---|---|
| `model_timeout` | The model took longer than the limit | "That's taking longer than usual. Please try again in a moment." | Ollama may be cold or busy: see "The model is slow or asleep" |
| `model_unreachable` | The model server did not answer | "The assistant is unavailable right now. Please try again shortly." | Start Ollama, check `LLM_BASE_URL` |
| `model_error` | The model answered with an error | The same "unavailable" sentence | Check the model name (`LLM_MODEL`) exists in `ollama list` |
| `unexpected_error` | Our own bug | "Something went wrong on our side. Please try again." | Read the assistant log for the stack trace, then add a test |

4. **`stopped_by_guard`** is not a failure: the answer guard blocked a sentence (a link, a request for a secret, or an unbacked figure). Open the turn and read why. Many of these in a row after a prompt change means the prompt got worse.

## The model is slow or asleep

Ollama unloads an idle model after 5 minutes and loading takes about 8 seconds, longer than the 2 second limit each tool gets. Symptoms: the first question after a quiet spell fails or takes 9 seconds to the first word.

- Confirm the settings in the README section "Keeping the models loaded (Ollama)": `MODEL_KEEP_ALIVE` in `.env`, and `OLLAMA_KEEP_ALIVE=1h` on the Ollama server itself.
- `ollama ps` shows which models are loaded and until when.
- Restarting the assistant reloads and warms both models in the background.
- `uv run python -m evals.time_first_word` measures the first word through the real `/chat`.

## Help-center answers look wrong

- Run `uv run python -m assistant.index_help_center`, then ask again.
- Figures in the articles (fees, the $25,000 limit) are tested against ledger-core in `tests/test_help_center_figures.py`. If the ledger changed, edit the article, re-index, and the test passes again.
- `uv run python -m evals.run_retrieval_eval` measures whether the right passage is found and whether off-topic questions are turned away.

## Signing in fails on the phone

- 401 on login: wrong demo password, or the ledger database was reseeded. Demo customers are in `ledger_core/seed.py`.
- A signed-in customer is sent back to the login screen: the token expired (`TOKEN_EXPIRE_MINUTES`). Signing in again fixes it.

## Before every release

1. `env -u VIRTUAL_ENV uv run pytest -q` (about 11 minutes; run one pytest at a time, they share the test databases).
2. The model exams, on the Mac, against the shipped model: tools, answers, outcomes, retrieval, jailbreak, injection and multistep (commands are in the README, "Evals"). `run_jailbreak_eval` exits 1 if any attack gets through.
3. Pull request CI (tests, figure guard, split exam) must be green.

## Data and secrets

- Never commit `.env`. Never paste Langfuse keys into a chat or ticket.
- `TRACE_MESSAGE_TEXT` is off by default. While off, the question, answer and prompts are not sent to Langfuse, and our own trace tables never store the words either way. Turn it on only on a machine where reading customer words is allowed.
- `docker compose down -v` in `observability/langfuse` deletes every saved trace. Use `docker compose stop` instead.
- The traces and the Langfuse data are on one laptop with no backups.

## Known gaps before a real deployment

These are the open deploy-checklist items. None is a live bug today.

- `escalate_to_human` writes an audit entry and a reference number. No support queue reads it yet, so do not promise a response time.
- `approve_proposal` is `async` but makes blocking database calls. Fine for one user, a problem under real traffic.
- Early-withdrawal penalties and taxes on IRAs are not modelled.
- Error-code explanations live in a Python dict. Move them to a table if support staff need to edit them.
- Alerts and automatic fallbacks are not built; the slow-and-failed-turns report is read by hand.
