import json

from assistant.models import StoredSpan, StoredTurnTrace
from assistant.services.tracing import TurnTrace


# Turns a finished trace into the rows the database stores: the summary of the turn and one row per step.
# "route" is the router's group words joined by commas; "outcome" is answered, stopped_by_guard or error.
def rows_for_saving(
        trace: TurnTrace, session_id: str, owner: str, route: str, outcome: str, failure_reason: str | None = None
) -> tuple[StoredTurnTrace, list[StoredSpan]]:
    summary = StoredTurnTrace(
        trace_id=trace.trace_id, session_id=session_id, customer_id_hash=owner,
        route=route, total_ms=trace.total_ms(), outcome=outcome, failure_reason=failure_reason
    )
    spans = [
        StoredSpan(
            trace_id=trace.trace_id, name=span.name, started_at_ms=span.started_at_ms,
            duration_ms=span.duration_ms, attributes_json=json.dumps(span.attributes),
        )
        for span in trace.spans
    ]
    return summary, spans
