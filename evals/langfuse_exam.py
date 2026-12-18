import uuid

from assistant.config import settings
from assistant.services.langfuse_scores import send_score_to_langfuse
from assistant.services.trace_export import tracer_provider_reporting_to_langfuse
from assistant.services.tracing import TurnTrace, current_turn


# Records each attempt of an exam in Langfuse: a tagged trace (the model calls, and the words if switched on) and an
# "exam_pass" score. Does nothing unless the Langfuse keys are in .env. One recorder per exam run.
class ExamRecorder:
    def __init__(self, exam_name: str):
        self.exam_name = exam_name
        # The same trace sender the app uses. Without keys it has no destination, so nothing leaves this computer.
        self._provider = tracer_provider_reporting_to_langfuse(settings)

    # Call before an attempt: the model calls made from now on are recorded into the returned trace
    def begin_attempt(self, case_id: str) -> TurnTrace:
        trace = TurnTrace(str(uuid.uuid4()), self._provider.get_tracer("exam"), settings.trace_message_text)
        # Tags are what you filter by in Langfuse: the exam's name and the case id
        trace.tag_turn(f"exam:{self.exam_name}", case_id)
        # Model calls find their trace through this, exactly as in a real chat turn
        current_turn.set(trace)
        return trace

    # Call after an attempt: closes its trace and scores it. "problems" is empty when the attempt passed.
    def finish_attempt(self, trace: TurnTrace, question: str, answer: str, problems: list[str]) -> None:
        trace.attach_words_to_turn(question, answer)
        trace.end_turn()
        send_score_to_langfuse(settings, f"exam-{self.exam_name}-{trace.trace_id}", trace.trace_id, "exam_pass", not problems)

    # Call once, after the last case. Traces are sent in batches in the background, so the last batch may not have
    # gone yet; shutting the sender down sends it and then stops it. Without this, the final cases could be missing.
    def finish_recording(self) -> None:
        self._provider.shutdown()
