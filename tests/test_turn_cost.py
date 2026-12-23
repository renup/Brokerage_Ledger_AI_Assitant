import json

from assistant.models import StoredSpan
from assistant.services.turn_cost import estimated_cost_of_model_call, estimated_cost_of_turn


def model_span(name: str, input_tokens=0, output_tokens=0, cached=0) -> StoredSpan:
    facts = {"gen_ai.usage.input_tokens": input_tokens, "gen_ai.usage.output_tokens": output_tokens, "app.cached_input_tokens": cached}
    return StoredSpan(trace_id="t1", name=name, started_at_ms=0, duration_ms=10, attributes_json=json.dumps(facts))


# Haiku 5.5 prices: $0.10 in and $0.50 out per million. 1,000,000 in + 1,000,000 out = $0.60
def test_a_model_call_is_priced_per_million_tokens():
    assert estimated_cost_of_model_call({"gen_ai.usage.input_tokens": 1_000_000, "gen_ai.usage.output_tokens": 1_000_000}) == 0.6


# 1,000,000 input of which 400,000 were cached: 600,000 at $0.10 plus 400,000 at $0.01 = $0.064
def test_cached_input_is_cheaper():
    cost = estimated_cost_of_model_call({"gen_ai.usage.input_tokens": 1_000_000, "app.cached_input_tokens": 400_000})
    assert round(cost, 6) == 0.064


# A step with no token counts (the call failed before the counts arrived) costs nothing
def test_a_call_without_counts_is_free():
    assert estimated_cost_of_model_call({}) == 0


# Router, guard and answer calls add up; a step that is not a model call (a tool) adds nothing
def test_a_turn_adds_up_its_model_calls_only():
    tool = StoredSpan(trace_id="t1", name="tool:get_balance", started_at_ms=0, duration_ms=5, attributes_json='{"gen_ai.usage.input_tokens": 999999}')
    spans = [model_span("model:router", 1000, 10), model_span("model:answer", 2000, 100), tool]
    expected = estimated_cost_of_model_call(json.loads(spans[0].attributes_json)) + estimated_cost_of_model_call(json.loads(spans[1].attributes_json))
    assert estimated_cost_of_turn(spans) == expected
    assert expected > 0
