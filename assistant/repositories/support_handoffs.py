from sqlmodel import Session, select

from assistant.action_types import HandoffStatus
from assistant.models import SupportHandoff


# The outbox of hand-offs waiting to become tickets. Like the other repositories it never commits.
class SupportHandoffRepository:
    def __init__(self, db: Session):
        self.db = db

    def add(self, handoff: SupportHandoff) -> None:
        self.db.add(handoff)

    # The hand-offs still waiting for a ticket, oldest first, so the longest wait is sent first
    def list_waiting(self, max_attempts: int = 5, limit: int = 20) -> list[SupportHandoff]:
        return list(
            self.db.exec(
                select(SupportHandoff)
                .where(SupportHandoff.status == HandoffStatus.WAITING, SupportHandoff.failed_attempts < max_attempts)
                .order_by(SupportHandoff.created_at)
                .limit(limit)
            ).all()
        )

    # A ticket now exists for this hand-off: remember its link and stop sending it
    def mark_sent(self, handoff: SupportHandoff, ticket_url: str) -> None:
        handoff.status = HandoffStatus.SENT
        handoff.ticket_url = ticket_url

    # The ticket system said no or was unreachable: count it, so a stuck hand-off is eventually left to a person
    def count_failed_attempt(self, handoff: SupportHandoff) -> None:
        handoff.failed_attempts += 1
