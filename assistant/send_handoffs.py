from sqlmodel import Session

from assistant.clients.support_queue import GitHubIssueQueue
from assistant.config import settings
from assistant.database import engine
from assistant.repositories.support_handoffs import SupportHandoffRepository
from assistant.services.handoff_sender import send_waiting_handoffs


# Run it by hand or from a scheduler: uv run python -m assistant.send_handoffs
# Exit code 1 means some tickets failed and will be retried on the next run.
def main() -> int:
    if not settings.support_ticket_repo or not settings.support_ticket_token:
        print("Tickets are not set up (SUPPORT_TICKET_REPO or SUPPORT_TICKET_TOKEN is empty). Hand-offs stay waiting.")
        return 0
    queue = GitHubIssueQueue(settings.support_ticket_repo, settings.support_ticket_token)
    with Session(engine) as db:
        opened, failed = send_waiting_handoffs(db, SupportHandoffRepository(db), queue)
    print(f"Tickets opened: {opened}. Failed, will retry: {failed}.")
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())