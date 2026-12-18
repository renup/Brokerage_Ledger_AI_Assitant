import base64
import threading
import uuid
from http.server import BaseHTTPRequestHandler, HTTPServer

from opentelemetry.sdk.trace.export import SimpleSpanProcessor
from opentelemetry.sdk.trace.export.in_memory_span_exporter import InMemorySpanExporter

from assistant.config import Settings
from assistant.services.trace_export import tracer_provider_reporting_to_langfuse
from assistant.services.tracing import TurnTrace


def received_by_a_stand_in_langfuse(public_key: str, secret_key: str) -> list[tuple[str, str | None]]:
    """Record one span and return (path, Authorization header) of every request a local server got."""
    requests_received = []

    class StandInLangfuse(BaseHTTPRequestHandler):
        def do_POST(self):
            self.rfile.read(int(self.headers["Content-Length"]))
            requests_received.append((self.path, self.headers.get("Authorization")))
            self.send_response(200)
            self.end_headers()

        def log_message(self, *args):
            pass

    server = HTTPServer(("127.0.0.1", 0), StandInLangfuse)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        settings = Settings(
            _env_file=None,
            langfuse_host=f"http://127.0.0.1:{server.server_port}",
            langfuse_public_key=public_key,
            langfuse_secret_key=secret_key,
        )
        provider = tracer_provider_reporting_to_langfuse(settings)
        provider.get_tracer("test").start_span("turn").end()
        provider.shutdown()  # sends whatever is still waiting in the batch
    finally:
        server.shutdown()
        server.server_close()
    return requests_received


def test_finished_spans_are_sent_to_langfuse_signed_with_both_keys():
    login = base64.b64encode(b"pk-test:sk-test").decode()

    assert received_by_a_stand_in_langfuse("pk-test", "sk-test") == [
        ("/api/public/otel/v1/traces", f"Basic {login}")
    ]


def test_nothing_is_sent_unless_both_keys_are_set():
    assert received_by_a_stand_in_langfuse("", "") == []
    assert received_by_a_stand_in_langfuse("pk-test", "") == []


def test_the_exported_trace_has_the_same_id_as_our_own_trace():
    exported = InMemorySpanExporter()
    provider = tracer_provider_reporting_to_langfuse(
        Settings(_env_file=None, langfuse_public_key="", langfuse_secret_key="")
    )
    provider.add_span_processor(SimpleSpanProcessor(exported))
    tracer = provider.get_tracer("test")
    our_id = str(uuid.uuid4())

    TurnTrace(our_id, tracer).end_turn()
    tracer.start_span("unrelated").end()  # a later span must not pick up the turn's id

    turn, unrelated = exported.get_finished_spans()
    assert turn.context.trace_id == uuid.UUID(our_id).int
    assert unrelated.context.trace_id != turn.context.trace_id
