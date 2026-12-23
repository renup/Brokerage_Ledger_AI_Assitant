from typing import Protocol

import httpx


class TicketCreationError(Exception):
    pass


# Whatever system support works in. The sender only knows this one method, so moving from GitHub Issues to
# Zendesk later means writing one new class with the same method.
class SupportQueue(Protocol):
    # Opens a ticket for one hand-off and returns the ticket's link. Raises TicketCreationError if it could not.
    def open_ticket(self, reference: int, reason: str) -> str: ...


# Tickets as issues in a private GitHub repo. GitHub has no idempotency key, so if the answer is lost after the
# issue was made, a retry makes a second one. The reference number is in the title so support can spot a duplicate.
class GitHubIssueQueue:
    def __init__(self, repo: str, token: str, timeout_seconds: float = 10.0):
        self.repo = repo
        self.token = token
        self.timeout_seconds = timeout_seconds

    def open_ticket(self, reference: int, reason: str) -> str:
        try:
            response = httpx.post(
                f"https://api.github.com/repos/{self.repo}/issues",
                headers={"Authorization": f"Bearer {self.token}", "Accept": "application/vnd.github+json"},
                json={"title": f"Hand-off #{reference}", "body": f"Reference: {reference}\n\nWhy: {reason}", "labels": ["handoff"]},
                timeout=self.timeout_seconds,
            )
            response.raise_for_status()
        except httpx.HTTPError as error:
            # Only the kind of failure is kept: the error text can carry the request, and the request carries the token
            raise TicketCreationError(type(error).__name__) from None
        return response.json()["html_url"]
