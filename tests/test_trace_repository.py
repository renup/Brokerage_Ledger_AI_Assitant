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
        session.exec(text("TRUNCATE trace_spans, turn_traces CASCADE"))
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
