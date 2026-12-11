from sqlmodel import Session

from assistant.models import StoredSpan, StoredTurnTrace


# Saves the trace of one turn: its summary row and its timed steps. Like the other repositories it never commits.
class TraceRepository:
    def __init__(self, db: Session):
        self.db = db

    def add(self, summary: StoredTurnTrace, spans: list[StoredSpan]) -> None:
        self.db.add(summary)
        # Sent to the database now (not committed): the steps point at the summary row, and the database refuses
        # a step whose summary is not there yet. Without a declared relationship SQLAlchemy would pick the order itself.
        self.db.flush()
        self.db.add_all(spans)
