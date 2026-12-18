import time

import pytest
from opentelemetry.sdk.trace import TracerProvider
from opentelemetry.sdk.trace.export import SimpleSpanProcessor
from opentelemetry.sdk.trace.export.in_memory_span_exporter import InMemorySpanExporter

from assistant.services.tracing import TurnTrace


def test_a_step_is_recorded_with_its_name_and_a_duration():
    trace = TurnTrace("t1")
    with trace.timed_step("route"):
        time.sleep(0.02)
    [span] = trace.spans
    assert span.name == "route"
    assert span.duration_ms >= 20


def test_steps_are_kept_in_the_order_they_finished_and_start_later_each_time():
    trace = TurnTrace("t1")
    with trace.timed_step("route"):
        time.sleep(0.01)
    with trace.timed_step("model"):
        pass
    assert [s.name for s in trace.spans] == ["route", "model"]
    assert trace.spans[1].started_at_ms >= trace.spans[0].started_at_ms + trace.spans[0].duration_ms


def test_facts_given_up_front_and_facts_added_inside_the_step_are_both_kept():
    trace = TurnTrace("t1")
    with trace.timed_step("help_search", routed=True) as facts:
        facts["passages_kept"] = 2
    assert trace.spans[0].attributes == {"routed": True, "passages_kept": 2}


def test_a_step_that_fails_is_still_recorded_and_the_error_still_reaches_the_caller():
    trace = TurnTrace("t1")
    with pytest.raises(ValueError):
        with trace.timed_step("tool:get_accounts"):
            raise ValueError("ledger down")
    assert trace.spans[0].attributes == {"error": True}


def test_each_turn_keeps_its_own_steps():
    first, second = TurnTrace("a"), TurnTrace("b")
    with first.timed_step("route"):
        pass
    assert second.spans == []


def test_total_time_covers_every_step():
    trace = TurnTrace("t1")
    with trace.timed_step("route"):
        time.sleep(0.02)
    assert trace.total_ms() >= 20


def test_a_step_timed_elsewhere_is_placed_so_that_it_ends_now():
    trace = TurnTrace("t1")
    time.sleep(0.05)
    trace.add_step_that_ended("tool:get_accounts", 30, error=False)
    [span] = trace.spans
    assert span.duration_ms == 30
    # It ended about now (50 ms into the turn), so it started about 20 ms in
    assert 10 <= span.started_at_ms <= 45
    assert span.attributes == {"error": False}


def test_a_step_longer_than_the_turn_so_far_never_starts_before_the_turn():
    trace = TurnTrace("t1")
    trace.add_step_that_ended("tool:get_accounts", 5000)
    assert trace.spans[0].started_at_ms == 0


def test_a_turn_can_be_tagged_for_filtering():
    exported = InMemorySpanExporter()
    provider = TracerProvider()
    provider.add_span_processor(SimpleSpanProcessor(exported))
    trace = TurnTrace("t1", provider.get_tracer("test"))

    trace.tag_turn("exam:outcomes", "out-1")
    trace.end_turn()

    [turn] = exported.get_finished_spans()
    assert turn.attributes["langfuse.trace.tags"] == ("exam:outcomes", "out-1")
