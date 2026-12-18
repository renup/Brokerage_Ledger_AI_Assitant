import asyncio
import json

import httpx
import pytest
from opentelemetry.sdk.trace import TracerProvider
from opentelemetry.sdk.trace.export import SimpleSpanProcessor
from opentelemetry.sdk.trace.export.in_memory_span_exporter import InMemorySpanExporter

from assistant import llm
from assistant.services.tracing import STEP_INPUT, STEP_OUTPUT, TurnTrace, current_turn

# What a model server streams back: one piece of text, then the counts in a chunk with no choices
CHUNKS = [
    {"choices": [{"delta": {"content": "Hi"}}]},
    {"choices": [], "usage": {"prompt_tokens": 31, "completion_tokens": 11, "prompt_tokens_details": {"cached_tokens": 30}},
     "timings": {"prompt_ms": 84.2}},
]


# Answers every model call from memory, so no model server is needed
@pytest.fixture
def fake_model_server(monkeypatch):
    body = "".join(f"data: {json.dumps(chunk)}\n\n" for chunk in CHUNKS) + "data: [DONE]\n\n"
    real_client = httpx.AsyncClient
    transport = httpx.MockTransport(lambda request: httpx.Response(200, text=body))
    monkeypatch.setattr(llm.httpx, "AsyncClient", lambda **kwargs: real_client(transport=transport))


async def ask(trace):
    current_turn.set(trace)
    return [piece async for piece in llm.stream_turn([{"role": "user", "content": "private words"}], purpose="router")]


def test_a_model_call_is_a_step_with_its_token_counts(fake_model_server):
    trace = TurnTrace("t1")
    assert asyncio.run(ask(trace)) == ["Hi"]
    [step] = trace.spans
    assert step.name == "model:router"
    assert step.attributes["gen_ai.usage.input_tokens"] == 31
    assert step.attributes["gen_ai.usage.output_tokens"] == 11
    assert step.attributes["app.cached_input_tokens"] == 30
    assert step.attributes["app.prompt_read_ms"] == 84
    assert "private" not in str(step.attributes)


# Evals and the start-up practice call the model with no turn to record into
def test_a_model_call_outside_a_turn_still_answers(fake_model_server):
    assert asyncio.run(ask(None)) == ["Hi"]


# With sending words switched on, the prompt and reply reach the exported span but never our own rows
def test_words_reach_the_exported_span_but_not_our_tables(fake_model_server):
    exported = InMemorySpanExporter()
    provider = TracerProvider()
    provider.add_span_processor(SimpleSpanProcessor(exported))
    trace = TurnTrace("t1", provider.get_tracer("test"), sends_message_text=True)

    asyncio.run(ask(trace))

    [sent] = exported.get_finished_spans()
    assert "private words" in sent.attributes[STEP_INPUT]
    assert sent.attributes[STEP_OUTPUT] == "Hi"
    [kept] = trace.spans
    assert STEP_INPUT not in kept.attributes and STEP_OUTPUT not in kept.attributes
    assert "private" not in str(kept.attributes)
