import logging
import uuid

import httpx

from assistant.config import Settings

logger = logging.getLogger(__name__)


# Attaches a customer's thumbs up/down to the trace of the reply they rated. Runs after the app has its response,
# and a failure is only logged: the rating is already saved in our own database.
def report_rating_to_langfuse(settings: Settings, message_id: str, trace_id: str | None, rating: str) -> None:
    if not (trace_id and settings.langfuse_public_key and settings.langfuse_secret_key):
        return
    score = {
        # The same id for the same reply, so a changed rating replaces the old score
        "id": f"rating-{message_id}",
        # Langfuse knows the trace by our id written without dashes
        "traceId": uuid.UUID(trace_id).hex,
        "name": "customer_rating",
        "value": 1 if rating == "up" else 0,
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
        logger.warning("Could not send the rating for trace %s to Langfuse", trace_id, exc_info=True)
