import json
import logging
import uuid
from collections.abc import AsyncIterator, Callable, Iterator
from dataclasses import asdict, dataclass, field
from functools import lru_cache
from pathlib import Path

from sqlmodel import Session
from starlette.concurrency import run_in_threadpool

from opentelemetry.trace import NoOpTracer, Tracer

from assistant.config import settings
from assistant.database import new_session
from assistant.errors import NotFoundError, customer_message_for, failure_reason_for
from assistant.models import Message
from assistant.repositories.messages import MessageRepository
from assistant.repositories.actions import ActionRepository
from assistant.repositories.traces import TraceRepository
from assistant.services.trace_rows import rows_for_saving
from assistant.repositories.audit import AuditRepository
from assistant.schemas import ProposalOut
from assistant.services.agent import ToolRound, ToolStarted
from assistant.services.answer_parts import PartStarted, answer_routed_parts_in_order
from assistant.services.action_service import ActionService
from assistant.services.history import trim_to_budget
from assistant.sse import sse
from assistant.services.tool_router import ToolRouter
from assistant.services.routed_parts import route_message_as_one_request, split_and_route_message
from assistant.services.tracing import TurnTrace, current_turn
from assistant.clients.embeddings import embed_texts_for_search
from assistant.repositories.help_passages import HelpPassageRepository
from assistant.services.help_center_service import HelpCenterService
from assistant.services.passage_judge import keep_only_passages_that_answer
from assistant.services.answer_guard import AnswerGuard
from assistant.repositories.support_handoffs import SupportHandoffRepository

from assistant.clients.ledger import LedgerClient
from assistant.tools.base import ProposalSaver, ToolContext, HandoffRecorder, HelpSearcher
from assistant.tools.registry import ToolRegistry

logger = logging.getLogger(__name__)


# What the tools produced during ONE reply that the app has not been told about yet.
# The tools fill these lists while they run; after each round of lookups ChatService turns
# them into SSE events and empties them. "field(default_factory=list)" gives every reply its
# own fresh lists (a plain "= []" would share one list between all replies).
@dataclass
class PendingAnnouncements:
    # Proposals saved by the propose tools: the app shows an approval sheet for each
    proposals: list[ProposalOut] = field(default_factory=list)
    # Names of the help-center articles the search returned: the app shows them as sources
    article_names: list[str] = field(default_factory=list)


# What one turn builds up while it streams, so the helper methods can share it: the words sent to the customer, the
# lookup rounds (saved with the reply), the route, and how the turn ended.
@dataclass
class TurnProgress:
    parts: list[str] = field(default_factory=list)
    rounds: list[ToolRound] = field(default_factory=list)
    route: str = ""
    # "answered", "stopped_by_guard" or "error"
    outcome: str = "answered"


# Reads the system prompt file the first time it is needed, then reuses it
@lru_cache
def system_prompt() -> str:
    return (Path(__file__).parent.parent / "prompts" / "system.md").read_text()


# Everything the customer wrote in this conversation, one message per line, in order. Their words only: not the rules,
# not the assistant's replies, not tool results. Used to check that a value a tool acts on came from the customer.
def customer_words_in(messages: list[dict]) -> str:
    return "\n".join(m["content"] for m in messages if m["role"] == "user" and m.get("content"))


# All the chat logic. It knows nothing about HTTP: routers call it, it calls the repository
# and the model. "repo" is this request's repository; "ledger" makes calls to ledger-core as this
# caller; "registry" is the shared tool menu; "session_factory" opens a fresh database session
# for work that outlives the request (saving after a stream ends).
class ChatService:
    def __init__(
        self,
        repo: MessageRepository,
        ledger: LedgerClient,
        registry: ToolRegistry,
        router: ToolRouter,
        session_factory: Callable[[], Session] = new_session,
        # Makes the OpenTelemetry spans of each turn. The default does nothing, so the evals need no setup.
        tracer: Tracer = NoOpTracer(),
    ):
        self.repo = repo
        self.ledger = ledger
        self.registry = registry
        self.router = router
        self.session_factory = session_factory
        self.tracer = tracer

    # Step 1 of a chat turn, run during the request: check the session is allowed, save the
    # customer's message, and build what the model will see (rules + trimmed history).
    def prepare_turn(self, session_id: str, owner: str, first_name: str, text: str) -> list[dict]:
        # Is this session id already used by a DIFFERENT customer? Refuse as "not found",
        # so we don't reveal that someone else's session exists.
        if self.repo.session_owned_by_someone_else(session_id, owner):
            raise NotFoundError("Session not found")

        # Save the customer's message before replying
        self.repo.add(
            Message(message_id=str(uuid.uuid4()), session_id=session_id, customer_id_hash=owner, role="user", text=text)
        )

        # History already includes the message we just saved, so the model sees the new question too
        history = trim_to_budget(
            self.repo.list_for_session(session_id, owner, newest_first=True),
            settings.history_token_budget,
        )
        # The system message always comes first and carries the rules, with the customer's name swapped in
        rules = {"role": "system", "content": system_prompt().replace("{first_name}", first_name)}
        return [rules] + history

    # Step 2, run while the response streams: forward the model's words as SSE events,
    # then save the full reply. Yields ready-to-send SSE text.
    async def stream_reply(self, messages: list[dict], session_id: str, owner: str) -> AsyncIterator[str]:
        message_id = str(uuid.uuid4())
        trace_id = str(uuid.uuid4())
        trace = TurnTrace(trace_id, self.tracer, settings.trace_message_text)
        # The customer's new message is the last one in the conversation
        question = messages[-1]["content"]
        # Model calls made while handling this message record themselves into this trace
        current_turn.set(trace)
        progress = TurnProgress()
        # Filled by the tools while they run, announced to the app after each round
        pending = PendingAnnouncements()
        context = self._build_tool_context(session_id, owner, pending, messages)
        guard = self._guard_trusting_what_was_said(messages)

        try:
            async for event_text in self._answer_and_announce(messages, trace, context, pending, guard, progress):
                yield event_text
        except Exception as error:
            # Log the real cause for us; tell the client only something safe
            logger.exception("Model call failed (trace_id=%s)", trace_id)
            trace.attach_words_to_turn(question, "".join(progress.parts))
            await run_in_threadpool(
                self._save_trace, trace, session_id, owner, progress.route, "error", failure_reason_for(error)
            )
            yield sse("error", {"message": customer_message_for(failure_reason_for(error))})
            return

        reply = self._assemble_reply(message_id, trace_id, session_id, owner, progress.parts, progress.rounds)
        # Save in a worker thread so the (blocking) database call doesn't freeze other streams
        await run_in_threadpool(self._save_reply, reply)
        trace.attach_words_to_turn(question, "".join(progress.parts))
        await run_in_threadpool(self._save_trace, trace, session_id, owner, progress.route, progress.outcome)

        # Save first, then say "done", so a client never hears "done" about an unsaved reply
        yield sse("done", {"message_id": message_id, "trace_id": trace_id})

    # The answer guard for this turn. What the customer and the assistant already said counts as trusted:
    # an answer may repeat a figure they wrote.
    def _guard_trusting_what_was_said(self, messages: list[dict]) -> AnswerGuard:
        guard = AnswerGuard()
        for message in messages:
            if message["role"] in ("user", "assistant"):
                guard.trust_figures_in(str(message.get("content") or ""))
        return guard

    # Routes the message, then answers its parts in order, yielding ready-to-send SSE text. What the turn needs
    # afterwards (the words, the lookup rounds, the route, how it ended) is written into "progress".
    async def _answer_and_announce(
            self, messages: list[dict], trace: TurnTrace, context: ToolContext,
            pending: PendingAnnouncements, guard: AnswerGuard, progress: "TurnProgress",
    ) -> AsyncIterator[str]:
        routed_parts = await self._route_into_parts(messages, trace, progress)
        # Then answer the parts in order: a request with one part is answered exactly as before (that part's tools, one agent run)
        events = answer_routed_parts_in_order(routed_parts, messages, self.registry, context)
        # The events are the same kinds run_agent reports: words for the customer, "a tool is running", and a finished round of lookups
        async for event in events:
            if isinstance(event, ToolStarted):
                # Lets the app show "Checking your account…" while the tool works
                yield sse("tool", {"name": event.name})
            elif isinstance(event, PartStarted):
                # The part before is finished: check whatever it left unfinished under ITS rules, then start fresh
                for event_text in self._release_words(guard.release_unfinished_sentence(), trace, progress):
                    yield event_text
                # A marker in the timeline: where this part begins and the route it got. The tool steps after it belong to it.
                trace.add_step_that_ended("part", 0, position=event.position, route=event.route, fixed_reply=event.fixed_reply)
                guard.start_next_part()
            elif isinstance(event, ToolRound):
                for event_text in self._record_finished_round(event, trace, guard, pending, progress):
                    yield event_text
            else:
                for event_text in self._release_words(guard.release_completed_sentences(event.text), trace, progress):
                    yield event_text
        for event_text in self._release_words(guard.release_unfinished_sentence(), trace, progress):
            yield event_text
        if guard.stopped_because:
            progress.outcome = "stopped_by_guard"
            trace.add_step_that_ended("answer_guard", 0, stopped_because=guard.stopped_because)

    # Switched off: the whole message is one request, routed exactly as before splitting existed.
    # Switched on: cut it into its separate requests and route each (usually there is just one).
    # Writes the route into "progress" and times the step in the trace.
    async def _route_into_parts(self, messages: list[dict], trace: TurnTrace, progress: "TurnProgress") -> list:
        help_search = self._help_search_function_for_tools([])
        with trace.timed_step("route") as facts:
            if settings.split_multi_part_messages:
                routed_parts = await split_and_route_message(self.router, messages, self.registry, help_search)
            else:
                routed_parts = [await route_message_as_one_request(self.router, messages, self.registry, help_search)]
            progress.route = ",".join(sorted({group.value for part in routed_parts for group in (part.groups or ())}))
            facts["groups"] = progress.route
        return routed_parts

    # Words the guard let through: kept for the saved reply, the first one timed, and each sent to the app as a token event
    def _release_words(self, safe_texts: list[str], trace: TurnTrace, progress: "TurnProgress") -> Iterator[str]:
        for safe_text in safe_texts:
            progress.parts.append(safe_text)
            # Notes how long the customer waited for the first word: recorded once, on the first word released
            if not any(span.name == "first_word" for span in trace.spans):
                trace.add_step_that_ended("first_word", trace.total_ms())
            yield sse("token", {"text": safe_text})

    # A finished round of lookups: kept so it can be saved with the reply, timed in the trace, its figures trusted by
    # the guard, and whatever the tools produced announced to the app.
    def _record_finished_round(
            self, event: ToolRound, trace: TurnTrace, guard: AnswerGuard, pending: PendingAnnouncements,
            progress: "TurnProgress",
    ) -> list[str]:
        progress.rounds.append(event)
        # Ledger results back the figures in an answer. Help passages do NOT: a poisoned passage
        # would vouch for its own fake figure.
        for record in event.records:
            trace.add_step_that_ended(f"tool:{record.name}", record.duration_ms, error="error" in json.loads(record.result))
            if record.name != "search_help_center":
                guard.trust_figures_in(record.result)
                guard.stop_checking_turnarounds_for_this_answer()
        return self._announcements_after_round(pending)

    # Gives the tools everything they need to reach the outside world: the ledger, and one function each
    # for saving a proposal, handing off to a person and searching the help center. The two that
    # produce something to announce write into "pending".
    def _build_tool_context(self, session_id: str, owner: str, pending: PendingAnnouncements, messages: list[dict]) -> ToolContext:
        return ToolContext(
            self.ledger,
            self._proposal_saver(session_id, owner, pending.proposals),
            self._handoff_function_for_tools(session_id, owner),
            self._help_search_function_for_tools(pending.article_names),
            customer_words_in(messages),
        )

    # After a round of lookups: the SSE events for whatever the tools produced in it, then the lists are
    # emptied so the next round announces only what is new. Returns text ready to send.
    def _announcements_after_round(self, pending: PendingAnnouncements) -> list[str]:
        announcements = [sse("approval_required", p.model_dump(mode="json")) for p in pending.proposals]
        if pending.article_names:
            announcements.append(sse("sources", {"articles": list(pending.article_names)}))
        pending.proposals.clear()
        pending.article_names.clear()
        return announcements

    # Builds the assistant's reply as it will be stored
    def _assemble_reply(
            self, message_id: str, trace_id: str, session_id: str, owner: str, parts: list[str], rounds: list[ToolRound]
    ) -> Message:
        return Message(
            message_id=message_id,
            session_id=session_id,
            customer_id_hash=owner,
            role="assistant",
            text="".join(parts),
            trace_id=trace_id,
            # asdict turns the dataclasses into plain dicts that json.dumps can store
            tool_trace_json=json.dumps([asdict(r) for r in rounds]),
        )

    # Uses its OWN session: the request's session may already be closed when a stream ends
    def _save_reply(self, reply: Message) -> None:
        with self.session_factory() as db:
            MessageRepository(db).add(reply)

    # Saved in its own session, like the reply. A trace that cannot be saved is logged and dropped:
    # it must never stop a customer getting an answer.
    def _save_trace(self, trace: TurnTrace, session_id: str, owner: str, route: str, outcome: str, failure_reason: str | None = None) -> None:
        # Closes the turn span, even if saving the rows then fails
        trace.end_turn()
        try:
            summary, spans = rows_for_saving(trace,session_id, owner, route, outcome, failure_reason)
            with self.session_factory() as db:
                TraceRepository(db).add(summary, spans)
                db.commit()
        except Exception:
            logger.warning("Could not save trace %s", trace.trace_id, exc_info=True)

    # Builds the function the propose tools call to save a proposal. Like _save_reply it opens its
    # OWN database session, because the request's session may be closed while the reply streams.
    # "created" collects each saved proposal so stream_reply can tell the app about it.
    def _proposal_saver(self, session_id: str, owner: str, created: list[ProposalOut]) -> ProposalSaver:
        def save_proposal(kind, params, summary) -> ProposalOut:
            with self.session_factory() as db:
                service = ActionService(db, ActionRepository(db), AuditRepository(db), self.ledger, SupportHandoffRepository(db))
                # Turned into its public form INSIDE the "with", while the session is still open
                proposal = ProposalOut.from_action(service.create_proposal(session_id, owner, kind, params, summary))
            created.append(proposal)
            return proposal

        return save_proposal

    # Builds the function the hand-off tool calls. Like _proposal_saver it opens its own database session,
    # so the tool never sees a database.
    def _handoff_function_for_tools(self, session_id: str, owner: str) -> HandoffRecorder:
        def hand_off_and_get_reference(reason: str) -> int:
            with self.session_factory() as db:
                service = ActionService(db, ActionRepository(db), AuditRepository(db), self.ledger, SupportHandoffRepository(db))
                return service.record_handoff_with_reference_number(session_id, owner, reason)

        return hand_off_and_get_reference

    # Builds the function the help-center tool calls. Like the others it opens its own database session,
    # so the tool never sees a database. The session stays open while the question is embedded and searched (a fraction
    # of a second), and is closed before the judge checks the passages.
    # "article_names" collects the name of each article the search returned, so the app can show them as sources.
    def _help_search_function_for_tools(self, article_names: list[str]) -> HelpSearcher:
        async def look_up_passages_for_question(question: str) -> list[dict]:
            with self.session_factory() as db:
                service = HelpCenterService(db, HelpPassageRepository(db), embed_texts_for_search)
                nearby = await service.find_nearby_passages(question)
            # Outside the "with": the judge is a model call (about a second) and must not hold a database connection
            found = await keep_only_passages_that_answer(question, nearby)
            # Several passages can come from one article: keep each name once, in the order found
            for passage in found:
                if passage.article not in article_names:
                    article_names.append(passage.article)
            return [{"article": f.article, "heading": f.heading, "text": f.text, "source": f.source} for f in found]

        return look_up_passages_for_question

    # A session's messages, oldest first. Empty means "no such session, or not yours".
    def get_history(self, session_id: str, owner: str) -> list[Message]:
        messages = self.repo.list_for_session(session_id, owner)
        if not messages:
            raise NotFoundError("Session not found")
        return messages

    # Save a thumbs up/down. The repository only finds the message if all four conditions hold,
    # so any failure gives the same "not found" and reveals nothing about other people's messages.
    def rate_reply(self, session_id: str, message_id: str, owner: str, rating: str) -> str | None:
        message = self.repo.get_assistant_message(message_id, session_id, owner)
        if message is None:
            raise NotFoundError("Message not found")
        # Read before saving, which refreshes the row
        trace_id = message.trace_id
        self.repo.set_rating(message, rating)
        return trace_id
