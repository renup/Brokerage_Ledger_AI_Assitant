from collections import defaultdict
from datetime import datetime

from sqlalchemy import text
from sqlmodel import Session, select

from assistant.models import Message, StoredSpan, StoredTurnTrace

# Saves the trace of one turn: its summary row and its timed steps. Like the other repositories it never commits.
class TraceRepository:
    def __init__(self, db: Session):
        self.db = db

    # This customer's turns, newest first, for the Developer mode screen
    def list_for_customer(self, owner: str, limit: int = 20) -> list[tuple[StoredTurnTrace, str | None]]:
        # The customer's latest message in that chat when the turn was saved, fetched in the same query
        question = (
            select(Message.text)
            .where(
                Message.session_id == StoredTurnTrace.session_id,
                Message.customer_id_hash == StoredTurnTrace.customer_id_hash,
                Message.role == "user",
                Message.created_at <= StoredTurnTrace.created_at
            )
            .order_by(Message.created_at.desc())
            .limit(1)
            .correlate(StoredTurnTrace)
            .scalar_subquery()
        )
        rows = self.db.exec(
                select(StoredTurnTrace, question)
                .where(StoredTurnTrace.customer_id_hash == owner)
                .order_by(StoredTurnTrace.created_at.desc())
                .limit(limit)
                ).all()
        return [(turn, asked) for turn, asked in rows]

    # The words on both sides of one turn: what the customer asked and the reply saved under its trace id
    def question_and_answer_for_turn(self, turn: StoredTurnTrace) -> tuple[str | None, str | None]:
        question = self.db.exec(
            select(Message.text)
            .where(
                Message.session_id == turn.session_id,
                Message.customer_id_hash == turn.customer_id_hash,
                Message.role == "user",
                Message.created_at <= turn.created_at
            )
            .order_by(Message.created_at.desc())
        ).first()

        answer = self.db.exec(
            select(Message.text).where(Message.trace_id == turn.trace_id, Message.customer_id_hash == turn.customer_id_hash)
        ).first()
        return question, answer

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

    # The model-call steps of several turns at once, grouped by turn, to price each turn without one query per turn
    def model_steps_for_turns(self, trace_ids: list[str]) -> dict[str, list[StoredSpan]]:
        steps = self.db.exec(
            select(StoredSpan).where(StoredSpan.trace_id.in_(trace_ids), StoredSpan.name.like("model:%"))
        ).all()
        grouped = defaultdict(list)
        for step in steps:
            grouped[step.trace_id].append(step)
        return grouped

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
