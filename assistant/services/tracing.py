import time
from contextlib import contextmanager
from contextvars import ContextVar
from dataclasses import dataclass, field

from opentelemetry.trace import NoOpTracer, StatusCode, Tracer, set_span_in_context

# The attribute names Langfuse shows as a step's input and output. They hold words, so our tables never store them.
STEP_INPUT = "langfuse.observation.input"
STEP_OUTPUT = "langfuse.observation.output"

# Set while a turn span is being started, so the exported trace gets the same id as our own trace
id_of_turn_being_started: ContextVar[str | None] = ContextVar("id_of_turn_being_started", default=None)


# One timed step of a turn ("route", "tool:get_accounts", "answer_guard"), as our own tables store it
@dataclass
class Span:
    name: str
    # Milliseconds from the start of the turn to the start of this step
    started_at_ms: int
    duration_ms: int
    # Small facts about the step. Never the customer's words or a full tool result: they hold personal data.
    attributes: dict = field(default_factory=dict)


# Collects the timed steps of ONE customer message, twice over: as OpenTelemetry spans (for tools such as
# Langfuse) and in self.spans (for our own tables). Built fresh for each turn, so nothing is shared between customers.
class TurnTrace:
    # The tracer is passed in, never global. The default does nothing, so evals and tests need no setup.
    def __init__(self, trace_id: str, tracer: Tracer = NoOpTracer(), sends_message_text: bool = False):
        self.trace_id = trace_id
        self.spans: list[Span] = []
        self._tracer = tracer
        # OpenTelemetry counts time in nanoseconds
        self._turn_started_ns = time.time_ns()
        token = id_of_turn_being_started.set(trace_id)
        # The parent span that covers the whole turn
        self._turn_span = tracer.start_span("turn", start_time=self._turn_started_ns)
        id_of_turn_being_started.reset(token)
        # Our trace id, so a trace seen in another tool can be matched to our row
        self._turn_span.set_attribute("app.trace_id", trace_id)
        # Every step is started "inside" this context, which makes it a child of the turn span
        self._inside_turn = set_span_in_context(self._turn_span)
        self.sends_message_text = sends_message_text

    # Adds a step that was timed somewhere else (each tool times itself inside the agent loop). It is placed
    # so that it ends now, but never before the turn started.
    def add_step_that_ended(self, name: str, duration_ms: int, **attributes) -> None:
        ended_ns = time.time_ns()
        started_ns = max(self._turn_started_ns, ended_ns - duration_ms * 1_000_000)
        step = self._tracer.start_span(name, context=self._inside_turn, start_time=started_ns, attributes=attributes)
        step.end(end_time=ended_ns)
        self._keep_for_our_tables(name, started_ns, duration_ms, dict(attributes))

    # Labels the whole turn, so it can be filtered in Langfuse (for example "exam:outcomes")
    def tag_turn(self, *tags: str) -> None:
        self._turn_span.set_attribute("langfuse.trace.tags", list(tags))

    # Times the steps inside a "with" block. The block gets a dict it can add facts to as it learns them.
    # A step that raises is still recorded, marked error=True.
    @contextmanager
    def timed_step(self, name: str, **attributes):
        started_ns = time.time_ns()
        step = self._tracer.start_span(name, context=self._inside_turn, start_time=started_ns)
        facts = dict(attributes)
        try:
            yield facts
        except Exception:
            facts["error"] = True
            # Only the fact that it failed: an error message could hold the customer's words
            step.set_status(StatusCode.ERROR)
            raise
        finally:
            ended_ns = time.time_ns()
            # Set at the end, so facts learned during the step are included
            step.set_attributes(facts)
            step.end(end_time=ended_ns)
            self._keep_for_our_tables(name, started_ns, round((ended_ns - started_ns) / 1_000_000), facts)

    # Closes the turn span. Called once, when the trace is saved.
    def end_turn(self) -> None:
        self._turn_span.end()

    # Puts the question and answer on the turn span, only when sending words is switched on
    def attach_words_to_turn(self, question: str, answer: str) -> None:
        if self.sends_message_text:
            self._turn_span.set_attributes({STEP_INPUT: question, STEP_OUTPUT: answer})

    # The whole turn so far, in milliseconds
    def total_ms(self) -> int:
        return round((time.time_ns() - self._turn_started_ns) / 1_000_000)

    # Records one finished step in the list that becomes database rows
    def _keep_for_our_tables(self, name: str, started_ns: int, duration_ms: int, attributes: dict) -> None:
        started_at_ms = round((started_ns - self._turn_started_ns) / 1_000_000)
        without_words = {key: value for key, value in attributes.items() if key not in (STEP_INPUT, STEP_OUTPUT)}
        self.spans.append(Span(name, started_at_ms, duration_ms, without_words))


# The trace of the turn being handled right now; None outside a chat turn (evals, start-up practice).
# A ContextVar holds a separate value for each request, so customers never share one.
current_turn: ContextVar[TurnTrace | None] = ContextVar("current_turn", default=None)
