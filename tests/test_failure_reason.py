import httpx
import pytest

from assistant.errors import customer_message_for, failure_reason_for


# One fixed word per kind of failure, so a report can count them. The error text is never used: it can echo the customer's words.
@pytest.mark.parametrize("error, expected", [
    (httpx.ReadTimeout("slow"), "model_timeout"),
    (httpx.ConnectTimeout("slow"), "model_timeout"),
    (httpx.ConnectError("refused"), "model_unreachable"),
    (httpx.HTTPStatusError("500", request=httpx.Request("POST", "http://model"), response=httpx.Response(500)), "model_error"),
    (RuntimeError("anything else"), "unexpected_error"),
])
def test_each_kind_of_failure_gets_its_own_fixed_word(error, expected):
    assert failure_reason_for(error) == expected


# A slow model and a dead one tell the customer different things; anything unknown gets the general sentence
def test_a_timeout_tells_the_customer_it_is_slow_not_down():
    assert "longer than usual" in customer_message_for("model_timeout")
    assert "unavailable" in customer_message_for("model_unreachable")
    assert customer_message_for("model_unreachable") == customer_message_for("model_error")
    assert "our side" in customer_message_for("unexpected_error")
    assert "our side" in customer_message_for("a word nobody has heard of")
