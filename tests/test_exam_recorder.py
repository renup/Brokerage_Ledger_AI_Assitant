from evals.langfuse_exam import ExamRecorder
from assistant.services.tracing import current_turn


def test_an_attempt_is_a_trace_that_model_calls_record_into_and_finishing_it_scores_it(monkeypatch):
    sent = []
    monkeypatch.setattr("evals.langfuse_exam.send_score_to_langfuse", lambda *score: sent.append(score[1:]))
    recorder = ExamRecorder("outcomes")

    trace = recorder.begin_attempt("out-01")
    assert current_turn.get() is trace
    recorder.finish_attempt(trace, "a question", "an answer", problems=["missing: x"])
    recorder.finish_recording()

    assert sent == [(f"exam-outcomes-{trace.trace_id}", trace.trace_id, "exam_pass", False)]
