import logging
import uuid

import httpx

from assistant.config import Settings

logger = logging.getLogger(__name__)


# Sends one pass/fail score to the trace with this id. A failure is only logged: a score is never worth breaking
# the thing it measures. "score_id" is the same for the same thing measured again, so a new value replaces the old.
def send_score_to_langfuse(settings: Settings, score_id: str, trace_id: str | None, name: str, passed: bool) -> None:
    if not (trace_id and settings.langfuse_public_key and settings.langfuse_secret_key):
        return
    score = {
        "id": score_id,
        # Langfuse knows the trace by our id written without dashes
        "traceId": uuid.UUID(trace_id).hex,
        "name": name,
        "value": 1 if passed else 0,
        "dataType": "BOOLEAN",
    }
    try:
        httpx.post(
            f"{settings.langfuse_host}/api/public/scores",
            json=score,
            auth=(settings.langfuse_public_key, settings.langfuse_secret_key),
            timeout=5,
        ).raise_for_status()
    except httpx.HTTPError:
        logger.warning("Could not send the score %s for trace %s to Langfuse", name, trace_id, exc_info=True)


# Attaches a customer's thumbs up/down to the trace of the reply they rated. Runs after the app has its response.
def report_rating_to_langfuse(settings: Settings, message_id: str, trace_id: str | None, rating: str) -> None:
    send_score_to_langfuse(settings, f"rating-{message_id}", trace_id, "customer_rating", rating == "up")
