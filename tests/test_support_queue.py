import httpx
import pytest

from assistant.clients.support_queue import GitHubIssueQueue, TicketCreationError


# A stand-in for httpx.post that records the request and answers like GitHub. Nothing real is called.
class FakeGitHub:
    def __init__(self, status_code=201):
        self.status_code = status_code
        self.sent = None

    def post(self, url, headers, json, timeout):
        self.sent = {"url": url, "headers": headers, "json": json, "timeout": timeout}
        return httpx.Response(self.status_code, json={"html_url": "https://github.com/acme/tickets/issues/7"}, request=httpx.Request("POST", url))


def test_a_ticket_is_an_issue_with_the_reference_in_its_title(monkeypatch):
    fake = FakeGitHub()
    monkeypatch.setattr(httpx, "post", fake.post)
    link = GitHubIssueQueue("acme/tickets", "secret-token").open_ticket(42, "wants to dispute a fee")
    assert link == "https://github.com/acme/tickets/issues/7"
    assert fake.sent["url"] == "https://api.github.com/repos/acme/tickets/issues"
    assert fake.sent["json"]["title"] == "Hand-off #42"
    assert "wants to dispute a fee" in fake.sent["json"]["body"]
    assert fake.sent["headers"]["Authorization"] == "Bearer secret-token"


# The error carries only the kind of failure: never the token, which was in the request
def test_a_refusal_becomes_a_ticket_error_without_the_token(monkeypatch):
    monkeypatch.setattr(httpx, "post", FakeGitHub(status_code=403).post)
    with pytest.raises(TicketCreationError) as raised:
        GitHubIssueQueue("acme/tickets", "secret-token").open_ticket(42, "x")
    assert str(raised.value) == "HTTPStatusError"
    assert "secret-token" not in repr(raised.value)


def test_an_unreachable_github_becomes_a_ticket_error(monkeypatch):
    def unreachable(*args, **kwargs):
        raise httpx.ConnectError("no route")
    monkeypatch.setattr(httpx, "post", unreachable)
    with pytest.raises(TicketCreationError) as raised:
        GitHubIssueQueue("acme/tickets", "t").open_ticket(1, "x")
    assert str(raised.value) == "ConnectError"
