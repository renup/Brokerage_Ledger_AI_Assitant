import asyncio
import json
import time
from datetime import datetime, timedelta, timezone

import pytest
from sqlalchemy import text
from sqlmodel import Session

from assistant.action_types import ActionKind, ActionStatus, AuditAction
from assistant.clients.ledger import LedgerUnavailableError
from assistant.database import engine
from assistant.errors import ActionAlreadyDecidedError, ActionExpiredError, NotFoundError
from assistant.repositories.actions import ActionRepository
from assistant.repositories.audit import AuditRepository
from assistant.repositories.support_handoffs import SupportHandoffRepository
from assistant.models import SupportHandoff
from assistant.action_types import HandoffStatus
from assistant.services.action_service import ActionService


@pytest.fixture(autouse=True)
def empty_tables():
    with Session(engine) as session:
        session.exec(text("TRUNCATE pending_actions, audit_log, support_handoffs"))
        session.commit()


# A fake ledger-core: one transfer whose status a test can change, and a record of retries made
class FakeLedger:
    def __init__(self, status="failed", down=False, pending_withdrawal_ids=(3,)):
        self.status = status
        self.down = down
        self.retries = []
        self.pending_withdrawal_ids = list(pending_withdrawal_ids)
        self.cancellations = []
        self.legal_name = "Maya R. Patel"
        self.name_updates = []

    async def transfer(self, transfer_id):
        if self.down:
            raise LedgerUnavailableError("down")
        return {
            "id": transfer_id, "status": self.status, "direction": "in",
            "account_type": "IRA", "other_broker": "Fidelity",
        }

    async def withdrawals(self, status="all"):
        if self.down:
            raise LedgerUnavailableError("down")
        return [{"id": i, "amount": 1200.0, "bank": "Chase", "status": "pending"} for i in self.pending_withdrawal_ids]

    async def cancel_withdrawal(self, withdrawal_id):
        self.cancellations.append(withdrawal_id)
        self.pending_withdrawal_ids.remove(withdrawal_id)
        return {"id": withdrawal_id, "status": "cancelled"}

    async def profile(self):
        if self.down:
            raise LedgerUnavailableError("down")
        return {"id": 1, "name": "Maya Patel", "legal_name": self.legal_name}

    async def update_legal_name(self, legal_name):
        self.name_updates.append(legal_name)
        self.legal_name = legal_name
        return {"id": 1, "name": "Maya Patel", "legal_name": legal_name}

    async def retry_transfer(self, transfer_id):
        self.retries.append(transfer_id)
        return {"id": transfer_id, "status": "requested"}


@pytest.fixture
def db():
    with Session(engine) as session:
        yield session


def service_for(db, ledger):
    return ActionService(db, ActionRepository(db), AuditRepository(db), ledger, SupportHandoffRepository(db))


def propose(service, owner="maya"):
    return service.create_proposal("s1", owner, ActionKind.RETRY_TRANSFER, {"transfer_id": 7}, "Resend transfer #7")


def audit_actions(service, owner="maya"):
    # list_activity is newest first; reverse it to read the story in order
    return [e.action for e in reversed(service.list_activity(owner))]


def test_proposing_changes_nothing_and_is_logged(db):
    ledger = FakeLedger()
    service = service_for(db, ledger)
    proposal = propose(service)
    assert proposal.status == ActionStatus.PROPOSED
    assert ledger.retries == []
    assert audit_actions(service) == [AuditAction.PROPOSED]


def test_approving_runs_the_change_once_and_logs_the_story(db):
    ledger = FakeLedger()
    service = service_for(db, ledger)
    proposal = propose(service)
    done = asyncio.run(service.approve_proposal(proposal.action_id, "maya"))
    assert done.status == ActionStatus.EXECUTED
    assert json.loads(done.result_json) == {"id": 7, "status": "requested"}
    assert ledger.retries == [7]
    assert audit_actions(service) == [AuditAction.PROPOSED, AuditAction.APPROVED, AuditAction.EXECUTED]


def test_approving_twice_runs_the_change_only_once(db):
    ledger = FakeLedger()
    service = service_for(db, ledger)
    proposal = propose(service)
    asyncio.run(service.approve_proposal(proposal.action_id, "maya"))
    with pytest.raises(ActionAlreadyDecidedError):
        asyncio.run(service.approve_proposal(proposal.action_id, "maya"))
    assert ledger.retries == [7]


def test_an_expired_proposal_is_not_run_and_is_marked_expired(db):
    ledger = FakeLedger()
    service = service_for(db, ledger)
    proposal = propose(service)
    # Pretend the 24 hours passed
    proposal.expires_at = proposal.expires_at - timedelta(hours=25)
    db.add(proposal)
    db.commit()
    with pytest.raises(ActionExpiredError):
        asyncio.run(service.approve_proposal(proposal.action_id, "maya"))
    assert ledger.retries == []
    assert audit_actions(service) == [AuditAction.PROPOSED, AuditAction.EXPIRED]


def test_someone_elses_proposal_looks_like_it_does_not_exist(db):
    service = service_for(db, FakeLedger())
    proposal = propose(service, owner="maya")
    with pytest.raises(NotFoundError):
        asyncio.run(service.approve_proposal(proposal.action_id, "renu"))
    with pytest.raises(NotFoundError):
        service.reject_proposal(proposal.action_id, "renu")


def test_a_stale_transfer_is_not_retried(db):
    # The transfer was fixed between the proposal and the approval
    ledger = FakeLedger(status="completed")
    service = service_for(db, ledger)
    proposal = propose(service)
    done = asyncio.run(service.approve_proposal(proposal.action_id, "maya"))
    assert done.status == ActionStatus.FAILED
    assert "completed" in json.loads(done.result_json)["reason"]
    assert ledger.retries == []


def test_ledger_core_being_down_ends_as_failed_not_an_exception(db):
    service = service_for(db, FakeLedger(down=True))
    proposal = propose(service)
    done = asyncio.run(service.approve_proposal(proposal.action_id, "maya"))
    assert done.status == ActionStatus.FAILED
    assert audit_actions(service)[-1] == AuditAction.FAILED


def test_rejecting_then_approving_is_refused(db):
    ledger = FakeLedger()
    service = service_for(db, ledger)
    proposal = propose(service)
    rejected = service.reject_proposal(proposal.action_id, "maya")
    assert rejected.status == ActionStatus.REJECTED
    with pytest.raises(ActionAlreadyDecidedError):
        asyncio.run(service.approve_proposal(proposal.action_id, "maya"))
    assert ledger.retries == []
    assert service.list_open_proposals("maya") == []


def propose_cancellation(service, withdrawal_id=3, owner="maya"):
    return service.create_proposal(
        "s1", owner, ActionKind.CANCEL_WITHDRAWAL, {"withdrawal_id": withdrawal_id}, "Cancel your $1,200.00 withdrawal to Chase"
    )


def test_approving_a_cancellation_cancels_the_withdrawal_once(db):
    ledger = FakeLedger()
    service = service_for(db, ledger)
    proposal = propose_cancellation(service)
    done = asyncio.run(service.approve_proposal(proposal.action_id, "maya"))
    assert done.status == ActionStatus.EXECUTED
    assert ledger.cancellations == [3]


def test_a_cancellation_is_not_run_if_the_withdrawal_is_no_longer_pending(db):
    # Between the proposal and the approval the withdrawal completed, so it is no longer pending
    ledger = FakeLedger(pending_withdrawal_ids=())
    service = service_for(db, ledger)
    proposal = propose_cancellation(service)
    done = asyncio.run(service.approve_proposal(proposal.action_id, "maya"))
    assert done.status == ActionStatus.FAILED
    assert "no longer pending" in json.loads(done.result_json)["reason"]
    assert ledger.cancellations == []


def propose_name_change(service, new="Maya Rose Patel", previous="Maya R. Patel", owner="maya"):
    return service.create_proposal(
        "s1", owner, ActionKind.CHANGE_NAME, {"legal_name": new, "previous_legal_name": previous}, f"Change your legal name from {previous} to {new}"
    )


def test_approving_a_name_change_updates_the_name(db):
    ledger = FakeLedger()
    service = service_for(db, ledger)
    proposal = propose_name_change(service)
    done = asyncio.run(service.approve_proposal(proposal.action_id, "maya"))
    assert done.status == ActionStatus.EXECUTED
    assert ledger.name_updates == ["Maya Rose Patel"]


def test_a_name_change_is_refused_if_the_name_changed_since_it_was_proposed(db):
    ledger = FakeLedger()
    service = service_for(db, ledger)
    proposal = propose_name_change(service)
    # Someone else changed the name between the proposal and the approval
    ledger.legal_name = "Maya Q. Patel"
    done = asyncio.run(service.approve_proposal(proposal.action_id, "maya"))
    assert done.status == ActionStatus.FAILED
    assert "has changed" in json.loads(done.result_json)["reason"]
    assert ledger.name_updates == []


def test_a_handoff_is_logged_and_its_reference_number_finds_the_entry(db):
    service = service_for(db, FakeLedger())
    reference = service.record_handoff_with_reference_number("s1", "maya", "wants to dispute a fee")
    [entry] = service.list_activity("maya")
    assert entry.id == reference
    assert (entry.action, entry.actor) == (AuditAction.HANDOFF, "agent")
    assert entry.detail == "Handed to a human: wants to dispute a fee"
    # Not shown to anyone else
    assert service.list_activity("renu") == []


# The hand-off is also queued for the ticket system, under the same reference number the customer is given
def test_a_handoff_is_queued_as_waiting_with_the_same_reference(db):
    service = service_for(db, FakeLedger())
    reference = service.record_handoff_with_reference_number("s1", "maya", "wants to dispute a fee")
    [queued] = SupportHandoffRepository(db).list_waiting()
    assert (queued.reference, queued.customer_id_hash, queued.reason) == (reference, "maya", "wants to dispute a fee")
    assert (queued.status, queued.failed_attempts, queued.ticket_url) == ("waiting", 0, None)


# Oldest first, so the longest wait is sent first; sent ones are not listed
def test_waiting_handoffs_are_listed_oldest_first_and_sent_ones_are_left_out(db):
    service = service_for(db, FakeLedger())
    # Three different chats: in one chat the later ones would count as the same request
    first = service.record_handoff_with_reference_number("s1", "maya", "first")
    second = service.record_handoff_with_reference_number("s2", "maya", "second")
    third = service.record_handoff_with_reference_number("s3", "maya", "third")
    repo = SupportHandoffRepository(db)
    repo.db.get(SupportHandoff, second).status = HandoffStatus.SENT
    db.commit()
    assert [h.reference for h in repo.list_waiting()] == [first, third]


# The model sometimes calls the hand-off tool twice in one turn: that is one request, so one reference and one ticket
def test_asking_twice_in_the_same_chat_gives_the_same_reference_and_one_ticket(db):
    service = service_for(db, FakeLedger())
    first = service.record_handoff_with_reference_number("s1", "maya", "wants to dispute a fee")
    second = service.record_handoff_with_reference_number("s1", "maya", "wants to dispute a fee")
    assert second == first
    assert [h.reference for h in SupportHandoffRepository(db).list_waiting()] == [first]


def test_another_chat_or_another_customer_gets_a_new_reference(db):
    service = service_for(db, FakeLedger())
    first = service.record_handoff_with_reference_number("s1", "maya", "a")
    other_chat = service.record_handoff_with_reference_number("s2", "maya", "b")
    other_customer = service.record_handoff_with_reference_number("s1", "renu", "c")
    assert len({first, other_chat, other_customer}) == 3


# After ten minutes it is a new request, so it gets its own reference
def test_asking_again_after_the_window_gets_a_new_reference(db):
    service = service_for(db, FakeLedger())
    first = service.record_handoff_with_reference_number("s1", "maya", "wants to dispute a fee")
    handoff = db.get(SupportHandoff, first)
    handoff.created_at = datetime.now(timezone.utc) - timedelta(minutes=11)
    db.commit()
    assert service.record_handoff_with_reference_number("s1", "maya", "wants to dispute a fee") != first


# While an approval waits on a slow database step, the server must still answer other customers. The database
# steps run in worker threads, so a task on the event loop keeps ticking. If they ran on the loop itself, the
# ticker would be frozen for the whole 0.3 seconds.
def test_a_slow_database_step_does_not_stop_the_event_loop(db, monkeypatch):
    service = service_for(db, FakeLedger())
    proposal = propose(service)
    real_claim = service._claim_for_approval

    def slow_claim(action_id, owner):
        time.sleep(0.3)
        return real_claim(action_id, owner)

    monkeypatch.setattr(service, "_claim_for_approval", slow_claim)

    async def approve_while_ticking():
        ticks = 0

        async def ticker():
            nonlocal ticks
            while True:
                await asyncio.sleep(0.02)
                ticks += 1

        ticking = asyncio.create_task(ticker())
        done = await service.approve_proposal(proposal.action_id, "maya")
        ticking.cancel()
        return done, ticks

    done, ticks = asyncio.run(approve_while_ticking())
    assert done.status == ActionStatus.EXECUTED
    assert ticks >= 8
