import pytest
from sqlalchemy import text
from sqlmodel import Session

from assistant.action_types import HandoffStatus
from assistant.clients.support_queue import TicketCreationError
from assistant.database import engine
from assistant.models import SupportHandoff
from assistant.repositories.support_handoffs import SupportHandoffRepository
from assistant.services.handoff_sender import send_waiting_handoffs


@pytest.fixture(autouse=True)
def empty_table():
    with Session(engine) as session:
        session.exec(text("TRUNCATE support_handoffs"))
        session.commit()


# A ticket system that records what it was asked and fails for the references it is told to fail
class FakeQueue:
    def __init__(self, fail_for=(), crash_for=()):
        self.fail_for = set(fail_for)
        self.crash_for = set(crash_for)
        self.asked = []

    def open_ticket(self, reference: int, reason: str) -> str:
        self.asked.append(reference)
        if reference in self.crash_for:
            raise RuntimeError("a bug, not a refusal")
        if reference in self.fail_for:
            raise TicketCreationError("ConnectError")
        return f"https://tickets.test/{reference}"


def save_handoffs(*references, failed_attempts=0):
    with Session(engine) as db:
        for reference in references:
            db.add(SupportHandoff(reference=reference, customer_id_hash="maya", reason=f"reason {reference}", failed_attempts=failed_attempts))
        db.commit()


def stored(reference: int) -> SupportHandoff:
    with Session(engine) as db:
        return db.get(SupportHandoff, reference)


def send(queue) -> tuple[int, int]:
    with Session(engine) as db:
        return send_waiting_handoffs(db, SupportHandoffRepository(db), queue)


def test_a_waiting_handoff_becomes_a_sent_ticket_with_its_link():
    save_handoffs(1)
    assert send(FakeQueue()) == (1, 0)
    assert (stored(1).status, stored(1).ticket_url) == (HandoffStatus.SENT, "https://tickets.test/1")


# A refusal leaves it waiting and counts the attempt, so the next run tries again
def test_a_failure_leaves_it_waiting_and_is_counted():
    save_handoffs(1, 2)
    assert send(FakeQueue(fail_for=[1])) == (1, 1)
    assert (stored(1).status, stored(1).failed_attempts) == (HandoffStatus.WAITING, 1)
    assert stored(2).status == HandoffStatus.SENT


def test_the_next_run_retries_only_what_is_still_waiting():
    save_handoffs(1, 2)
    send(FakeQueue(fail_for=[1]))
    queue = FakeQueue()
    assert send(queue) == (1, 0)
    assert queue.asked == [1]


# After five failures it is left for a person, instead of being retried for ever
def test_a_handoff_that_keeps_failing_is_left_alone():
    save_handoffs(1, failed_attempts=5)
    queue = FakeQueue()
    assert send(queue) == (0, 0)
    assert queue.asked == []


# If the sender crashes part-way, tickets already opened stay recorded, so the next run does not open them twice
def test_a_crash_part_way_does_not_forget_tickets_already_opened():
    save_handoffs(1, 2, 3)
    with pytest.raises(RuntimeError):
        send(FakeQueue(crash_for=[3]))
    assert [stored(r).status for r in (1, 2, 3)] == [HandoffStatus.SENT, HandoffStatus.SENT, HandoffStatus.WAITING]
    queue = FakeQueue()
    send(queue)
    assert queue.asked == [3]
