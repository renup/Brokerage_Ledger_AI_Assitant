from collections.abc import Callable
from functools import lru_cache, partial

import httpx
from fastapi import Depends, Request
from opentelemetry.trace import Tracer
from sqlmodel import Session

from assistant.config import settings
from assistant.services.langfuse_scores import report_rating_to_langfuse
from assistant.services.trace_export import tracer_provider_reporting_to_langfuse
from assistant.auth import get_bearer_token
from assistant.clients.ledger import LedgerClient
from assistant.database import get_db
from assistant.repositories.messages import MessageRepository
from assistant.repositories.actions import ActionRepository
from assistant.repositories.audit import AuditRepository
from assistant.services.chat_service import ChatService
from assistant.repositories.traces import TraceRepository
from assistant.services.tool_router import ToolRouter
from assistant.services.action_service import ActionService
from assistant.tools import ALL_TOOLS
from assistant.tools.registry import ToolRegistry
from assistant.repositories.support_handoffs import SupportHandoffRepository


# FastAPI builds these in a chain for each request: db -> repository, http + token -> ledger
# client, and then the service from all of them. Routers just ask for a ChatService; nothing
# creates sessions, repositories or clients by hand.
# In tests, any link in the chain can be swapped out (app.dependency_overrides).
def get_message_repo(db: Session = Depends(get_db)) -> MessageRepository:
    return MessageRepository(db)


# One TraceRepository per request, on this request's database session
def get_trace_repository(db: Session = Depends(get_db)) -> TraceRepository:
    return TraceRepository(db)

# The shared connection pool created in main.py's lifespan
def get_http_client(request: Request) -> httpx.AsyncClient:
    return request.app.state.http


# A LedgerClient for THIS request: the shared pool plus THIS caller's own token
def get_ledger_client(
    http: httpx.AsyncClient = Depends(get_http_client),
    token: str = Depends(get_bearer_token),
) -> LedgerClient:
    return LedgerClient(http, token)


# The tool menu is the same for every customer, so build it once and reuse it
@lru_cache
def get_tool_registry() -> ToolRegistry:
    return ToolRegistry(ALL_TOOLS)


# The router keeps no state, so one shared instance serves every request
@lru_cache
def get_tool_router() -> ToolRouter:
    return ToolRouter()


# One tracer for the whole app, built the first time it is needed. Its spans are sent to Langfuse when its keys are set.
@lru_cache
def get_tracer() -> Tracer:
    return tracer_provider_reporting_to_langfuse(settings).get_tracer("assistant")


# Sends a rating to Langfuse; a dependency so tests can swap it out
def get_rating_reporter() -> Callable[[str, str | None, str], None]:
    return partial(report_rating_to_langfuse, settings)


def get_chat_service(
    repo: MessageRepository = Depends(get_message_repo),
    ledger: LedgerClient = Depends(get_ledger_client),
    registry: ToolRegistry = Depends(get_tool_registry),
    router: ToolRouter = Depends(get_tool_router),
    tracer: Tracer = Depends(get_tracer),
) -> ChatService:
    return ChatService(repo, ledger, registry, router, tracer=tracer)


# One ActionService per request: this request's database session, and a ledger client that
# carries THIS caller's token, so an approved change is made as them.
def get_action_service(
    db: Session = Depends(get_db),
    ledger: LedgerClient = Depends(get_ledger_client),
) -> ActionService:
    return ActionService(db, ActionRepository(db), AuditRepository(db), ledger, SupportHandoffRepository(db))
