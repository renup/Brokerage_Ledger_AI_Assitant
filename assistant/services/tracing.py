import time
from contextlib import contextmanager
from dataclasses import dataclass, field


# One timed step of a turn: "route", "help_search", "tool:get_accounts", "model", "answer_guard"
@dataclass
class Span:
    name: str
    # Milliseconds from the start of the turn to the start of this step
    started_at_ms: int
    duration_ms: int
    # Small facts about the step. Never the customer's words or a full tool result: they hold personal data.
    attributes: dict = field(default_factory=dict)


# Collects the timed steps of ONE customer message. Built fresh for each turn, so nothing is shared between customers.
class TurnTrace:
    def __init__(self, trace_id: str):
        self.trace_id = trace_id
        self.spans: list[Span] = []
        self._turn_started = time.perf_counter()

    # Adds a step that was timed somewhere else (each tool times itself inside the agent loop). It is placed
    # so that it ends now.
    def add_step_that_ended(self, name: str, duration_ms: int, **attributes) -> None:
        ended_at_ms = self.total_ms()
        self.spans.append(Span(name, max(0, ended_at_ms - duration_ms), duration_ms, dict(attributes)))

    # Times the steps inside a "with" block. The block gets a dict it can add facts to as it learns them
    # (for example how many passages the search kept). A step that raises is still recorded, marked error=True.
    @contextmanager
    def timed_step(self, name: str, **attributes):
        step_started = time.perf_counter()
        facts = dict(attributes)
        try:
            yield facts
        except Exception:
            facts["error"] = True
            raise
        finally:
            step_ended = time.perf_counter()
            self.spans.append(Span(
                name=name,
                started_at_ms=round((step_started - self._turn_started) * 1000),
                duration_ms=round((step_ended - step_started) * 1000),
                attributes=facts,
            ))

    # The whole turn so far, in milliseconds
    def total_ms(self) -> int:
        return round((time.perf_counter() - self._turn_started) * 1000)
