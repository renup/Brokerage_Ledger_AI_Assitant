import pytest
from sqlalchemy import text
from sqlmodel import Session, select

from assistant.database import engine
from assistant.models import StoredSpan, StoredTurnTrace
from assistant.repositories.traces import TraceRepository


# Every test starts with empty trace tables (spans first: they point at their trace)
@pytest.fixture(autouse=True)
def empty_trace_tables():
    with Session(engine) as session:
        session.exec(text("TRUNCATE trace_spans, turn_traces, messages CASCADE"))
        session.commit()


def make_trace(trace_id="t1") -> StoredTurnTrace:
    return StoredTurnTrace(trace_id=trace_id, session_id="s1", customer_id_hash="maya",
                           route="account,help", total_ms=1800, outcome="answered")


def make_span(trace_id="t1", name="route", started_at_ms=0, duration_ms=200) -> StoredSpan:
    return StoredSpan(trace_id=trace_id, name=name, started_at_ms=started_at_ms,
                      duration_ms=duration_ms, attributes_json='{"routed": true}')


def test_a_turn_is_saved_with_its_steps():
    with Session(engine) as db:
        TraceRepository(db).add(make_trace(), [make_span(name="route"), make_span(name="model", started_at_ms=200, duration_ms=1500)])
        db.commit()
    with Session(engine) as db:
        saved = db.get(StoredTurnTrace, "t1")
        steps = db.exec(select(StoredSpan).where(StoredSpan.trace_id == "t1").order_by(StoredSpan.started_at_ms)).all()
    assert (saved.route, saved.total_ms, saved.outcome) == ("account,help", 1800, "answered")
    assert [s.name for s in steps] == ["route", "model"]


def test_nothing_is_saved_until_the_caller_commits():
    with Session(engine) as db:
        TraceRepository(db).add(make_trace(), [make_span()])
        db.rollback()
    with Session(engine) as db:
        assert db.get(StoredTurnTrace, "t1") is None


# ---- the report queries ----

from datetime import datetime, timedelta, timezone

from assistant.models import Message


def save_turn(trace_id, outcome="answered", age=timedelta(0), steps=(), rating=None):
    with Session(engine) as db:
        trace = make_trace(trace_id)
        trace.outcome = outcome
        trace.created_at = datetime.now(timezone.utc) - age
        TraceRepository(db).add(trace, [make_span(trace_id, name, duration_ms=ms) for name, ms in steps])
        db.add(Message(message_id=f"m-{trace_id}", session_id="s1", customer_id_hash="maya", role="assistant",
                       text="x", trace_id=trace_id, rating=rating))
        db.commit()


LAST_HOUR = datetime.now(timezone.utc) - timedelta(hours=1)


def test_timing_reports_median_slow_and_worst_for_each_step_slowest_first():
    for i, ms in enumerate([100, 200, 300, 400, 1000]):
        save_turn(f"t{i}", steps=[("model", ms), ("route", 10)])
    with Session(engine) as db:
        [model, route] = TraceRepository(db).timing_by_step(LAST_HOUR)
    assert model[0] == "model" and model[1] == 5
    assert model[2] == 300 and model[4] == 1000
    assert 400 < model[3] <= 1000
    assert route[0] == "route" and route[2] == 10


def test_turns_older_than_the_window_are_left_out():
    save_turn("old", steps=[("model", 9999)], age=timedelta(hours=5))
    save_turn("new", steps=[("model", 100)])
    with Session(engine) as db:
        [model] = TraceRepository(db).timing_by_step(LAST_HOUR)
    assert model[1] == 1 and model[4] == 100


def test_outcomes_are_counted_most_common_first():
    save_turn("a"), save_turn("b"), save_turn("c", outcome="error")
    with Session(engine) as db:
        assert TraceRepository(db).outcome_counts(LAST_HOUR) == [("answered", 2), ("error", 1)]


def test_thumbs_count_only_rated_replies():
    save_turn("a", rating="up"), save_turn("b", rating="down"), save_turn("c", rating="down"), save_turn("d")
    with Session(engine) as db:
        assert TraceRepository(db).thumbs_since(LAST_HOUR) == (3, 2)


def test_an_empty_window_gives_empty_results():
    with Session(engine) as db:
        repo = TraceRepository(db)
        assert repo.timing_by_step(LAST_HOUR) == []
        assert repo.outcome_counts(LAST_HOUR) == []
        assert repo.thumbs_since(LAST_HOUR) == (0, 0)


# ---- pricing support ----

def test_model_steps_are_grouped_by_turn_and_other_steps_left_out():
    with Session(engine) as db:
        repo = TraceRepository(db)
        repo.add(make_trace("t1"), [make_span("t1", "model:answer"), make_span("t1", "tool:get_balance")])
        repo.add(make_trace("t2"), [make_span("t2", "model:router")])
        db.commit()
        grouped = repo.model_steps_for_turns(["t1", "t2"])
    assert {k: [s.name for s in v] for k, v in grouped.items()} == {"t1": ["model:answer"], "t2": ["model:router"]}
