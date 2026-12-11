from fastapi import APIRouter, Depends, Query

from assistant.auth import customer_hash, get_current_user
from assistant.dependencies import get_trace_repository
from assistant.errors import NotFoundError
from assistant.repositories.traces import TraceRepository
from assistant.schemas import SpanOut, TurnTraceDetailOut, TurnTraceOut

router = APIRouter(tags=["traces"])


# The caller's recent turns, newest first (the Developer mode list)
@router.get("/traces", response_model=list[TurnTraceOut])
def recent_turns(
    limit: int = Query(20, ge=1, le=100),
    user: dict = Depends(get_current_user),
    traces: TraceRepository = Depends(get_trace_repository),
):
    return [TurnTraceOut.from_turn(t) for t in traces.list_for_customer(customer_hash(user["id"]), limit)]



# One turn with its steps. Raises 404 for a turn that does not exist or is someone else's.
@router.get("/traces/{trace_id}", response_model=TurnTraceDetailOut)
def one_turn(
    trace_id: str,
    user: dict = Depends(get_current_user),
    traces: TraceRepository = Depends(get_trace_repository),
):
    found = traces.get_for_customer(trace_id, customer_hash(user["id"]))
    if found is None:
        raise NotFoundError("Trace not found")
    turn, steps = found
    return TurnTraceDetailOut(**TurnTraceOut.from_turn(turn).model_dump(), steps=[SpanOut.from_span(s) for s in steps])
