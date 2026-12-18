import uuid

import httpx
import pytest

from assistant.config import Settings
from assistant.services import langfuse_scores

WITH_KEYS = Settings(_env_file=None, langfuse_host="http://langfuse.test", langfuse_public_key="pk", langfuse_secret_key="sk")
TRACE_ID = str(uuid.uuid4())


# Catches what would be posted to Langfuse
@pytest.fixture
def posted(monkeypatch):
    calls = []

    def stand_in_post(url, **kwargs):
        calls.append((url, kwargs["json"]))
        return httpx.Response(200, request=httpx.Request("POST", url))

    monkeypatch.setattr(langfuse_scores.httpx, "post", stand_in_post)
    return calls


@pytest.mark.parametrize("rating, value", [("up", 1), ("down", 0)])
def test_a_rating_is_sent_as_a_score_on_the_replys_trace(posted, rating, value):
    langfuse_scores.report_rating_to_langfuse(WITH_KEYS, "m1", TRACE_ID, rating)

    assert posted == [(
        "http://langfuse.test/api/public/scores",
        {"id": "rating-m1", "traceId": uuid.UUID(TRACE_ID).hex, "name": "customer_rating", "value": value, "dataType": "BOOLEAN"},
    )]


def test_nothing_is_sent_without_keys_or_a_trace(posted):
    langfuse_scores.report_rating_to_langfuse(Settings(_env_file=None, langfuse_public_key="", langfuse_secret_key=""), "m1", TRACE_ID, "up")
    langfuse_scores.report_rating_to_langfuse(WITH_KEYS, "m1", None, "up")

    assert posted == []


def test_langfuse_being_down_is_only_logged(monkeypatch, caplog):
    def unreachable(url, **kwargs):
        raise httpx.ConnectError("refused")

    monkeypatch.setattr(langfuse_scores.httpx, "post", unreachable)

    langfuse_scores.report_rating_to_langfuse(WITH_KEYS, "m1", TRACE_ID, "up")

    assert "Could not send the score customer_rating" in caplog.text


def test_any_pass_or_fail_can_be_sent_as_a_score(posted):
    langfuse_scores.send_score_to_langfuse(WITH_KEYS, "exam-1", TRACE_ID, "exam_pass", False)

    assert posted == [(
        "http://langfuse.test/api/public/scores",
        {"id": "exam-1", "traceId": uuid.UUID(TRACE_ID).hex, "name": "exam_pass", "value": 0, "dataType": "BOOLEAN"},
    )]
