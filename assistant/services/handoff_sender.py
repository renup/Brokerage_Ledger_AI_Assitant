from sqlmodel import Session

from assistant.clients.support_queue import SupportQueue, TicketCreationError
from assistant.repositories.support_handoffs import SupportHandoffRepository


# Turns every waiting hand-off into a ticket. Returns how many tickets were opened and how many failed.
# It commits after EACH one: a crash part-way must not forget a ticket that already exists, or the next run
# would open it again.
def send_waiting_handoffs(db: Session, handoffs: SupportHandoffRepository, queue: SupportQueue) -> tuple[int, int]:
    opened = 0
    failed = 0

    for handoff in handoffs.list_waiting():
        try:
            link = queue.open_ticket(handoff.reference, handoff.reason)
        except TicketCreationError:
            handoffs.count_failed_attempt(handoff)
            failed += 1
        else:
            handoffs.mark_sent(handoff, link)
            opened += 1
        db.commit()
    return opened, failed
