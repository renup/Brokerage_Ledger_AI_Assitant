from datetime import datetime

from sqlalchemy import text
from sqlmodel import Session, select

from assistant.models import StoredSpan, StoredTurnTrace


# Saves the trace of one turn: its summary row and its timed steps. Like the other repositories it never commits.
class TraceRepository:
    def __init__(self, db: Session):
        self.db = db

    # This customer's turns, newest first, for the Developer mode screen
    def list_for_customer(self, owner: str, limit: int = 20) -> list[StoredTurnTrace]:
        return list(
            self.db.exec(
                select(StoredTurnTrace)
                .where(StoredTurnTrace.customer_id_hash == owner)
                .order_by(StoredTurnTrace.created_at.desc())
                .limit(limit)
            ).all()
        )

    # One of this customer's turns with its steps in the order they started. None if there is no such turn
    # OR it belongs to someone else: the caller cannot tell the two apart.
    def get_for_customer(self, trace_id: str, owner: str) -> tuple[StoredTurnTrace, list[StoredSpan]] | None:
        turn = self.db.exec(
            select(StoredTurnTrace).where(StoredTurnTrace.trace_id == trace_id, StoredTurnTrace.customer_id_hash == owner)
        ).first()
        if turn is None:
            return None
        steps = self.db.exec(
            select(StoredSpan).where(StoredSpan.trace_id == trace_id).order_by(StoredSpan.started_at_ms, StoredSpan.id)
        ).all()
        return turn, list(steps)

    # How long each kind of step takes, across every customer's turns since "since": typical (median), slow
    # (95th percentile) and worst. Numbers and step names only, no customer data. Slowest typical step first.
    def timing_by_step(self, since: datetime) -> list[tuple]:
        return list(self.db.execute(text("""
            select s.name, count(*) as how_many,
                   percentile_cont(0.5) within group (order by s.duration_ms) as median_ms,
                   percentile_cont(0.95) within group (order by s.duration_ms) as p95_ms,
                   max(s.duration_ms) as worst_ms
            from trace_spans s join turn_traces t on t.trace_id = s.trace_id
            where t.created_at >= :since
            group by s.name
            order by median_ms desc
        """), {"since": since}).all())

    # How many turns ended each way (answered, stopped_by_guard, error)
    def outcome_counts(self, since: datetime) -> list[tuple]:
        return list(self.db.execute(text("""
            select outcome, count(*) from turn_traces where created_at >= :since group by outcome order by 2 desc
        """), {"since": since}).all())

    # Of the replies the customer rated since "since": how many were rated, and how many got a thumbs down
    def thumbs_since(self, since: datetime) -> tuple[int, int]:
        rated, down = self.db.execute(text("""
            select count(*) filter (where m.rating is not null), count(*) filter (where m.rating = 'down')
            from messages m join turn_traces t on t.trace_id = m.trace_id
            where t.created_at >= :since
        """), {"since": since}).one()
        return rated, down

    def add(self, summary: StoredTurnTrace, spans: list[StoredSpan]) -> None:
        self.db.add(summary)
        # Sent to the database now (not committed): the steps point at the summary row, and the database refuses
        # a step whose summary is not there yet. Without a declared relationship SQLAlchemy would pick the order itself.
        self.db.flush()
        self.db.add_all(spans)
