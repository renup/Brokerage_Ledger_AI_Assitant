# Domain errors: things that go wrong in OUR business logic, described without any web words.
# Services raise these; main.py translates them into HTTP responses in one place.
# That keeps services reusable (a CLI or a test can use them) and routers free of try/except.

import httpx

# The thing asked for doesn't exist OR belongs to someone else. We deliberately use the
# same error for both, so a caller can't discover that another customer's data exists.
class NotFoundError(Exception):
    pass

# The proposal's 24 hours have passed
class ActionExpiredError(Exception):
    pass


# The proposal was already approved, rejected, expired or finished (including: you lost a double tap)
class ActionAlreadyDecidedError(Exception):
    pass


# The customer approved, but the world changed since the proposal was made
# (e.g. the transfer is no longer failed), so doing it now would be wrong
class ActionNotPossibleError(Exception):
    pass


# Turns whatever went wrong into one fixed word for the trace. Never the error text, because it can echo the customer's words.
def failure_reason_for(error: Exception) -> str:
    if isinstance(error, httpx.TimeoutException):
        return "model_timeout"
    if isinstance(error, httpx.ConnectError):
        return "model_unreachable"
    if isinstance(error, httpx.HTTPStatusError):
        return "model_error"
    return "unexpected_error"


# The sentence the customer sees for each fixed failure word. Never the error text: it can echo their words.
def customer_message_for(failure_reason: str) -> str:
    if failure_reason == "model_timeout":
        return "That's taking longer than usual. Please try again in a moment."
    if failure_reason in ("model_unreachable", "model_error"):
        return "The assistant is unavailable right now. Please try again shortly."
    return "Something went wrong on our side. Please try again."
