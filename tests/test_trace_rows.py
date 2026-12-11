import json

from assistant.services.trace_rows import rows_for_saving
from assistant.services.tracing import TurnTrace


def test_a_trace_becomes_one_summary_row_and_one_row_per_step():
    trace = TurnTrace("t1")
    with trace.timed_step("route") as facts:
        facts["groups"] = "account"
    trace.add_step_that_ended("tool:get_accounts", 40, error=False)
    summary, spans = rows_for_saving(trace, "s1", "maya", "account", "answered")
    assert (summary.trace_id, summary.session_id, summary.customer_id_hash) == ("t1", "s1", "maya")
    assert (summary.route, summary.outcome) == ("account", "answered")
    assert [s.name for s in spans] == ["route", "tool:get_accounts"]
    assert all(s.trace_id == "t1" for s in spans)
    assert json.loads(spans[0].attributes_json) == {"groups": "account"}
    assert json.loads(spans[1].attributes_json) == {"error": False}


def test_a_turn_with_no_steps_still_gets_its_summary_row():
    summary, spans = rows_for_saving(TurnTrace("t2"), "s1", "maya", "", "error")
    assert summary.outcome == "error"
    assert spans == []
