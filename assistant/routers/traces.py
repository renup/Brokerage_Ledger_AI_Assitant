from fastapi import APIRouter, Depends, Query

from assistant.auth import customer_hash, get_current_user
from assistant.dependencies import get_trace_repository
from assistant.errors import NotFoundError
from assistant.repositories.traces import TraceRepository
from assistant.schemas import SpanOut, TurnTraceDetailOut, TurnTraceOut
from assistant.services.turn_cost import estimated_cost_of_turn

router = APIRouter(tags=["traces"])


# The caller's recent turns, newest first (the Developer mode list)
@router.get("/traces", response_model=list[TurnTraceOut])
def recent_turns(
    limit: int = Query(20, ge=1, le=100),
    user: dict = Depends(get_current_user),
    traces: TraceRepository = Depends(get_trace_repository),
):
    rows = traces.list_for_customer(customer_hash(user["id"]), limit)
    model_steps = traces.model_steps_for_turns([turn.trace_id for turn, _ in rows])
    return [TurnTraceOut.from_turn(turn, question, estimated_cost_of_turn(model_steps.get(turn.trace_id, []))) for turn, question in rows]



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
    question, answer = traces.question_and_answer_for_turn(turn)
    cost = estimated_cost_of_turn(steps)
    return TurnTraceDetailOut(**TurnTraceOut.from_turn(turn, question, cost).model_dump(), answer=answer, steps=[SpanOut.from_span(s) for s in steps])
