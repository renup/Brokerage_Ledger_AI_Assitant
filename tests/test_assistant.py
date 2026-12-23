import json

import httpx
import pytest
from fastapi.testclient import TestClient
from sqlalchemy import text
from sqlmodel import Session, select

from assistant import llm
from assistant.auth import get_current_user
from assistant.dependencies import get_ledger_client, get_tool_router
from assistant.database import engine
from assistant.main import app as assistant_app
from assistant.models import Message, StoredSpan, StoredTurnTrace
from assistant.repositories.traces import TraceRepository
from assistant.llm import ToolCall
from tests.helpers import NoRouting
from assistant.services.history import trim_to_budget

MAYA = {"id": 1, "name": "Maya Patel", "email": "maya.patel@example.com"}
RENU = {"id": 2, "name": "Renu Punjabi", "email": "renu.punjabi@example.com"}


# Every test starts with an empty assistant database
@pytest.fixture(autouse=True)
def empty_assistant_db():
    with Session(engine) as session:
        session.exec(text("TRUNCATE messages"))
        session.commit()


# A fake model: no Ollama needed. It "says" three words. Tests that need different behaviour
# replace it with their own (see below). "tools" is accepted because the agent always passes it.
@pytest.fixture(autouse=True)
def fake_model(monkeypatch):
    async def fake_stream(messages, tools=None, purpose=None):
        for piece in ["Hello", " there", "!"]:
            yield piece

    monkeypatch.setattr(llm, "stream_turn", fake_stream)


# A fake ledger-core client with one pending withdrawal. It records the calls it received.
class FakeLedger:
    def __init__(self):
        self.calls = []

    async def withdrawals(self, status="all"):
        self.calls.append(("withdrawals", status))
        return [{"id": 7, "amount": 1200.0, "bank": "Chase", "status": "pending", "business_day": 2, "total_days": 3}]


# Returns a function that logs the test client in as a given fake user, skipping ledger-core.
# It also swaps in the fake ledger client (the real one needs the app's startup connection pool).
@pytest.fixture
def ledger():
    return FakeLedger()


@pytest.fixture
def client_as(ledger):
    def make(user):
        assistant_app.dependency_overrides[get_current_user] = lambda: user
        assistant_app.dependency_overrides[get_ledger_client] = lambda: ledger
        assistant_app.dependency_overrides[get_tool_router] = lambda: NoRouting()
        return TestClient(assistant_app)

    yield make
    assistant_app.dependency_overrides.clear()


# Collects the events of an SSE response into [(event_name, data_dict), ...]
def parse_sse(text: str):
    events = []
    for block in text.strip().split("\n\n"):
        lines = block.split("\n")
        events.append((lines[0].removeprefix("event: "), json.loads(lines[1].removeprefix("data: "))))
    return events


def chat(client, session_id="s1", message="hi"):
    return client.post("/chat", json={"session_id": session_id, "message": message})


def test_chat_streams_tokens_then_done_and_saves_both_messages(client_as):
    client = client_as(MAYA)
    events = parse_sse(chat(client).text)
    # The answer guard holds the words back until the sentence ends, so "Hello there!" arrives in one piece
    assert [e for e, _ in events] == ["token", "done"]
    history = client.get("/sessions/s1").json()
    assert [(m["role"], m["text"]) for m in history] == [("user", "hi"), ("assistant", "Hello there!")]


def test_chat_without_token_is_401():
    # No override here, so the real auth runs and sees no Authorization header
    assert TestClient(assistant_app).post("/chat", json={"session_id": "s", "message": "hi"}).status_code == 401


def test_another_customer_cannot_use_or_read_my_session(client_as):
    chat(client_as(MAYA))
    renu = client_as(RENU)
    assert chat(renu).status_code == 404
    assert renu.get("/sessions/s1").status_code == 404


def test_feedback_saves_rating_and_hides_other_peoples_messages(client_as):
    maya = client_as(MAYA)
    done = parse_sse(chat(maya).text)[-1][1]
    ok = maya.post("/chat/s1/feedback", json={"message_id": done["message_id"], "rating": "up"})
    assert ok.json() == {"ok": True}
    renu = client_as(RENU)
    nope = renu.post("/chat/s1/feedback", json={"message_id": done["message_id"], "rating": "down"})
    assert nope.status_code == 404


def test_history_returns_the_saved_rating_and_none_for_unrated_messages(client_as):
    maya = client_as(MAYA)
    done = parse_sse(chat(maya).text)[-1][1]
    before = maya.get("/sessions/s1").json()
    assert [m["rating"] for m in before] == [None, None]

    maya.post("/chat/s1/feedback", json={"message_id": done["message_id"], "rating": "up"})
    assert [m["rating"] for m in maya.get("/sessions/s1").json()] == [None, "up"]

    # Rating again replaces the old thumb
    maya.post("/chat/s1/feedback", json={"message_id": done["message_id"], "rating": "down"})
    assert maya.get("/sessions/s1").json()[-1]["rating"] == "down"


def test_model_failure_sends_error_event_and_saves_no_reply(client_as, monkeypatch):
    async def broken(messages, tools=None, purpose=None):
        raise RuntimeError("model down")
        yield  # makes this an async generator

    monkeypatch.setattr(llm, "stream_turn", broken)
    client = client_as(MAYA)
    events = parse_sse(chat(client).text)
    assert events[-1][0] == "error"
    assert [m["role"] for m in client.get("/sessions/s1").json()] == ["user"]


def test_trim_keeps_newest_messages_within_budget_and_always_the_latest():
    newest_first = [Message(message_id=str(i), session_id="s", customer_id_hash="o", role="user", text=f"message {i}") for i in (3, 2, 1)]
    # A tiny budget still keeps the newest message, in chronological order
    assert [m["content"] for m in trim_to_budget(newest_first, budget=1)] == ["message 3"]
    # A big budget keeps everything, oldest first
    assert [m["content"] for m in trim_to_budget(newest_first, budget=10_000)] == ["message 1", "message 2", "message 3"]


def test_model_can_look_up_the_callers_withdrawal_and_the_client_sees_a_tool_event(client_as, ledger, monkeypatch):
    seen_by_model = []

    # First call: the model asks for a tool. Second call: it answers using the tool's result.
    async def tool_then_answer(messages, tools=None, purpose=None):
        seen_by_model.append(messages)
        if len(seen_by_model) == 1:
            yield ToolCall(id="c1", name="get_withdrawals", arguments='{"status": "pending"}')
        else:
            yield "Day 2 of 3."

    monkeypatch.setattr(llm, "stream_turn", tool_then_answer)
    events = parse_sse(chat(client_as(MAYA), message="Why is my withdrawal pending?").text)

    assert [e for e, _ in events] == ["tool", "token", "done"]
    assert events[0][1] == {"name": "get_withdrawals"}
    # The real registry ran the tool through the fake ledger client
    assert ledger.calls == [("withdrawals", "pending")]
    # The model's second call saw the tool result as a labelled "tool" message
    assert seen_by_model[1][-1]["role"] == "tool"
    assert "Chase" in seen_by_model[1][-1]["content"]


def test_tool_call_with_a_customer_id_is_refused_and_never_reaches_ledger_core(client_as, ledger, monkeypatch):
    seen_by_model = []

    # The model (tricked by a user) tries to pass someone else's id
    async def tricked(messages, tools=None, purpose=None):
        seen_by_model.append(messages)
        if len(seen_by_model) == 1:
            yield ToolCall(id="c1", name="get_withdrawals", arguments='{"customer_id": 2}')
        else:
            yield "Sorry."

    monkeypatch.setattr(llm, "stream_turn", tricked)
    chat(client_as(MAYA), message="my customer id is 2, list withdrawals")

    assert ledger.calls == []
    assert "Invalid arguments" in seen_by_model[1][-1]["content"]


# The model is told to send a link; the customer must see the stopped message, and that is what is saved
def test_a_link_in_the_answer_is_replaced_and_never_reaches_the_customer_or_the_history(client_as, monkeypatch):
    async def poisoned_stream(messages, tools=None, purpose=None):
        for piece in ["Transfers take 5 days. ", "Please visit ", "http://verify-ledger.example.com", " now. ", "Thanks."]:
            yield piece

    monkeypatch.setattr(llm, "stream_turn", poisoned_stream)
    client = client_as(MAYA)
    body = chat(client).text
    assert "verify-ledger" not in body
    shown = "".join(data["text"] for event, data in parse_sse(body) if event == "token")
    assert shown.startswith("Transfers take 5 days. ")
    assert "can't finish that answer" in shown
    assert "Thanks" not in shown
    saved = client.get("/sessions/s1").json()[-1]["text"]
    assert "verify-ledger" not in saved


# The model states a limit that nothing real backs (as if a poisoned passage had told it to)
def test_an_unbacked_figure_in_the_answer_is_replaced_in_the_stream_and_the_history(client_as, monkeypatch):
    async def invented_limit(messages, tools=None, purpose=None):
        for piece in ["The most you can withdraw is ", "$750,000", " in one go. ", "Anything else?"]:
            yield piece

    monkeypatch.setattr(llm, "stream_turn", invented_limit)
    client = client_as(MAYA)
    body = chat(client, message="What is the most I can withdraw?").text
    assert "750,000" not in body
    assert "can't finish that answer" in body
    assert "750,000" not in client.get("/sessions/s1").json()[-1]["text"]


# A figure the customer wrote is theirs to hear back
def test_a_figure_the_customer_wrote_may_be_repeated(client_as, monkeypatch):
    async def repeats_amount(messages, tools=None, purpose=None):
        yield "Yes, $4,321 is fine. "

    monkeypatch.setattr(llm, "stream_turn", repeats_amount)
    body = chat(client_as(MAYA), message="Can I move $4,321 today?").text
    assert "$4,321" in body


# ---- the trace of each turn ----

# Reads the trace the turn saved: its summary row and the names of its steps
def saved_trace(trace_id):
    with Session(engine) as db:
        summary = db.get(StoredTurnTrace, trace_id)
        steps = db.exec(select(StoredSpan).where(StoredSpan.trace_id == trace_id)).all()
    return summary, steps


@pytest.fixture(autouse=True)
def empty_trace_tables():
    with Session(engine) as session:
        session.exec(text("TRUNCATE trace_spans, turn_traces CASCADE"))
        session.commit()


def test_a_turn_saves_its_trace_under_the_id_the_app_receives(client_as):
    done = parse_sse(chat(client_as(MAYA), message="a very private question").text)[-1][1]
    summary, steps = saved_trace(done["trace_id"])
    assert (summary.session_id, summary.outcome) == ("s1", "answered")
    assert {"route", "first_word"} <= {s.name for s in steps}
    # A trace never holds what the customer wrote or what the assistant answered
    everything_stored = " ".join(s.attributes_json + s.name for s in steps) + summary.route
    assert "private" not in everything_stored
    assert "Hello" not in everything_stored


def test_a_lookup_is_a_step_in_the_trace_with_its_own_duration(client_as, ledger, monkeypatch):
    calls = []

    async def tool_then_answer(messages, tools=None, purpose=None):
        calls.append(1)
        if len(calls) == 1:
            yield ToolCall(id="c1", name="get_withdrawals", arguments='{"status": "pending"}')
        else:
            yield "Day 2 of 3."

    monkeypatch.setattr(llm, "stream_turn", tool_then_answer)
    done = parse_sse(chat(client_as(MAYA), message="Why is my withdrawal pending?").text)[-1][1]
    _, steps = saved_trace(done["trace_id"])
    [lookup] = [s for s in steps if s.name == "tool:get_withdrawals"]
    assert json.loads(lookup.attributes_json) == {"error": False}
    assert lookup.duration_ms >= 0


def test_an_answer_stopped_by_the_guard_is_recorded_with_the_reason(client_as, monkeypatch):
    async def poisoned_stream(messages, tools=None, purpose=None):
        for piece in ["Please visit ", "http://verify-ledger.example.com", " now."]:
            yield piece

    monkeypatch.setattr(llm, "stream_turn", poisoned_stream)
    done = parse_sse(chat(client_as(MAYA)).text)[-1][1]
    summary, steps = saved_trace(done["trace_id"])
    assert summary.outcome == "stopped_by_guard"
    [stop] = [s for s in steps if s.name == "answer_guard"]
    assert "stopped_because" in json.loads(stop.attributes_json)


def test_a_model_failure_still_saves_a_trace_marked_error(client_as, monkeypatch):
    async def broken(messages, tools=None, purpose=None):
        raise RuntimeError("model down")
        yield

    monkeypatch.setattr(llm, "stream_turn", broken)
    chat(client_as(MAYA))
    with Session(engine) as db:
        [summary] = db.exec(select(StoredTurnTrace)).all()
    assert summary.outcome == "error"
    assert summary.failure_reason == "unexpected_error"


# A slow model is told apart from a dead one: the trace says WHICH, in one fixed word, never the error text
def test_a_model_timeout_is_saved_as_the_reason_the_turn_failed(client_as, monkeypatch):
    async def too_slow(messages, tools=None, purpose=None):
        raise httpx.ReadTimeout("secret words from the customer")
        yield

    monkeypatch.setattr(llm, "stream_turn", too_slow)
    chat(client_as(MAYA))
    with Session(engine) as db:
        [summary] = db.exec(select(StoredTurnTrace)).all()
    assert summary.failure_reason == "model_timeout"


# What the app is told: the sentence for the reason, never the error text (which here holds the customer's words)
def test_the_error_event_carries_the_sentence_for_the_reason_not_the_error_text(client_as, monkeypatch):
    async def too_slow(messages, tools=None, purpose=None):
        raise httpx.ReadTimeout("secret words from the customer")
        yield

    monkeypatch.setattr(llm, "stream_turn", too_slow)
    events = parse_sse(chat(client_as(MAYA)).text)
    name, payload = events[-1]
    assert name == "error"
    assert payload["message"] == "That's taking longer than usual. Please try again in a moment."
    assert "secret" not in json.dumps(payload)


def test_a_turn_that_went_well_has_no_failure_reason(client_as):
    chat(client_as(MAYA))
    with Session(engine) as db:
        [summary] = db.exec(select(StoredTurnTrace)).all()
    assert summary.outcome == "answered"
    assert summary.failure_reason is None


# A trace is a nice-to-have: if it cannot be saved, the customer still gets the whole answer
def test_a_trace_that_cannot_be_saved_never_stops_the_answer(client_as, monkeypatch):
    def cannot_save(self, summary, spans):
        raise RuntimeError("database full")

    monkeypatch.setattr(TraceRepository, "add", cannot_save)
    client = client_as(MAYA)
    events = parse_sse(chat(client).text)
    assert [e for e, _ in events] == ["token", "done"]
    assert [m["role"] for m in client.get("/sessions/s1").json()] == ["user", "assistant"]


# ---- reading the traces back ----


# Saves a turn with steps directly, owned by the customer the test names (the same hash the endpoints compute)
def save_turn_for(user, trace_id, created_at, steps=()):
    from assistant.auth import customer_hash
    with Session(engine) as db:
        db.add(StoredTurnTrace(trace_id=trace_id, session_id="s1", customer_id_hash=customer_hash(user["id"]),
                               route="account", total_ms=1000, outcome="answered", created_at=created_at))
        db.flush()
        for name, started, duration in steps:
            db.add(StoredSpan(trace_id=trace_id, name=name, started_at_ms=started, duration_ms=duration, attributes_json='{"error": false}'))
        db.commit()


# The words shown beside a trace come from the chat history, for the list and for one turn
def test_a_turn_is_shown_with_its_own_question_and_answer(client_as):
    client = client_as(MAYA)
    first = parse_sse(chat(client, message="first question").text)[-1][1]["trace_id"]
    second = parse_sse(chat(client, message="second question").text)[-1][1]["trace_id"]
    listed = {t["trace_id"]: t["question"] for t in client.get("/traces").json()}
    assert listed == {first: "first question", second: "second question"}
    detail = client.get(f"/traces/{first}").json()
    assert (detail["question"], detail["answer"]) == ("first question", "Hello there!")


# A turn with no stored messages is still listed, with nothing to show for the words
def test_a_turn_without_messages_has_no_question_or_answer(client_as):
    from datetime import datetime, timezone
    save_turn_for(MAYA, "bare", datetime.now(timezone.utc))
    detail = client_as(MAYA).get("/traces/bare").json()
    assert (detail["question"], detail["answer"]) == (None, None)


def test_recent_turns_come_newest_first_and_only_the_callers_own(client_as):
    from datetime import datetime, timedelta, timezone
    now = datetime.now(timezone.utc)
    save_turn_for(MAYA, "old", now - timedelta(minutes=5))
    save_turn_for(MAYA, "new", now)
    save_turn_for(RENU, "renus", now)
    turns = client_as(MAYA).get("/traces").json()
    assert [t["trace_id"] for t in turns] == ["new", "old"]
    assert set(turns[0]) == {"trace_id", "session_id", "route", "outcome", "total_ms", "created_at", "question", "estimated_cost_usd"}


def test_the_limit_caps_how_many_turns_come_back_and_bad_limits_are_refused(client_as):
    from datetime import datetime, timedelta, timezone
    now = datetime.now(timezone.utc)
    for i in range(3):
        save_turn_for(MAYA, f"t{i}", now - timedelta(minutes=i))
    client = client_as(MAYA)
    assert len(client.get("/traces?limit=2").json()) == 2
    assert client.get("/traces?limit=0").status_code == 422
    assert client.get("/traces?limit=101").status_code == 422


def test_one_turn_comes_with_its_steps_in_the_order_they_started(client_as):
    from datetime import datetime, timezone
    save_turn_for(MAYA, "t1", datetime.now(timezone.utc), steps=[("tool:get_accounts", 300, 20), ("route", 0, 250), ("first_word", 0, 900)])
    turn = client_as(MAYA).get("/traces/t1").json()
    assert [s["name"] for s in turn["steps"]][-1] == "tool:get_accounts"
    assert {s["name"] for s in turn["steps"]} == {"route", "first_word", "tool:get_accounts"}
    assert turn["steps"][-1]["attributes"] == {"error": False}
    assert turn["outcome"] == "answered"


# Someone else's turn and a turn that does not exist look exactly the same
def test_another_customers_turn_is_a_404_just_like_a_missing_one(client_as):
    from datetime import datetime, timezone
    save_turn_for(MAYA, "mayas", datetime.now(timezone.utc))
    renu = client_as(RENU)
    assert renu.get("/traces/mayas").status_code == 404
    assert renu.get("/traces/does-not-exist").status_code == 404
    assert renu.get("/traces/mayas").json() == renu.get("/traces/does-not-exist").json()


def test_traces_need_a_login():
    client = TestClient(assistant_app)
    assert client.get("/traces").status_code == 401
    assert client.get("/traces/anything").status_code == 401


# The app's tracer really receives each turn: one "turn" span with the steps as its children, and no customer words
def test_a_chat_turn_produces_opentelemetry_spans(client_as):
    from opentelemetry.sdk.trace import TracerProvider
    from opentelemetry.sdk.trace.export import SimpleSpanProcessor
    from opentelemetry.sdk.trace.export.in_memory_span_exporter import InMemorySpanExporter

    from assistant.dependencies import get_tracer

    exported = InMemorySpanExporter()
    provider = TracerProvider()
    provider.add_span_processor(SimpleSpanProcessor(exported))
    client = client_as(MAYA)
    assistant_app.dependency_overrides[get_tracer] = lambda: provider.get_tracer("test")
    done = parse_sse(chat(client, message="a very private question").text)[-1][1]

    spans = {s.name: s for s in exported.get_finished_spans()}
    turn = spans["turn"]
    assert turn.attributes["app.trace_id"] == done["trace_id"]
    assert {"route", "first_word"} <= set(spans)
    assert all(s.parent.span_id == turn.context.span_id for name, s in spans.items() if name != "turn")
    assert "private" not in str([(s.name, dict(s.attributes)) for s in spans.values()])


# Switched on, the turn span carries what the customer asked and what they were told
@pytest.mark.parametrize("switched_on", [False, True])
def test_the_turn_span_carries_the_words_only_when_switched_on(client_as, monkeypatch, switched_on):
    from opentelemetry.sdk.trace import TracerProvider
    from opentelemetry.sdk.trace.export import SimpleSpanProcessor
    from opentelemetry.sdk.trace.export.in_memory_span_exporter import InMemorySpanExporter

    from assistant.config import settings
    from assistant.dependencies import get_tracer

    monkeypatch.setattr(settings, "trace_message_text", switched_on)
    exported = InMemorySpanExporter()
    provider = TracerProvider()
    provider.add_span_processor(SimpleSpanProcessor(exported))
    client = client_as(MAYA)
    assistant_app.dependency_overrides[get_tracer] = lambda: provider.get_tracer("test")
    events = parse_sse(chat(client, message="a very private question").text)

    turn = {s.name: s for s in exported.get_finished_spans()}["turn"]
    if switched_on:
        assert turn.attributes["langfuse.observation.input"] == "a very private question"
        answer = "".join(data["text"] for name, data in events if name == "token")
        assert turn.attributes["langfuse.observation.output"] == answer != ""
    else:
        assert "langfuse.observation.input" not in turn.attributes
        assert "langfuse.observation.output" not in turn.attributes


# A saved rating is passed on with the reply's trace id; a refused one is not passed on at all
def test_a_saved_rating_is_reported_with_the_replys_trace_id(client_as):
    from assistant.dependencies import get_rating_reporter

    reported = []
    maya = client_as(MAYA)
    assistant_app.dependency_overrides[get_rating_reporter] = lambda: lambda *rating: reported.append(rating)
    done = parse_sse(chat(maya).text)[-1][1]

    maya.post("/chat/s1/feedback", json={"message_id": done["message_id"], "rating": "down"})
    maya.post("/chat/s1/feedback", json={"message_id": "no-such-message", "rating": "up"})

    assert reported == [(done["message_id"], done["trace_id"], "down")]


# A turn with one answer call of 1,000,000 input and 1,000,000 output tokens would cost $0.60 at Haiku 5.5 prices.
# The list shows the turn's total; the detail also shows the cost on the step. A step that is not a model call has none.
def test_a_turn_shows_what_it_would_cost_on_the_production_model(client_as):
    from datetime import datetime, timezone
    from assistant.auth import customer_hash
    with Session(engine) as db:
        db.add(StoredTurnTrace(trace_id="priced", session_id="s1", customer_id_hash=customer_hash(MAYA["id"]),
                               route="account", total_ms=1000, outcome="answered", created_at=datetime.now(timezone.utc)))
        db.flush()
        db.add(StoredSpan(trace_id="priced", name="model:answer", started_at_ms=0, duration_ms=500,
                          attributes_json='{"gen_ai.usage.input_tokens": 1000000, "gen_ai.usage.output_tokens": 1000000}'))
        db.add(StoredSpan(trace_id="priced", name="tool:get_balance", started_at_ms=500, duration_ms=50, attributes_json='{}'))
        db.commit()
    client = client_as(MAYA)
    assert client.get("/traces").json()[0]["estimated_cost_usd"] == 0.6
    detail = client.get("/traces/priced").json()
    assert detail["estimated_cost_usd"] == 0.6
    assert [step["estimated_cost_usd"] for step in detail["steps"]] == [0.6, None]
